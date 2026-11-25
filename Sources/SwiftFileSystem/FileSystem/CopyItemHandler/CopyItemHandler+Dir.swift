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
            _ srcAttrs: consuming CachedCopySrcItemAttrs, 
            permissionsState: consuming CopyDirContext.DirPermissionsState, 
            isExistingDir: Bool, 
            dstHandle: consuming UnsafeSystemHandle
        ) -> Self {
            .success(.init(cachedAttrs: srcAttrs, permissionsState: permissionsState, isExistingDir: isExistingDir, dstHandle: dstHandle))
        }
        static func skipped(
            _ srcAttrs: consuming CachedCopySrcItemAttrs, 
            permissionsState: consuming CopyDirContext.DirPermissionsState, 
            dstHandle: consuming UnsafeSystemHandle
        ) -> Self {
            .success(.init(cachedAttrs: .init(basicInfo: srcAttrs.basicInfo, membersToWrite: []), permissionsState: permissionsState, isExistingDir: true, dstHandle: dstHandle))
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

    private mutating func makeCurrentUserExtendedPermissionsForDirCopy(
        _ sd: consuming WindowsRawSecurityDescriptor
    ) throws(LowLevelError) -> WindowsRawSecurityDescriptor {
        guard sd.dacl.case == .acl else {
            // NULL DACL or absent DACL already grants full access
            return sd
        }
        // Add a single grant all ACE for the owner at the beginning of the DACL to temporarily bypass
        // permission restrictions blocking the copy.
        var dacl = WindowsRawAcl()
        dacl.addEntry(.init(
            permission: .genericAll, 
            inheritance: .noInheritance, 
            trustee: .init(sid: try getAndCacheCurrentUser().rawId, type: .unknown)
        ))
        sd.dacl.insertAce(dacl[0], at: 0)
        if sd.control.contains(.daclAutoInherited) {
            sd.control.insert(.daclAutoInheritReq)
        }
        return sd
    }

    private mutating func createDirectory(
        itemName: ItemName,
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {
        let creationResult = makeWindowsDirForCopy(
            at: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
            srcSD: srcAttrs.sdView,
            context: context,
            forOwnershipCopy: srcAttrs.ownership.isNotEmpty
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

    private mutating func overwriteDirectoryForCopy(
        itemName: ItemName,
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {

        var requiredAccessArrForMetadataWrite = [] as [WindowsAccessMask]
        if !srcAttrs.membersToWrite.isDisjoint(with: [.attributes, .timestamps]) { requiredAccessArrForMetadataWrite.append(.writeAttributes) }
        if srcAttrs.extendedAttributes != nil { requiredAccessArrForMetadataWrite.append(.writeExtendedAttrs) }
        let requiredAccessForMetadataWrite = requiredAccessArrForMetadataWrite.reduce(WindowsAccessMask()) { $0.union($1) }

        var handle: UnsafeSystemHandle
        do {
            handle = try Self.openHandleBestEffort(
                forItemAt: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
                requiredAccess: .readAttributes,
                bestEffortAccess: requiredAccessArrForMetadataWrite + CollectionOfOne(.readControl),
                followSymlink: false,
                isDir: true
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
            let extendedSD = try makeCurrentUserExtendedPermissionsForDirCopy(existingSD.makeAbsolute())
            try Self.setWindowsDacl(forHandle: permissionExtensionHandle, with: extendedSD.view)
            do {
                handle = try Self.reOpenHandleBestEffort(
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

    private mutating func skipDirectoryForCopy(
        itemName: ItemName,
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirSkipResult {

        var handle: UnsafeSystemHandle
        do {
            handle = try Self.openHandleBestEffort(
                forItemAt: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
                requiredAccess: .readAttributes,
                bestEffortAccess: [.readControl],
                followSymlink: false,
                isDir: true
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
            let extendedSD = try makeCurrentUserExtendedPermissionsForDirCopy(existingSD.makeAbsolute())
            try Self.setWindowsDacl(forHandle: permissionExtensionHandle, with: extendedSD.view)
            do {
                handle = try Self.reOpenHandleBestEffort(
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

    /// Adds the owner bits u+rwx that the directory at `path`, whose status is `stat`, lacks, so that the entries of
    /// the copy can be written into it, and returns what was done for its commit.
    ///
    /// Only a directory of the effective user gets them, and one with set-group-ID only when the process is in its
    /// group (the effective group or a supplementary one): the chmod of a process outside the group drops that bit,
    /// which it could not write back. The mode is written once, a failure being left as it is (the entries may fail
    /// then), since retrying with fewer special bits would only drop the directory's own set-ID bits. When the
    /// directory has set-ID bits, its mode is read back: a kernel judging the group otherwise (another file system
    /// group id, an id unmapped in a user namespace) drops set-group-ID and still succeeds.
    private func addOwnerBitsForDirCopy(forDirAt resolvedName: ResolvedItemName, stat: PlatformInteropTypes.Stat) -> CopyDirContext.DirPermissionsState {
        let mode = FilePermissions(rawValue: stat.st_mode & 0o7777)
        let addedOwnerBits = FilePermissions.ownerReadWriteExecute.subtracting(mode)
        // Only our own directory, and with setgid only when we are in its group. A chmod from outside the group drops
        // that bit for good
        guard
            !addedOwnerBits.isEmpty,
            geteuid() == stat.st_uid,
            !mode.contains(.setGroupID) || getegid() == stat.st_gid || (try? Self.getGroups().contains(stat.st_gid)) == true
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
        let setIDBitsLost = if !setIDBits.isEmpty, let stat = try? Self.posixStat(forItemAt: resolvedName) {
            setIDBits.subtracting(.init(rawValue: stat.st_mode & 0o7777))
        } else {
            [] as FilePermissions
        }
        return .init(addedOwnerPermissionBits: addedOwnerBits, existingSetIDBitsLost: !setIDBitsLost.isEmpty)
    }

    /// Makes a directory of the copy at `path`, without special bits: they are written at its commit, after its owner
    /// and group. With the owner and group to copy as well, the directory stays closed to its group and to others until
    /// then, as a regular file does, and for its whole subtree.
    private mutating func createDirectory(
        itemName: ItemName,
        srcAttrs: borrowing CachedCopySrcItemAttrs, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {
        // Only rwx at mkdir, the special bits come at the commit. With the owner and group to copy too, only the owner
        // gets in until then
        let creationPermissions = srcAttrs.permission.map { srcPermissions in
            srcAttrs.ownership != nil
                ? FilePermissions.ownerReadWriteExecute
                : srcPermissions.intersection(.init(rawValue: 0o777)).union(.ownerReadWriteExecute)
        }
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))
        do {
            try Self.makeDir(baseOn: resolvedDstItemName, permissions: creationPermissions)
        } catch where error.kind == .alreadyExists {
            return .failure(error)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        let stat = try? Self.posixStat(forItemAt: resolvedDstItemName)
        let permissionsState = if let stat {
            addOwnerBitsForDirCopy(forDirAt: resolvedDstItemName, stat: stat)
        } else {
            CopyDirContext.DirPermissionsState(addedOwnerPermissionBits: [], existingSetIDBitsLost: false)
        }
        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openDirSearchHandle(for: resolvedDstItemName)
        } catch {
            Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                forItemAt: resolvedDstItemName,
                cachedAttrs: srcAttrs,
                dirPermissionsState: permissionsState,
                isExistingDir: false
            )
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        return .success(permissionsState: permissionsState, handle: handle)
    }

    /// Enters the existing directory at `path` to merge the source into it. Neither its owner and group nor the mode of
    /// the source are written before its commit: it only gets the owner bits it lacks.
    private mutating func overwriteDirectoryForCopy(
        itemName: ItemName,
        srcAttrs: borrowing CachedCopySrcItemAttrs, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCreationOrOverwriteResult {
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))
        let stat: PlatformInteropTypes.Stat
        do {
            stat = try Self.posixStat(forItemAt: resolvedDstItemName)
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .failure(.init(kind: .unknown))
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        guard FileKind(mode: stat.st_mode) == .directory else {
            try errorCollector.handleError(.init(kind: .notADirectory), operation: .copyContents)
            return .failure(.init(kind: .notADirectory))
        }
        let permissionsState = addOwnerBitsForDirCopy(forDirAt: resolvedDstItemName, stat: stat)
        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openDirSearchHandle(for: resolvedDstItemName)
        } catch {
            Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                forItemAt: resolvedDstItemName,
                cachedAttrs: srcAttrs,
                dirPermissionsState: permissionsState,
                isExistingDir: true
            )
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        return .success(permissionsState: permissionsState, handle: handle)
    }

    private mutating func skipDirectoryForCopy(
        itemName: ItemName,
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirSkipResult {
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))
        let stat: PlatformInteropTypes.Stat
        do {
            stat = try Self.posixStat(forItemAt: resolvedDstItemName)
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .error
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }
        guard FileKind(mode: stat.st_mode) == .directory else { return .skippedNonDir }
        let permissionsState = addOwnerBitsForDirCopy(forDirAt: resolvedDstItemName, stat: stat)
        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openDirSearchHandle(for: resolvedDstItemName)
        } catch {
            Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                forItemAt: resolvedDstItemName,
                cachedAttrs: .init(basicInfo: srcAttrs.basicInfo, membersToWrite: []),
                dirPermissionsState: permissionsState,
                isExistingDir: true
            )
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }
        return .skipped(permissionsState: permissionsState, handle: handle)
    }

    #endif


    fileprivate mutating func copyDir(
        itemName: ItemName,
        srcAttrs: consuming CachedCopySrcItemAttrs? = nil,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCopyResult {
        let resolvedSrcItemName = resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle))
        let srcAttrsInternal = switch consume srcAttrs {
            case .some(let srcAttrs): srcAttrs
            case .none: try cacheItemAttrsForCopy(forItemAt: resolvedSrcItemName)
        }
        guard let srcAttrsInternal else { return .error }
        guard srcAttrsInternal.type == .directory else {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .error
        }
        switch try createDirectory(itemName: itemName, srcAttrs: srcAttrsInternal, context: context) {
            case .success(let permissionsState, let handle):
                return .copied(srcAttrsInternal, permissionsState: permissionsState, isExistingDir: false, dstHandle: handle)
            case .failure(let error) where error.kind == .alreadyExists:
                switch options.existingTarget {
                    case .error: 
                        try errorCollector.handleError(error, operation: .copyContents)
                        return .error
                    case .skip: 
                        switch try skipDirectoryForCopy(itemName: itemName, srcAttrs: srcAttrsInternal, context: context) {
                            case .error: 
                                return .error
                            case .skippedNonDir: 
                                return .skippedNonDir
                            case .skipped(let permissionsState, let handle): 
                                return .skipped(srcAttrsInternal, permissionsState: permissionsState, dstHandle: handle)
                        }
                    case .overwrite:
                        switch try overwriteDirectoryForCopy(itemName: itemName, srcAttrs: srcAttrsInternal, context: context) {
                            case .success(let permissionsState, let handle):
                                return .copied(srcAttrsInternal, permissionsState: permissionsState, isExistingDir: true, dstHandle: handle)
                            case .failure(_):
                                return .error
                        }
                }
            case .failure(_):
                return .error
        }
    }

}



extension CopyItemHandler {

    fileprivate func restoreSrcDirAccessTime(
        srcDirHandleState: CopyDirContext.SrcHandleState,
        srcDirName: ItemName,
        srcAccessTime: FileTimeSpec
    ) {
        #if canImport(WinSDK)
        if let handle = srcDirHandleState.handle {
            try? handle
                .reOpen(withAccess: .writeAttributes, openOptions: [.directoryFile, .openReparsePoint])
                .setTimes(access: srcAccessTime, modification: nil)
        } else {
            try? Self.openHandleBestEffort(
                forItemAt: resolveItemName(srcDirName, relativeTo: .src(srcDirHandleState.parentHandle)),
                requiredAccess: .writeAttributes,
                followSymlink: false,
                isDir: true
            )
            .setTimes(access: srcAccessTime, modification: nil)
        }
        #else
        if let handle = srcDirHandleState.handle {
            handle.withOwnedHandle { ownedHandle in
                try? ownedHandle.setTimes(access: srcAccessTime, modification: nil)
            }
        } else {
            try? Self.setTimes(
                for: resolveItemName(srcDirName, relativeTo: .src(srcDirHandleState.parentHandle)), 
                access: srcAccessTime, modification: nil, creation: nil
            )
        }
        #endif
    }


    fileprivate mutating func cleanCopyDirContext(_ context: consuming CopyDirContext) {
        assert(context.pendingDirCommit == nil, "A pending directory commit cleans up after itself")
        while context.isStackNotEmpty {
            context.removeTopAndPerform { dirName, srcHandleState, state in
                if options.preserveSrcAccessTime {
                    restoreSrcDirAccessTime(
                        srcDirHandleState: srcHandleState, 
                        srcDirName: dirName,
                        srcAccessTime: state.cachedAttrs.basicInfo.times.lastAccess
                    )
                }
                #if canImport(WinSDK)
                Self.writeNonFinalizedPermissionsNoReport(
                    forHandle: state.dstHandle,
                    finalPermissions: state.permissionsState.finalPermissions
                )
                #elseif os(Linux) || os(Android)
                Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                    forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()),
                    cachedAttrs: state.cachedAttrs,
                    dirPermissionsState: state.permissionsState,
                    isExistingDir: state.isExistingDir
                )
                #else
                Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                    forHandle: state.dstHandle,
                    cachedAttrs: state.cachedAttrs,
                    dirPermissionsState: state.permissionsState,
                    isExistingDir: state.isExistingDir
                )
                #endif
            }
        }
    }


    /// Commits the copy of a directory whose entries are all copied: writes back the access time of its source, then
    /// its metadata. On Windows, while one of its named streams is being copied, the directory returns its pending
    /// commit instead, the first of its streams already opened: `copyDirectoryRecursiveStep` copies the rest of its
    /// streams and then its metadata in the following steps. Always `nil` on other platforms.
    fileprivate mutating func _commitDirCopy(
        dirName: ItemName,
        srcHandleState: CopyDirContext.SrcHandleState,
        state: consuming CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        if options.preserveSrcAccessTime {
            restoreSrcDirAccessTime(
                srcDirHandleState: srcHandleState,
                srcDirName: dirName,
                srcAccessTime: state.cachedAttrs.basicInfo.times.lastAccess
            )
        }

        #if canImport(WinSDK)
        return try commitDirCopyWindows(dirName: dirName, srcHandleState: srcHandleState, state: state)
        #else
        try commitDirCopyPosix(dirName: dirName, srcHandleState: srcHandleState, state: state)
        return nil
        #endif

    }


    #if !canImport(WinSDK)

    /// Commits the copy of a directory on POSIX through a handle to it: (on Darwin its extended attributes,) its times,
    /// its owner, group and mode, (on Darwin its ACL,) then its flags. A skipped directory only gets the owner bits it
    /// was given removed.
    ///
    /// The directory is off the stack already, so this commit writes the owner, group and mode itself whatever
    /// happens, best effort when an abort comes before them. On Linux and Android, where the held descriptor is an
    /// `O_PATH` one, the directory is reopened for reading through it; when that fails, the metadata is written by
    /// name relative to the held descriptor (`"."`).
    fileprivate mutating func commitDirCopyPosix(
        dirName: ItemName,
        srcHandleState: CopyDirContext.SrcHandleState,
        state: consuming CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) {

        let hasMetadataToCopy = !state.cachedAttrs.membersToWrite.isEmpty && options.hasMetadataToCopy

        // No metadata to write and no owner bits to take back
        guard hasMetadataToCopy || !state.permissionsState.addedOwnerPermissionBits.isEmpty else { return }

        #if canImport(Darwin)
        var srcHandle = MixedHandle.none
        #endif

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

        do {
            #if canImport(Darwin)
            let copyAclRequired = state.cachedAttrs.membersToWrite.contains([.permissions, .darwinACL])
            let copyXattrsRequired = state.cachedAttrs.membersToWrite.contains(.extendedAttributes)
            do {
                if copyAclRequired || copyXattrsRequired {
                    if let handle = srcHandleState.handle {
                        srcHandle = .view(handle)
                    } else {
                        srcHandle = .owned(try Self.openHandle(
                            for: resolveItemName(dirName, relativeTo: .src(srcHandleState.parentHandle)),
                            access: .readOnly, followSymlink: false, flags: [.posix.directory]
                        ))
                    }
                }
            } catch {
                if copyAclRequired { try errorCollector.handleError(error, operation: .copyDarwinACL) }
                if copyXattrsRequired { try errorCollector.handleError(error, operation: .copyExtendedAttributes) }
            }
            try srcHandle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
                try copyDarwinExtendedAttrs(fromHandle: ownedHandle, toHandle: state.dstHandle)
            }
            #endif
            // Times before the chown, once the directory belongs to someone else we may not set them anymore
            try writeCachedFileTimes(forHandle: state.dstHandle, cachedAttrs: state.cachedAttrs)
        } catch {
            // An abort before the owner, group and mode, so write them best effort like any directory left by an abort
            Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                forHandle: state.dstHandle, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
            )
            throw error
        }

        try writeDirOwnershipAndPermissions(
            forHandle: state.dstHandle, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
        )

        #if canImport(Darwin)
        try srcHandle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
            try copyDarwinACL(fromHandle: ownedHandle, toHandle: state.dstHandle)
        }
        #endif

        try writeCachedItemFlags(forHandle: state.dstHandle, cachedAttrs: state.cachedAttrs)

        #else

        let dstReOpenedHandle = try? state.dstHandle.openDescendant(
            at: ".", 
            options: .init(access: .readOnly, followSymlink: false, platformOpenFlagsDiff: .inserted(.posix.directory))
        )

        if dstReOpenedHandle != nil {

            do {
                // Times before the chown, once the directory belongs to someone else we may not set them anymore
                try writeCachedFileTimes(forHandle: dstReOpenedHandle!, cachedAttrs: state.cachedAttrs)
            } catch {
                // An abort before the owner, group and mode, so write them best effort like any directory left by an abort
                Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                    forHandle: dstReOpenedHandle!, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
                )
                throw error
            }

            try writeDirOwnershipAndPermissions(
                forHandle: dstReOpenedHandle!, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
            )

            try writeCachedItemFlags(forHandle: dstReOpenedHandle!, cachedAttrs: state.cachedAttrs)

        } else {

            do {
                // Times before the chown, once the directory belongs to someone else we may not set them anymore
                try writeCachedFileTimes(forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()), cachedAttrs: state.cachedAttrs)
            } catch {
                // An abort before the owner, group and mode, so write them best effort like any directory left by an abort
                Self.writeDirOwnershipAndPermissionsBestEffortNoReport(
                    forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()), 
                    cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
                )
                throw error
            }

            try writeDirOwnershipAndPermissions(
                forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()), 
                cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
            )

            try writeCachedItemFlags(forItemAt: .dirRelative(".", state.dstHandle.unownedHandle()), cachedAttrs: state.cachedAttrs)

        }

        #endif

        do {
            try state.close()
            #if canImport(Darwin)
            try srcHandle.close()
            #elseif os(Linux) || os(Android)
            try dstReOpenedHandle?.close()
            #endif
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

    }

    #else

    /// Commits the copy of a directory on Windows through a handle to the copied directory: its named streams, then its
    /// metadata. Returns the pending commit while one of its named streams is being copied, the first commit step
    /// already taken: `copyDirectoryRecursiveStep` takes the rest in the following steps. The directory is kept
    /// whatever happens to its streams.
    fileprivate mutating func commitDirCopyWindows(
        dirName: ItemName,
        srcHandleState: CopyDirContext.SrcHandleState,
        state: consuming CopyDirContext.DirState
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        // An existing directory the copy skips only gets back the permissions it had before the copy.
        let dirIsSkipped = state.isExistingDir && options.existingTarget == .skip
        guard !dirIsSkipped else {
            Self.writeNonFinalizedPermissionsNoReport(
                forHandle: state.dstHandle,
                finalPermissions: state.permissionsState.finalPermissions
            )
            return nil
        }

        var srcHandle: UnsafeSystemHandle? = nil
        var alternateStreams = [WindowsAlternateDataStream]()

        // The directory is off the stack already: until its permissions are handed over, an abort writes them back
        // here.
        do throws(RecursiveCopyAbortError) {

            var handle = MixedHandle.none
            if options.windowsCopyAlternateDataStreams {
                do {
                    if let h = srcHandleState.handle {
                        handle = .view(h)
                    } else {
                        handle = .owned(try Self.openHandleBestEffort(
                            forItemAt: resolveItemName(dirName, relativeTo: .src(srcHandleState.parentHandle)),
                            requiredAccess: .readAttributes,
                            followSymlink: false,
                            isDir: true
                        ))
                    }
                } catch {
                    try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                }
            }

            if handle.hasValue {
                alternateStreams = try handle.withOwnedHandle { ownedHandle throws(RecursiveCopyAbortError) in
                    try listWindowsAlternateDataStreamsForCopy(forHandle: ownedHandle)
                }!
                // The named streams of an encrypted directory are not copied, as those of an encrypted link.
                if !alternateStreams.isEmpty {
                    do throws(LowLevelError) {
                        let attributes = try handle.withOwnedHandle { ownedHandle throws(LowLevelError) in try ownedHandle.attributes() }!
                        if attributes.contains(.windows.isEncrypted) {
                            throw .init(kind: .unsupported)
                        }
                    } catch {
                        alternateStreams = []
                        try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                    }
                }
                if !alternateStreams.isEmpty {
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

            if !alternateStreams.isEmpty, !Self.windowsVolumeSupportsNamedStreams(forHandle: state.dstHandle) {
                alternateStreams = []
            }

        } catch {
            Self.writeNonFinalizedPermissionsNoReport(
                forHandle: state.dstHandle,
                finalPermissions: state.permissionsState.finalPermissions
            )
            throw error
        }

        if !alternateStreams.isEmpty, let srcHandle = srcHandle.take() {
            return try commitDirStepWindows(.init(
                srcAttrs: state.cachedAttrs,
                permissionsState: state.permissionsState,
                isExistingDir: state.isExistingDir,
                contentContext: .init(
                    srcHandle: srcHandle,
                    dstHandle: state.dstHandle,
                    hasMainStream: false,
                    pendingAlternateStreams: alternateStreams
                )
            ))
        }

        try writeDirMetadataWindows(
            dstHandle: state.dstHandle,
            srcAttrs: state.cachedAttrs,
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
    /// The access time of the source was written back when the commit started.
    fileprivate mutating func commitDirStepWindows(
        _ pendingDirCommit: consuming CopyDirContext.PendingDirCommit
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        let contentResult: ContentStepResult
        do {
            contentResult = try copyItemContentStep(&pendingDirCommit.contentContext)
        } catch {
            Self.writeNonFinalizedPermissionsNoReport(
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

        try writeDirMetadataWindows(
            dstHandle: pendingDirCommit.contentContext.dstHandle,
            srcAttrs: pendingDirCommit.srcAttrs,
            finalPermissions: pendingDirCommit.permissionsState.finalPermissions,
            isExistingDir: pendingDirCommit.isExistingDir
        )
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
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        finalPermissions: borrowing ItemFinalPermissions,
        isExistingDir: Bool
    ) throws(RecursiveCopyAbortError) {

        do {
            try writeCachedExtendedAttributes(forHandle: dstHandle, cachedAttrs: srcAttrs)
            try writeCachedFileTimes(forHandle: dstHandle, cachedAttrs: srcAttrs)
        } catch {
            Self.writeNonFinalizedPermissionsNoReport(forHandle: dstHandle, finalPermissions: finalPermissions)
            throw error
        }

        try writeCachedOwnershipAndPermissions(
            forHandle: dstHandle,
            cachedAttrs: srcAttrs,
            finalPermissions: finalPermissions,
            isExistingDir: isExistingDir
        )

        try writeCachedItemFlags(forHandle: dstHandle, cachedAttrs: srcAttrs)

    }

    #endif



}



extension CopyItemHandler {

    mutating func startCopyDirectoryRecursive(srcAttrs: consuming CachedCopySrcItemAttrs, context: inout CopyContext) throws(RecursiveCopyAbortError) {

        precondition(context.dirContext == nil, "There is already an in-progress directory copy context")
        precondition(context.itemContext == nil, "There is already an in-progress item copy context")

        try checkCancellationRequest()

        assert(srcAttrs.type == .directory, "srcAttrs must represent a directory")

        context.dirContext = .init(enumerator: .init(path: srcAbsolutePath(of: .init()), delayStreamClose: true))

        switch try copyDir(itemName: .copyRoot, srcAttrs: srcAttrs, context: context) {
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


    mutating func copyDirectoryRecursiveStep(context: inout CopyContext) throws(RecursiveCopyAbortError) {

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
            if try _copyDirectoryRecursiveStep(context: &context) == .completed {
                cleanCopyDirContext(context.dirContext.take()!)
            }
        } catch {
            cleanCopyDirContext(context.dirContext.take()!)
            throw error
        }

    }


    private mutating func _copyDirectoryRecursiveStep(context: inout CopyContext) throws(RecursiveCopyAbortError) -> StepResult {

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
                errorCollector.currentItemRelativePath = dirContext.currentDirRelativePath
                try errorCollector.handleErrorAndAbort(err, operation: .copyContents)
            case .success(.none):
                // Finishing the root dir
                errorCollector.currentItemRelativePath = .init(root: nil)
                // The commit is stored once the access to the directory context through `dirContext` has ended. The
                // copy of the tree is complete unless the root has named streams left to copy.
                dirContext.pendingDirCommit = try dirContext.removeTopAndPerform(commitDirCopy)
                assert(dirContext.isStackEmpty, "Internal error: Unexpected non-empty dirAttrsStack after dir traversal")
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
                // The commit is stored once the access to the directory context through `dirContext` has ended.
                dirContext.pendingDirCommit = try dirContext.removeTopAndPerform(commitDirCopy)
                return .paused
            case .success(.entry(let e)):
                errorCollector.currentItemRelativePath = e.path
                entry = e
        }

        // technically not necessary since the enumerator will skip '.' and '..' by default, just be defensive
        guard entry.path.lastComponent?.kind == .regular else { return .paused }

        // the enumerator's element paths are already relative to the source root, which is the copy root here
        let itemName = ItemName(entry.name)

        switch entry.type {
            case .regular:
                try startCopyFile(itemName: itemName, context: &context)
            case .symlink:
                try copySymlink(itemName: itemName, context: &context)
            case .directory:
                switch try copyDir(itemName: itemName, context: context) {
                    case .success(let state):
                        dirContext.push(name: entry.name, state: state)
                    case .skippedNonDir:
                        dirContext.skipDescendants = true
                    case .error:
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
