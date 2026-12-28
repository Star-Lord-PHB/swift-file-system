import FileSystemCore
import BasicContainers
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    fileprivate enum MixedHandle: ~Copyable, ~Escapable {
        case none
        case owned(UnsafeSystemHandle)
        case view(UnsafeUnownedSystemHandle)
        var value: UnsafeUnownedSystemHandle? {
            @_lifetime(borrow self) get {
                switch self {
                    case .none: return nil
                    case .owned(let handle): return handle.unownedHandle()
                    case .view(let handle): return handle
                }
            }
        }
        var hasValue: Bool { value != nil }
        func withOwnedHandle<R: ~Copyable, E: Error>(_ action: (_ handle: borrowing UnsafeSystemHandle) throws(E) -> R) throws(E) -> R? {
            switch self {
                case .none: return nil
                case .owned(let handle): return try action(handle)
                case .view(let handle): return try handle.withOwnedHandle(action)
            }
        }
        consuming func close() throws(LowLevelError) {
            switch consume self {
                case .owned(let handle): try handle.close()
                case .none: break
                case .view(_): break
            }
        }
    }

}



extension CopyItemHandler {

    fileprivate enum DirCopyResult: ~Copyable {
        case success(CopyDirContext.DirState)
        case skippedNonDir
        case error
        static func copied(
            _ srcMetadata: consuming SrcMetadata, 
            permissionsState: consuming CopyDirContext.DirPermissionsState, 
            isExistingDir: Bool, 
            dstHandle: consuming UnsafeSystemHandle
        ) -> Self {
            .success(.init(srcMetadata: srcMetadata, permissionsState: permissionsState, isExistingDir: isExistingDir, dstHandle: dstHandle))
        }
        static func skipped(
            _ srcMetadata: consuming SrcMetadata, 
            permissionsState: consuming CopyDirContext.DirPermissionsState, 
            dstHandle: consuming UnsafeSystemHandle
        ) -> Self {
            .success(.init(srcMetadata: .init(basicInfo: srcMetadata.basicInfo, membersToWrite: []), permissionsState: permissionsState, isExistingDir: true, dstHandle: dstHandle))
        }
    }

    fileprivate enum DirSkipResult: ~Copyable {
        case skipped(permissionsState: CopyDirContext.DirPermissionsState, handle: UnsafeSystemHandle)
        case skippedNonDir
        case error
    }

    fileprivate enum DirCreationOrOverwriteResult: ~Copyable {
        case success(permissionsState: CopyDirContext.DirPermissionsState, handle: UnsafeSystemHandle)
        case failure(LowLevelError)
    }


    #if canImport(WinSDK)

    /// Returns `sd` with an entry granting the current user `GENERIC_ALL` put first in its DACL, not inheritable, so
    /// that the copy can write into an existing directory whose DACL withholds what that takes; the DACL stays marked
    /// auto-inherited when it was. A NULL or absent DACL, which withholds nothing, is returned as it is. The callers
    /// write the original DACL back, best effort, at the commit of the directory or when an abort leaves it.
    private mutating func makeCurrentUserExtendedDacl(
        _ sd: consuming WindowsRawSecurityDescriptor
    ) throws(LowLevelError) -> WindowsRawSecurityDescriptor {
        guard sd.dacl.case == .acl else {
            // NULL DACL or absent DACL already grants full access
            return sd
        }
        var dacl = WindowsRawAcl()
        dacl.addEntry(.init(
            permission: .genericAll, 
            inheritance: .noInheritance, 
            trusteeSid: try getAndCacheCurrentUser().rawId
        ))
        sd.dacl.insertAce(dacl.ace(at: 0), at: 0)
        if sd.control.contains(.daclAutoInherited) {
            sd.control.insert(.daclAutoInheritReq)
        }
        return sd
    }

    /// Makes the directory `itemName` of the copy through ``makeDirChoosingDacl(at:srcMetadata:context:)``, and keeps
    /// the DACL it is to end with, which the entries made in it inherit from: one still to be written at its commit, or
    /// else the one it has, read back when not known. When something is already there, the failure is returned
    /// unreported, for the caller to go by `options.existingTarget`.
    private mutating func createDirectory(
        itemName: ItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {
        let creationResult = makeDirChoosingDacl(
            at: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
            srcMetadata: srcMetadata,
            context: context
        )
        switch consume creationResult {
            case .success(let handle, .finalized(.none), let permissionCopyError):
                if let permissionCopyError {
                    try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                }
                let creationSD = try? handle.kernelObjectSecurity(.dacl)
                return .success(permissionsState: .init(finalPermissions: .finalized(creationSD)), handle: handle)
            case .success(let handle, let finalPermissions, let permissionCopyError):
                if let permissionCopyError {
                    try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                }
                return .success(permissionsState: .init(finalPermissions: finalPermissions), handle: handle)
            case .failure(let error, _) where error.kind == .alreadyExists:
                return .failure(error)
            case .failure(let error, let operation):
                try errorCollector.handleError(error, operation: operation)
                return .failure(error)
        }
    }

    private func windowsDirHasRequiredAccess(
        handle: borrowing UnsafeSystemHandle, 
        sd: borrowing WindowsRawSecurityDescriptor, 
        requiredAccess: WindowsAccessMask
    ) -> Bool {
        if !Self.daclHasEntriesAuthzMayMisjudge(sd),
           let effectiveAccessMask = try? Self.effectiveAccessMaskForCurrentProcess(whenAccessing: sd),
           effectiveAccessMask.contains(requiredAccess)
        {
            return true
        }
        // Probe only when Authz finds the access insufficient or the DACL has entries it may misjudge, which saves an
        // open per directory (a round trip over SMB). On a local volume the kernel judges the same token against the
        // same plain entries, so a denial Authz does not see comes from what the widening ACE cannot lift: the
        // integrity label, AppContainer, a central access policy, the file system or a filter. The probe catches the
        // opposite case, rights Authz misses but the kernel grants (FILE_READ_ATTRIBUTES through the parent,
        // write-restricted tokens), which would widen needlessly. Still missed, as with Authz alone: an SMB server
        // judging its own token of a domain user.
        do {
            _ = try handle.reOpen(withAccess: requiredAccess, openOptions: [.directoryFile, .openReparsePoint])
            return true
        } catch {
            return error.kind != .permissionDenied
        }
    }

    /// Enters the existing directory `itemName` to merge the source into it, unless it is the source root
    /// (``CopyDirContext/requireNotSrcRootDir(_:)``); something else there fails with `.notADirectory`. Nothing of the
    /// source is written to it before its commit, and its owner, group and DACL never are: it keeps its whole security
    /// descriptor. When the current user lacks what the merge and the commit take (`DELETE_CHILD` too, to replace its
    /// entries, and the rights to write the metadata to copy), its DACL is widened
    /// (``makeCurrentUserExtendedDacl(_:)``), best effort and unreported, until the commit writes it back.
    private mutating func enterExistingDirectoryForOverwrite(
        itemName: ItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {

        var requiredAccessArrForMetadataWrite = [] as [WindowsAccessMask]
        if !srcMetadata.membersToWrite.isDisjoint(with: [.attributes, .timestamps]) { requiredAccessArrForMetadataWrite.append(.writeAttributes) }
        if !srcMetadata.extendedAttributes.isEmpty { requiredAccessArrForMetadataWrite.append(.writeExtendedAttrs) }
        let requiredAccessForMetadataWrite = requiredAccessArrForMetadataWrite.reduce(WindowsAccessMask()) { $0.union($1) }

        var handle: UnsafeSystemHandle
        do {
            handle = try Self.openHandle(
                forItemAt: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
                requiredAccess: .readAttributes,
                bestEffortAccess: requiredAccessArrForMetadataWrite + CollectionOfOne(.readControl),
                followSymlink: false,
                allowDir: true
            )
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .failure(.init(kind: .unknown))
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }

        switch Result(catching: { () throws(LowLevelError) in try handle.type() }) {
            case .success(.directory): 
                break
            case .success(_): 
                try errorCollector.handleError(.init(kind: .notADirectory), operation: .copyContents)
                return .failure(.init(kind: .notADirectory))
            case .failure(let error): 
                try errorCollector.handleError(error, operation: .copyContents)
                return .failure(error)
        }

        do {
            try context.requireNotSrcRootDir(
                try? .init(handle.identifier(), treatZeroFileIdAsValid: itemName.isCopyRoot && IsRootDirectory(handle.unsafeRawHandle))
            )
        } catch {
            if itemName.isCopyRoot { try errorCollector.abort() }
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }

        guard let existingSD = try? handle.kernelObjectSecurity([.dacl, .owner, .group]) else {
            return .success(permissionsState: .init(finalPermissions: .finalized(nil)), handle: handle)
        }

        if windowsDirHasRequiredAccess(
            handle: handle, sd: existingSD, 
            requiredAccess: [.addFile, .addSubdirectory, .deleteChild, .readAttributes, .synchronize, requiredAccessForMetadataWrite]
        ) {
            return .success(permissionsState: .init(finalPermissions: .finalized(existingSD)), handle: handle)
        }

        do {
            let permissionExtensionHandle = try handle.reOpen(
                withAccess: .writeDAC, 
                openOptions: [.directoryFile, .openReparsePoint]
            )
            let extendedSD = try makeCurrentUserExtendedDacl(existingSD.makeAbsolute())
            try Self.setDacl(forHandle: permissionExtensionHandle, with: extendedSD.view)
            do {
                handle = try Self.reOpenHandle(
                    handle.unownedHandle(),
                    requiredAccess: .readAttributes,
                    bestEffortAccess: requiredAccessArrForMetadataWrite + CollectionOfOne(.writeDAC),
                    options: [.directoryFile, .openReparsePoint]
                )
            } catch {}
            return options.metadataCopyOptions.contains(.permissions)
                ? .success(permissionsState: .init(finalPermissions: .inheritanceFinalized(existingSD)), handle: handle)
                : .success(permissionsState: .init(finalPermissions: .recoveryWithInheritanceFinalized(existingSD)), handle: handle)
        } catch {
            return .success(permissionsState: .init(finalPermissions: .finalized(existingSD)), handle: handle)
        }

    }

    /// Enters the existing directory `itemName` to merge the entries of the source into it, leaving its own metadata as
    /// it is, unless it is the source root (``CopyDirContext/requireNotSrcRootDir(_:)``). When something else is there,
    /// the source directory is skipped with its subtree, unreported (`.skippedNonDir`). Its DACL is widened as
    /// ``enterExistingDirectoryForOverwrite(itemName:srcMetadata:context:)`` does, but only when the current user lacks
    /// what adding entries takes: not `DELETE_CHILD`, its entries being kept, nor the rights to write metadata. The
    /// commit only writes that DACL back, unreported.
    private mutating func enterExistingDirectoryForSkip(
        itemName: ItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirSkipResult {

        var handle: UnsafeSystemHandle
        do {
            handle = try Self.openHandle(
                forItemAt: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
                requiredAccess: .readAttributes,
                bestEffortAccess: [.readControl],
                followSymlink: false,
                allowDir: true
            )
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .error
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }

        switch Result(catching: { () throws(LowLevelError) in try handle.type() }) {
            case .success(.directory): 
                break
            case .success(_):
                return .skippedNonDir
            case .failure(let error):
                try errorCollector.handleError(error, operation: .copyContents)
                return .error
        }

        do {
            try context.requireNotSrcRootDir(
                try? .init(handle.identifier(), treatZeroFileIdAsValid: itemName.isCopyRoot && IsRootDirectory(handle.unsafeRawHandle))
            )
        } catch {
            if itemName.isCopyRoot { try errorCollector.abort() }
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }

        guard let existingSD = try? handle.kernelObjectSecurity([.dacl, .owner, .group]) else {
            return .skipped(permissionsState: .init(finalPermissions: .finalized(nil)), handle: handle)
        }

        // No need to do overwriting rename, so .deleteChild is not required.
        if windowsDirHasRequiredAccess(
            handle: handle, sd: existingSD, 
            requiredAccess: [.addFile, .addSubdirectory, .readAttributes, .synchronize]
        ) {
            return .skipped(permissionsState: .init(finalPermissions: .finalized(existingSD)), handle: handle)
        }

        do {
            let permissionExtensionHandle = try handle.reOpen(
                withAccess: .writeDAC, 
                openOptions: [.directoryFile, .openReparsePoint]
            )
            let extendedSD = try makeCurrentUserExtendedDacl(existingSD.makeAbsolute())
            try Self.setDacl(forHandle: permissionExtensionHandle, with: extendedSD.view)
            do {
                handle = try Self.reOpenHandle(
                    handle.unownedHandle(),
                    requiredAccess: .readAttributes,
                    bestEffortAccess: [.writeDAC],
                    options: [.directoryFile, .openReparsePoint]
                )
            } catch {}
            return .skipped(permissionsState: .init(finalPermissions: .recoveryWithInheritanceFinalized(existingSD)), handle: handle)
        } catch {
            return .skipped(permissionsState: .init(finalPermissions: .finalized(existingSD)), handle: handle)
        }

    }

    #else

    /// Adds the owner bits u+rwx that the directory at `resolvedName`, whose basic info is `info`, lacks, so that the
    /// entries of the copy can be written into it, and returns what was done for its commit.
    ///
    /// Only a directory of the effective user gets them, and one with set-group-ID only when the process is in its
    /// group (the effective group or a supplementary one): the chmod of a process outside the group drops that bit,
    /// which it could not write back. The mode is written once, a failure being left as it is (the entries may fail
    /// then), since retrying with fewer special bits would only drop the directory's own set-ID bits. When the
    /// directory has set-ID bits, its mode is read back: a kernel judging the group otherwise (another file system
    /// group id, an id unmapped in a user namespace) drops set-group-ID and still succeeds.
    private func addOwnerBits(forDirAt resolvedName: ResolvedItemName, info: BasicInfo) -> CopyDirContext.DirPermissionsState {
        let mode = info.permissions
        let addedOwnerBits = FilePermissions.ownerReadWriteExecute.subtracting(mode)
        let group = info.ownership.group
        // Only our own directory, and with setgid only when we are in its group. A chmod from outside the group drops
        // that bit for good
        guard
            !addedOwnerBits.isEmpty,
            geteuid() == info.ownership.owner,
            !mode.contains(.setGroupID) || getegid() == group || (try? Self.getGroups().contains(group)) == true
        else {
            return .init(addedOwnerPermissionBits: [], existingSetIDBitsLost: false)
        }
        // Just one try. Retrying with fewer bits would only drop the directory's own set-ID bits, and a failure is not
        // reported, the entries may just fail later
        do {
            try Self.chmod(forItemAt: resolvedName, with: mode.union(.ownerReadWriteExecute))
        } catch {
            return .init(addedOwnerPermissionBits: [], existingSetIDBitsLost: false)
        }
        // Read the mode back when it had set-ID bits. A kernel that sees the group differently drops setgid and still
        // returns success
        let setIDBits = mode.intersection([.setUserID, .setGroupID])
        let setIDBitsLost = if !setIDBits.isEmpty, let infoReadBack = try? Self.basicInfo(forItemAt: resolvedName) {
            setIDBits.subtracting(infoReadBack.permissions)
        } else {
            [] as FilePermissions
        }
        return .init(addedOwnerPermissionBits: addedOwnerBits, existingSetIDBitsLost: !setIDBitsLost.isEmpty)
    }

    /// Makes the directory `itemName` of the copy, without special bits: they are written at its commit, after its
    /// owner and group. With the owner and group to copy as well, the directory stays closed to its group and to others
    /// until then, as a regular file does, and for its whole subtree.
    private mutating func createDirectory(
        itemName: ItemName,
        srcMetadata: borrowing SrcMetadata, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {
        // Only rwx at mkdir, the special bits come at the commit. With the owner and group to copy too, only the owner
        // gets in until then
        let creationPermissions = srcMetadata.permissions.map { srcPermissions in
            srcMetadata.ownership != nil
                ? FilePermissions.ownerReadWriteExecute
                : srcPermissions.intersection(.init(rawValue: 0o777)).union(.ownerReadWriteExecute)
        }
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))
        do {
            try Self.makeDir(at: resolvedDstItemName, permissions: creationPermissions)
        } catch where error.kind == .alreadyExists {
            return .failure(error)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        let dstInfo = try? Self.basicInfo(forItemAt: resolvedDstItemName)
        let permissionsState = if let dstInfo {
            addOwnerBits(forDirAt: resolvedDstItemName, info: dstInfo)
        } else {
            CopyDirContext.DirPermissionsState(addedOwnerPermissionBits: [], existingSetIDBitsLost: false)
        }
        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openDirSearchHandle(forItemAt: resolvedDstItemName)
        } catch {
            Self.writePosixDirOwnershipAndPermissionsNoReport(
                forItemAt: resolvedDstItemName,
                srcMetadata: srcMetadata,
                dirPermissionsState: permissionsState,
                isExistingDir: false
            )
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        return .success(permissionsState: permissionsState, handle: handle)
    }

    /// Enters the existing directory `itemName` to merge the source into it, unless it is the source root
    /// (``CopyDirContext/requireNotSrcRootDir(_:)``). Neither its owner and group nor the mode of the source are
    /// written before its commit: it only gets the owner bits it lacks.
    private mutating func enterExistingDirectoryForOverwrite(
        itemName: ItemName,
        srcMetadata: borrowing SrcMetadata, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))
        let dstInfo: BasicInfo
        do {
            dstInfo = try Self.basicInfo(forItemAt: resolvedDstItemName)
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .failure(.init(kind: .unknown))
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        guard dstInfo.type == .directory else {
            try errorCollector.handleError(.init(kind: .notADirectory), operation: .copyContents)
            return .failure(.init(kind: .notADirectory))
        }
        do {
            try context.requireNotSrcRootDir(.init(dstInfo.identifier))
        } catch {
            if itemName.isCopyRoot { try errorCollector.abort() }
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        let permissionsState = addOwnerBits(forDirAt: resolvedDstItemName, info: dstInfo)
        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openDirSearchHandle(forItemAt: resolvedDstItemName)
        } catch {
            Self.writePosixDirOwnershipAndPermissionsNoReport(
                forItemAt: resolvedDstItemName,
                srcMetadata: srcMetadata,
                dirPermissionsState: permissionsState,
                isExistingDir: true
            )
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        return .success(permissionsState: permissionsState, handle: handle)
    }

    /// Enters the existing directory `itemName` as
    /// ``enterExistingDirectoryForOverwrite(itemName:srcMetadata:context:)`` does, to merge the entries of the source
    /// into it, but leaves its own metadata as it is: nothing of the source is written, and its commit only takes back
    /// the owner bits it got. When something else is there, the source directory is skipped with its subtree,
    /// unreported (`.skippedNonDir`).
    private mutating func enterExistingDirectoryForSkip(
        itemName: ItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirSkipResult {
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))
        let dstInfo: BasicInfo
        do {
            dstInfo = try Self.basicInfo(forItemAt: resolvedDstItemName)
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .error
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }
        guard dstInfo.type == .directory else { return .skippedNonDir }
        do {
            try context.requireNotSrcRootDir(.init(dstInfo.identifier))
        } catch {
            if itemName.isCopyRoot { try errorCollector.abort() }
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }
        let permissionsState = addOwnerBits(forDirAt: resolvedDstItemName, info: dstInfo)
        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openDirSearchHandle(forItemAt: resolvedDstItemName)
        } catch {
            Self.writePosixDirOwnershipAndPermissionsNoReport(
                forItemAt: resolvedDstItemName,
                srcMetadata: .init(basicInfo: srcMetadata.basicInfo, membersToWrite: []),
                dirPermissionsState: permissionsState,
                isExistingDir: true
            )
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }
        return .skipped(permissionsState: permissionsState, handle: handle)
    }

    #endif


    /// Copies the directory `itemName`, the copy root included, without its entries, from `srcMetadata`, the metadata
    /// read of its source (``readAndVerifySrcDirMetadata(itemName:context:)``): creates the directory of the copy, or
    /// enters the existing one to merge or skip into. The metadata is kept for its commit, only the basic info for a
    /// directory skipped into, which has none written. An existing one that is the source root is not entered
    /// (``CopyDirContext/requireNotSrcRootDir(_:)``).
    fileprivate mutating func copyDir(
        itemName: ItemName,
        srcMetadata: consuming SrcMetadata,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCopyResult {
        switch try createDirectory(itemName: itemName, srcMetadata: srcMetadata, context: context) {
            case .success(let permissionsState, let handle):
                return .copied(srcMetadata, permissionsState: permissionsState, isExistingDir: false, dstHandle: handle)
            case .failure(let error) where error.kind == .alreadyExists:
                switch options.existingTarget {
                    case .error: 
                        try errorCollector.handleError(error, operation: .copyContents)
                        return .error
                    case .skip: 
                        switch try enterExistingDirectoryForSkip(itemName: itemName, srcMetadata: srcMetadata, context: context) {
                            case .error: 
                                return .error
                            case .skippedNonDir: 
                                return .skippedNonDir
                            case .skipped(let permissionsState, let handle): 
                                return .skipped(srcMetadata, permissionsState: permissionsState, dstHandle: handle)
                        }
                    case .overwrite:
                        switch try enterExistingDirectoryForOverwrite(itemName: itemName, srcMetadata: srcMetadata, context: context) {
                            case .success(let permissionsState, let handle):
                                return .copied(srcMetadata, permissionsState: permissionsState, isExistingDir: true, dstHandle: handle)
                            case .failure(_):
                                return .error
                        }
                }
            case .failure(_):
                return .error
        }
    }


    /// What ``readAndVerifySrcDirMetadata(itemName:context:)`` reads of a source directory: the metadata its copy is to
    /// write, and its identifier, which for the source root is what the destination directories are compared with.
    fileprivate struct SrcDirMetadataResult: ~Copyable {
        let metadata: SrcMetadata
        let checkedIdentifier: CheckedFileIdentifier
    }


    /// Reads the source directory `itemName`, the copy root included, for its copy, before the destination is touched,
    /// as creating or entering it needs the metadata: the basic info first, then the rest
    /// (``completeSrcMetadata(_:forHandle:)``), on Windows through one handle, closed once they are read.
    ///
    /// Returns `nil`, once the error is reported, when the directory is left out: its basic info cannot be read, it is
    /// no longer a directory, or it is the destination root (``CopyDirContext/requireNotDstRootDir(_:)``), which is
    /// checked before the rest is read. Only on Windows, and only for a copy root that is the root of its volume or of
    /// a share, does the identifier keep a file id of 0 (``CheckedFileIdentifier``).
    fileprivate mutating func readAndVerifySrcDirMetadata(
        itemName: ItemName, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> SrcDirMetadataResult? {

        let resolvedSrcDirName = resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle))

        #if canImport(WinSDK)

        let srcHandle: UnsafeSystemHandle
        do {
            srcHandle = try openWindowsSrcMetadataHandle(forItemAt: resolvedSrcDirName, allowDir: true)
        } catch {
            try errorCollector.handleError(error, operation: .getSrcMetadata)
            return nil
        }
        let rawSrcHandle = srcHandle.unsafeRawHandle // for bypassing compiler bug

        guard let basicInfo = try readSrcBasicInfo(forHandle: srcHandle) else { return nil }
        let checkedIdentifier = CheckedFileIdentifier(
            basicInfo.identifier,
            treatZeroFileIdAsValid: itemName.isCopyRoot && IsRootDirectory(rawSrcHandle)
        )

        #else

        guard let basicInfo = try readSrcBasicInfo(forItemAt: resolvedSrcDirName) else { return nil }
        let checkedIdentifier = CheckedFileIdentifier(basicInfo.identifier)

        #endif

        guard basicInfo.type == .directory else {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return nil
        }

        do {
            try context.requireNotDstRootDir(checkedIdentifier)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return nil
        }

        #if canImport(WinSDK)
        let srcMetadata = try completeSrcMetadata(basicInfo, forHandle: srcHandle)
        #else
        let srcMetadata = try completeSrcMetadata(basicInfo, forItemAt: resolvedSrcDirName)
        #endif

        return .init(metadata: srcMetadata, checkedIdentifier: checkedIdentifier)
        
    }

}



extension CopyItemHandler {

    fileprivate mutating func cleanCopyDirContext(_ context: consuming CopyDirContext) {
        assert(context.pendingDirCommit == nil, "A pending directory commit cleans up after itself")
        while context.isStackNotEmpty {
            // The action does not throw. Spelled out, the error type keeps the 6.3 asserts toolchain from crashing in
            // SILGen on the conversion of a non-throwing closure.
            try? context.removeTopAndPerform { (_, _, state) throws(RecursiveCopyAbortError) in
                #if canImport(WinSDK)
                Self.writeWindowsNonFinalizedPermissionsNoReport(
                    forHandle: state.dstHandle,
                    finalPermissions: state.permissionsState.finalPermissions
                )
                #elseif os(Linux) || os(Android)
                Self.writePosixDirOwnershipAndPermissionsNoReport(
                    forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()),
                    srcMetadata: state.srcMetadata,
                    dirPermissionsState: state.permissionsState,
                    isExistingDir: state.isExistingDir
                )
                #else
                Self.writePosixDirOwnershipAndPermissionsNoReport(
                    forHandle: state.dstHandle,
                    srcMetadata: state.srcMetadata,
                    dirPermissionsState: state.permissionsState,
                    isExistingDir: state.isExistingDir
                )
                #endif
                return nil
            }
        }
    }


    /// Commits the copy of a directory whose entries are all copied: its metadata. On Windows, when it has named
    /// streams to copy, the directory returns its pending commit instead: `copyDirectoryRecursiveStep` copies its
    /// streams and then its metadata in the following steps. Always `nil` on other platforms. The access time of its
    /// source is written back by `CopyDirContext.removeTopAndPerform`, or by the pending commit.
    fileprivate mutating func _commitDirCopy(
        dirName: ItemName,
        srcHandleState: CopyDirContext.SrcHandleState,
        state: consuming CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        #if canImport(WinSDK)
        return try commitDirCopyWindows(dirName: dirName, srcHandleState: srcHandleState, state: state)
        #else
        try commitDirCopyPosix(dirName: dirName, srcHandleState: srcHandleState, state: state)
        return nil
        #endif

    }


    #if !canImport(WinSDK)

    /// Writes a POSIX directory's metadata through `dstHandle`: extended attributes, times, owner, group and mode,
    /// (on Darwin its ACL,) then its flags. An abort before ownership and permissions still writes them best effort.
    private mutating func writePosixDirMetadata(
        fromSrcHandle srcHandle: borrowing MixedHandle,
        toDstHandle dstHandle: borrowing UnsafeSystemHandle,
        state: borrowing CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) {

        do {
            #if canImport(Darwin) || os(FreeBSD) || os(Linux) || os(Android)
            try srcHandle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
                try copyPosixExtendedAttributes(
                    fromHandle: ownedHandle,
                    toHandle: dstHandle,
                    srcMetadata: state.srcMetadata
                )
            }
            #endif
            // Times before the chown, once the directory belongs to someone else we may not set them anymore
            try writeFileTimes(forHandle: dstHandle, srcMetadata: state.srcMetadata)
        } catch {
            // An abort before the owner, group and mode, so write them best effort like any directory left by an abort
            Self.writePosixDirOwnershipAndPermissionsNoReport(
                forHandle: dstHandle,
                srcMetadata: state.srcMetadata,
                dirPermissionsState: state.permissionsState,
                isExistingDir: state.isExistingDir
            )
            throw error
        }

        try writePosixDirOwnershipAndPermissions(
            forHandle: dstHandle,
            srcMetadata: state.srcMetadata,
            dirPermissionsState: state.permissionsState,
            isExistingDir: state.isExistingDir
        )

        #if canImport(Darwin)
        try srcHandle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
            try copyDarwinACL(fromHandle: ownedHandle, toHandle: dstHandle)
        }
        #endif

        try writeFileAttributes(forHandle: dstHandle, srcMetadata: state.srcMetadata)

    }


    #if os(Linux) || os(Android)
    /// Fallback metadata writer on Linux and Android when a destination directory cannot be reopened from its
    /// `O_PATH` handle for reading: writes extended attributes via `/proc/self/fd/<fd>` and times, ownership,
    /// permissions and inode flags relative to `"."` on `state.dstHandle`.
    private mutating func writePosixDirMetadataFallback(
        fromSrcHandle srcHandle: borrowing MixedHandle,
        state: borrowing CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) {

        do {
            let dstProcPath = FilePath("/proc/self/fd/\(state.dstHandle.unsafeRawHandle)")
            try srcHandle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
                try copyPosixExtendedAttributes(
                    fromHandle: ownedHandle,
                    toItemAt: dstProcPath,
                    followDstSymlink: true,
                    srcMetadata: state.srcMetadata
                )
            }
            // Times before the chown, once the directory belongs to someone else we may not set them anymore
            try writeFileTimes(forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()), srcMetadata: state.srcMetadata)
        } catch {
            // An abort before the owner, group and mode, so write them best effort like any directory left by an abort
            Self.writePosixDirOwnershipAndPermissionsNoReport(
                forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()),
                srcMetadata: state.srcMetadata,
                dirPermissionsState: state.permissionsState,
                isExistingDir: state.isExistingDir
            )
            throw error
        }

        try writePosixDirOwnershipAndPermissions(
            forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()),
            srcMetadata: state.srcMetadata,
            dirPermissionsState: state.permissionsState,
            isExistingDir: state.isExistingDir
        )

        try writeFileAttributes(forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()), srcMetadata: state.srcMetadata)

    }
    #endif


    /// Commits the copy of a directory on POSIX through a handle to it: its extended attributes, its times,
    /// its owner, group and mode, (on Darwin its ACL,) then its flags. A skipped directory only gets the owner bits it
    /// was given removed.
    ///
    /// The directory is off the stack already, so this commit writes the owner, group and mode itself whatever
    /// happens, best effort when an abort comes before them. On Linux and Android, where the held descriptor is an
    /// `O_PATH` one, the directory is reopened for reading through it; when that fails, the metadata is written by
    /// name relative to the held descriptor (`"."`, and `/proc/self/fd/<fd>` for extended attributes).
    fileprivate mutating func commitDirCopyPosix(
        dirName: ItemName,
        srcHandleState: CopyDirContext.SrcHandleState,
        state: consuming CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) {

        let hasMetadataToCopy = !state.srcMetadata.membersToWrite.isEmpty && options.hasMetadataToCopy

        // No metadata to write and no owner bits to take back
        guard hasMetadataToCopy || !state.permissionsState.addedOwnerPermissionBits.isEmpty else { return }

        #if canImport(Darwin)
        let copyAclRequired = state.srcMetadata.membersToWrite.contains([.permissions, .darwinACL])
        #else
        let copyAclRequired = false
        #endif

        #if canImport(Darwin) || os(FreeBSD) || os(Linux) || os(Android)
        let copyXattrsRequired = state.srcMetadata.membersToWrite.contains(.extendedAttributes)
        #else
        let copyXattrsRequired = false
        #endif

        #if os(Linux) || os(Android)
        let dstReOpenedHandle = try? Self.openHandle(
            forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()),
            access: .readOnly,
            flags: .directory
        )
        #endif

        // Open the source handle upfront when EA or Darwin ACL needs it. An abort here occurs before ownership and
        // permissions, so write them best effort like any directory left by an abort.
        var srcHandle = MixedHandle.none
        #if canImport(Darwin) || os(FreeBSD) || os(Linux) || os(Android)
        if copyXattrsRequired || copyAclRequired {
            do {
                do {
                    if let handle = srcHandleState.handle {
                        srcHandle = .view(handle)
                    } else {
                        srcHandle = .owned(try Self.openHandle(
                            forItemAt: resolveItemName(dirName, relativeTo: .src(srcHandleState.parentHandle)),
                            access: .readOnly, flags: .directory
                        ))
                    }
                } catch {
                    if copyXattrsRequired { try errorCollector.handleError(error, operation: .copyExtendedAttributes) }
                    #if canImport(Darwin)
                    if copyAclRequired { try errorCollector.handleError(error, operation: .copyDarwinACL) }
                    #endif
                }
            } catch {
                #if os(Linux) || os(Android)
                if dstReOpenedHandle != nil {
                    Self.writePosixDirOwnershipAndPermissionsNoReport(
                        forHandle: dstReOpenedHandle!,
                        srcMetadata: state.srcMetadata,
                        dirPermissionsState: state.permissionsState,
                        isExistingDir: state.isExistingDir
                    )
                } else {
                    Self.writePosixDirOwnershipAndPermissionsNoReport(
                        forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()),
                        srcMetadata: state.srcMetadata,
                        dirPermissionsState: state.permissionsState,
                        isExistingDir: state.isExistingDir
                    )
                }
                #else
                Self.writePosixDirOwnershipAndPermissionsNoReport(
                    forHandle: state.dstHandle,
                    srcMetadata: state.srcMetadata,
                    dirPermissionsState: state.permissionsState,
                    isExistingDir: state.isExistingDir
                )
                #endif
                throw error
            }
        }
        #endif

        #if os(Linux) || os(Android)
        if dstReOpenedHandle != nil {
            try writePosixDirMetadata(fromSrcHandle: srcHandle, toDstHandle: dstReOpenedHandle!, state: state)
        } else {
            try writePosixDirMetadataFallback(fromSrcHandle: srcHandle, state: state)
        }
        #else
        try writePosixDirMetadata(fromSrcHandle: srcHandle, toDstHandle: state.dstHandle, state: state)
        #endif

        do {
            try state.close()
            try srcHandle.close()
            #if os(Linux) || os(Android)
            try dstReOpenedHandle?.close()
            #endif
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

    }

    #else

    /// Commits the copy of a directory on Windows through a handle to the copied directory: its named streams, then its
    /// metadata. Returns the pending commit, without taking any of its steps, when there are named streams to copy:
    /// `copyDirectoryRecursiveStep` takes them in the following steps, through ``commitDirStepWindows(_:)``. The
    /// directory is kept whatever happens to its streams.
    fileprivate mutating func commitDirCopyWindows(
        dirName: ItemName,
        srcHandleState: CopyDirContext.SrcHandleState,
        state: consuming CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        // An existing directory the copy skips only gets back the permissions it had before the copy.
        let dirIsSkipped = state.isExistingDir && options.existingTarget == .skip
        guard !dirIsSkipped else {
            Self.writeWindowsNonFinalizedPermissionsNoReport(
                forHandle: state.dstHandle,
                finalPermissions: state.permissionsState.finalPermissions
            )
            return nil
        }

        var srcHandle: UnsafeSystemHandle? = nil
        var alternateDataStreams = [WindowsAlternateDataStream]()

        // The directory is off the stack already: until its permissions are handed over, an abort writes them back
        // here.
        do throws(RecursiveCopyAbortError) {

            var handle = MixedHandle.none
            if options.windowsCopyAlternateDataStreams {
                do {
                    if let h = srcHandleState.handle {
                        handle = .view(h)
                    } else {
                        handle = .owned(try Self.openHandle(
                            forItemAt: resolveItemName(dirName, relativeTo: .src(srcHandleState.parentHandle)),
                            requiredAccess: .readAttributes,
                            followSymlink: false,
                            allowDir: true
                        ))
                    }
                } catch {
                    try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                }
            }

            if handle.hasValue {
                alternateDataStreams = try handle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
                    try listAlternateDataStreams(forHandle: ownedHandle)
                }!
                // The named streams of an encrypted directory are not copied, as those of an encrypted link.
                if !alternateDataStreams.isEmpty {
                    do throws(LowLevelError) {
                        let attributes = try handle.withOwnedHandle { ownedHandle throws(LowLevelError) in try ownedHandle.attributes() }!
                        if attributes.contains(.windows(.isEncrypted)) {
                            throw .init(kind: .unsupported)
                        }
                    } catch {
                        alternateDataStreams = []
                        try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                    }
                }
                if !alternateDataStreams.isEmpty {
                    do {
                        srcHandle = switch consume handle {
                            case .none: nil
                            case .view(let h): try h.duplicate()
                            case .owned(let h): h
                        }
                    } catch {
                        try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                    }
                }
            }

            if !alternateDataStreams.isEmpty, !Self.windowsVolumeSupportsAlternateDataStreams(forHandle: state.dstHandle) {
                alternateDataStreams = []
            }

        } catch {
            Self.writeWindowsNonFinalizedPermissionsNoReport(
                forHandle: state.dstHandle,
                finalPermissions: state.permissionsState.finalPermissions
            )
            throw error
        }

        if !alternateDataStreams.isEmpty, let srcHandle = srcHandle.take() {
            return .init(
                srcMetadata: state.srcMetadata,
                permissionsState: state.permissionsState,
                isExistingDir: state.isExistingDir,
                contentContext: .init(
                    srcHandle: srcHandle,
                    dstHandle: state.dstHandle,
                    hasMainStream: false,
                    pendingAlternateDataStreams: alternateDataStreams
                )
            )
        }

        try writeDirMetadataWindows(
            dstHandle: state.dstHandle,
            srcMetadata: state.srcMetadata,
            finalPermissions: state.permissionsState.finalPermissions,
            isExistingDir: state.isExistingDir
        )
        do {
            try state.close()
            try srcHandle?.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }


    /// Takes the commit of a directory one step further: one step of the copy of its named streams, then, once none
    /// is left, its metadata through its handle, and the close of its handles. Returns the commit while streams
    /// remain. A cancellation or an abort drops the partial stream, writes back the permissions not final yet and
    /// closes the handles, in this order: once restrictive permissions are back, the stream may no longer be deleted.
    /// Every exit but the return of the commit closes it (``CopyDirContext/PendingDirCommit/close()``), which writes
    /// back the access time of the source when `restoresSrcAccessTime` asks for it and the source has been read:
    /// through the enumeration, or by opening one of its named streams.
    fileprivate mutating func commitDirStepWindows(
        _ pendingDirCommit: consuming CopyDirContext.PendingDirCommit
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        let contentResult: ContentStepResult
        do {
            contentResult = try copyItemContentStep(&pendingDirCommit.contentContext)
        } catch {
            Self.writeWindowsNonFinalizedPermissionsNoReport(
                forHandle: pendingDirCommit.contentContext.dstHandle,
                finalPermissions: pendingDirCommit.permissionsState.finalPermissions
            )
            try? pendingDirCommit.close()
            throw error
        }

        switch contentResult {
            case .paused:
                return pendingDirCommit
            case .completed:
                break
            case .failure:
                preconditionFailure("A directory has no main stream to fail")
        }

        do {
            try writeDirMetadataWindows(
                dstHandle: pendingDirCommit.contentContext.dstHandle,
                srcMetadata: pendingDirCommit.srcMetadata,
                finalPermissions: pendingDirCommit.permissionsState.finalPermissions,
                isExistingDir: pendingDirCommit.isExistingDir
            )
        } catch {
            try? pendingDirCommit.close()
            throw error
        }
        do {
            try pendingDirCommit.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }


    /// Writes the metadata of a copied directory through `dstHandle`: extended attributes, times, owner, group and DACL,
    /// and attributes. An error aborting the copy at the extended attributes or times, before the DACL is tried, still
    /// writes through the handle, best effort, the DACL not final yet. Once the DACL has been tried, it is not written
    /// again, whether it took or not. An existing directory keeps its own owner and group.
    fileprivate mutating func writeDirMetadataWindows(
        dstHandle: borrowing UnsafeSystemHandle,
        srcMetadata: borrowing SrcMetadata,
        finalPermissions: borrowing WindowsItemFinalPermissions,
        isExistingDir: Bool
    ) throws(RecursiveCopyAbortError) {

        do {
            try writeWindowsExtendedAttributes(forHandle: dstHandle, srcMetadata: srcMetadata)
            try writeFileTimes(forHandle: dstHandle, srcMetadata: srcMetadata)
        } catch {
            Self.writeWindowsNonFinalizedPermissionsNoReport(forHandle: dstHandle, finalPermissions: finalPermissions)
            throw error
        }

        try writeOwnershipAndPermissions(
            forHandle: dstHandle,
            srcMetadata: srcMetadata,
            finalPermissions: finalPermissions,
            isExistingDir: isExistingDir
        )

        try writeFileAttributes(forHandle: dstHandle, srcMetadata: srcMetadata)

    }

    #endif



}



extension CopyItemHandler {

    /// Starts the copy of the source root, a directory: reads it (``readAndVerifySrcDirMetadata(itemName:context:)``),
    /// makes the directory context with its identifier, then copies the root without its entries, which the following
    /// steps enumerate. The copy ends here when the root is left out.
    mutating func startCopyDirectoryRecursive(context: inout CopyContext) throws(RecursiveCopyAbortError) {

        precondition(context.dirContext == nil, "There is already an in-progress directory copy context")
        precondition(context.itemContext == nil, "There is already an in-progress item copy context")

        try checkCancellationRequest()

        guard let srcDirResult = try readAndVerifySrcDirMetadata(itemName: .copyRoot, context: context) else {
            return
        }

        context.dirContext = .init(
            enumerator: .init(path: srcAbsolutePath(of: .init()), delayStreamClose: true),
            srcRootDirIdentifier: srcDirResult.checkedIdentifier,
            restoresSrcAccessTime: options.preserveSrcAccessTime
        )

        switch try copyDir(itemName: .copyRoot, srcMetadata: srcDirResult.metadata, context: context) {
            case .success(let dirState):
                context.dirContext?.push(name: nil, state: dirState)
            case .skippedNonDir:                    // dst is an existing non-directory and overwrite is .skip
                context.dirContext = nil
                return
            case .error: 
                context.dirContext = nil
                return
        }

    }


    mutating func copyDirectoryRecursiveStep(
        context: inout CopyContext,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction
    ) throws(RecursiveCopyAbortError) {

        precondition(context.dirContext != nil, "There is no in-progress directory copy context")

        do {
            if context.itemContext != nil {
                try copyItemStep(context: &context)
                return
            }
            #if canImport(WinSDK)
            var dirContext: CopyDirContext {
                _read { yield context.dirContext! }
                _modify { yield &context.dirContext! }
            }
            // Before the enumeration step, whose cancellation check would drop the commit without cleaning it up: the
            // commit step checks it itself.
            if let pendingDirCommit = dirContext.pendingDirCommit.take() {
                dirContext.pendingDirCommit = try commitDirStepWindows(pendingDirCommit)
                // The root is committed last: once its commit is complete, so is the copy of the tree, and its stack
                // is empty.
                if dirContext.pendingDirCommit == nil, dirContext.isStackEmpty {
                    context.dirContext = nil
                }
                return
            }
            #endif
            if try _copyDirectoryRecursiveStep(context: &context, onItem: onItem) == .completed {
                cleanCopyDirContext(context.dirContext.take()!)
            }
        } catch {
            cleanCopyDirContext(context.dirContext.take()!)
            throw error
        }

    }


    private mutating func _copyDirectoryRecursiveStep(
        context: inout CopyContext,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction
    ) throws(RecursiveCopyAbortError) -> StepResult {

        try checkCancellationRequest()

        func commitDirCopy(
            dirName: ItemName,
            srcHandleState: CopyDirContext.SrcHandleState,
            state: consuming CopyDirContext.DirState
        ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {
            try _commitDirCopy(dirName: dirName, srcHandleState: srcHandleState, state: state)
        }

        var dirContext: CopyDirContext { 
            _read { yield context.dirContext! }
            _modify { yield &context.dirContext! }
        }

        let entryResult = Result { () throws(LowLevelError) in
            try dirContext.nextSrcEntry()
        }

        let entry: DirectoryEntry

        switch entryResult {
            case .failure(let err):
                // The enumerator throws only for the root, when it cannot open or read it
                errorCollector.currentItemRelativePath = .init(root: nil)
                try errorCollector.handleError(err, operation: .copyContents)
                fallthrough
            case .success(.none):
                // Finishing the root dir, also after a failure to list it
                errorCollector.currentItemRelativePath = .init(root: nil)
                // The copy of the tree is complete unless the root has named streams left to copy.
                try dirContext.removeTopAndPerform(commitDirCopy)
                assert(dirContext.isStackEmpty, "Internal error: Unexpected non-empty dirStack after dir traversal")
                return dirContext.pendingDirCommit == nil ? .completed : .paused
            case .success(.entryError(let path, let error)):
                errorCollector.currentItemRelativePath = path
                try errorCollector.handleError(error, operation: .getSrcMetadata)
                return .paused
            case .success(.leavingDir(let path, let error)), .success(.subTreeError(let path, let error as LowLevelError?)):
                errorCollector.currentItemRelativePath = path
                if let error {
                    try errorCollector.handleError(error, operation: .copyContents)
                }
                try dirContext.removeTopAndPerform(commitDirCopy)
                return .paused
            case .success(.entry(let e)):
                errorCollector.currentItemRelativePath = e.path
                entry = e
        }

        // technically not necessary since the enumerator will skip '.' and '..' by default, just be defensive
        guard entry.path.lastComponent?.kind == .regular else { return .paused }

        switch onItem(.init(relativePath: entry.path, type: entry.type)) {
            case .copy:
                break
            case .skip:
                if entry.type == .directory {
                    dirContext.skipDescendants = true
                }
                return .paused
            case .abort:
                try errorCollector.abort()
        }

        // the enumerator's element paths are already relative to the source root, which is the copy root here
        let itemName = ItemName(entry.name)

        switch entry.type {
            case .regular:
                try startCopyFile(itemName: itemName, context: &context)
            case .symlink:
                try copySymlink(itemName: itemName, context: &context)
            case .directory:
                if let srcDirResult = try readAndVerifySrcDirMetadata(itemName: itemName, context: context) {
                    switch try copyDir(itemName: itemName, srcMetadata: srcDirResult.metadata, context: context) {
                        case .success(let state):
                            dirContext.push(name: entry.name, state: state)
                        case .skippedNonDir:
                            dirContext.skipDescendants = true
                        case .error:
                            dirContext.skipDescendants = true
                    }
                } else {
                    dirContext.skipDescendants = true
                }
            default:
                // sockets, fifos, devices, and (on Windows) reparse points that are not symlinks cannot be
                // copied; report them per item so that the error strategy decides, instead of dropping them
                // silently. This matches what `copyItem` reports when such an item is the root of the copy.
                try errorCollector.handleError(.init(kind: .unsupported), operation: .copyContents)
        }

        return .paused

    }

}
