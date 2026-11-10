import FileSystemCore
import BasicContainers
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    #if canImport(WinSDK)
    /// What the commit of a directory needs to finish its permissions: the DACL it is to end with, or the one an
    /// existing directory had before the copy widened it.
    struct DirPermissionsState: ~Copyable {
        let finalPermissions: ItemFinalPermissions
    }
    #else
    /// What entering a directory of the copy did to its mode, kept until the directory is committed.
    struct DirPermissionsState {
        /// The owner bits (u+rwx) the copy added so that the entries could be copied into the directory, removed
        /// again from the mode it has at its commit.
        let addedOwnerPermissionBits: FilePermissions
        /// Whether the directory lost set-ID bits when the owner bits were added: a kernel that does not count the
        /// process in the group of the directory (another file system group id, an id unmapped in a user namespace)
        /// silently drops its set-group-ID.
        let existingSetIDBitsLost: Bool
    }
    #endif

    struct DirState: ~Copyable {
        let cachedAttrs: CachedCopySrcItemAttrs
        let permissionsState: DirPermissionsState
        /// Whether the directory was there before the copy, merged into or skipped, rather than made by it.
        let isExistingDir: Bool
    }

    struct RecursiveCopyDirStack: ~Copyable {

        fileprivate private(set) var dirStack: UniqueArray<DirState> = .init()
        fileprivate private(set) var currDirRelativePath: FilePath = .init(root: nil)

        var isEmpty: Bool { dirStack.isEmpty }
        var isNotEmpty: Bool { !isEmpty }

        fileprivate mutating func push(name: FilePath.Component?, state: consuming DirState) {
            if self.isEmpty {
                assert(name == nil, "Internal error: Unexpected non-empty name when pushing to an empty dirAttrsStack")
            } else {
                assert(name != nil, "Internal error: Unexpected empty name when pushing to a non-empty dirAttrsStack")
            }
            dirStack.append(state)
            if let name {
                currDirRelativePath.append(name)
            }
        }

        fileprivate mutating func removeTopAndPerform<R: ~Copyable, E: Error>(
            _ action: (_ relativePath: FilePath, _ state: consuming DirState) throws(E) -> R
        ) throws(E) -> R {
            assert(isNotEmpty, "Internal error: Unexpected empty dirAttrsStack when removing top")
            let state = dirStack.removeLast()
            defer { currDirRelativePath.removeLastComponent() }
            return try action(currDirRelativePath, state)
        }

    }

    struct CopyDirContext: ~Copyable {

        /// The commit of a directory whose entries are all copied, while its named streams are copied one block per
        /// step before its metadata is written. Only made on Windows.
        struct PendingDirCommit: ~Copyable {
            let relativePath: FilePath
            let srcAttrs: CachedCopySrcItemAttrs
            let permissionsState: DirPermissionsState
            var contentContext: CopyItemContentContext

            /// Closes the handles of the directory on both sides.
            consuming func close() throws(LowLevelError) {
                try contentContext.close()
            }
        }

        fileprivate var dirStack: RecursiveCopyDirStack
        fileprivate var enumerator: DirectoryEntryRecursiveEnumerator
        fileprivate var skipDescendants: Bool = false
        /// The commit of the directory last left, while its named streams are copied: no entry is enumerated meanwhile.
        fileprivate var pendingDirCommit: PendingDirCommit? = nil

        #if canImport(WinSDK)
        var stackTopHasPermissionsInheritanceFinalized: Bool {
            func value(_ state: borrowing DirState) -> Bool {
                state.permissionsState.finalPermissions.isInheritanceFinalized
            }
            guard dirStack.isNotEmpty else { return true }
            return value(dirStack.dirStack[dirStack.dirStack.count - 1])
        }

        var stackTopFinalPermissions: WindowsRawSecurityDescriptor.View? {
            @_lifetime(borrow self) get {
                @_lifetime(borrow state)
                func value(_ state: borrowing DirState) -> WindowsRawSecurityDescriptor.View? {
                    state.permissionsState.finalPermissions.finalPermissions
                }
                guard dirStack.isNotEmpty else { return nil }
                return _overrideLifetime(value(dirStack.dirStack[dirStack.dirStack.count - 1]), borrowing: self)
            }
        }
        #endif

    }

}



extension CopyItemHandler {

    fileprivate enum DirCopyResult: ~Copyable {
        case success(DirState)
        case skippedNonDir
        case error
        static func copied(_ srcAttrs: consuming CachedCopySrcItemAttrs, permissionsState: consuming DirPermissionsState, isExistingDir: Bool) -> Self {
            .success(.init(cachedAttrs: srcAttrs, permissionsState: permissionsState, isExistingDir: isExistingDir))
        }
        static func skipped(_ srcAttrs: consuming CachedCopySrcItemAttrs, permissionsState: consuming DirPermissionsState) -> Self {
            .success(.init(cachedAttrs: .init(basicInfo: srcAttrs.basicInfo, membersToWrite: []), permissionsState: permissionsState, isExistingDir: true))
        }
    }

    fileprivate enum DirSkipResult: ~Copyable {
        case skipped(permissionsState: DirPermissionsState)
        case skippedNonDir
        case error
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
        at path: FilePath, 
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> Result<DirPermissionsState, LowLevelError> {
        var requiredAccessForNonExclusiveCreate = [.addFile, .addSubdirectory, .readAttributes, .synchronize] as WindowsAccessMask
        if !options.metadataCopyOptions.isDisjoint(with: [.attributes, .timestamps]) { requiredAccessForNonExclusiveCreate.insert(.writeAttributes) }
        if srcAttrs.extendedAttributes != nil { requiredAccessForNonExclusiveCreate.insert(.writeExtendedAttrs) }
        let creationResult = makeWindowsTmpItem(
            parentPath: path.removingLastComponent(), 
            srcSD: srcAttrs.sdView, 
            context: context, 
            requiredAccessForNonExclusiveCreate: requiredAccessForNonExclusiveCreate, 
            isDir: true,
            creationOperation: { _, permissions throws(LowLevelError) in
                if let permissions {
                    try InternalFS.mkdir(at: path, permissions: permissions)
                } else {
                    try InternalFS.mkdir(at: path, permissions: nil)
                }
            }
        )
        switch consume creationResult {
            case .success(_, .finalized(.none), let permissionCopyError):
                if let permissionCopyError {
                    try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                }
                let creationSD = try? InternalFS.getFileSecurity(forItemAt: path, flags: .dacl, followSymlink: false)
                return .success(.init(finalPermissions: .finalized(creationSD)))
            case .success(_, let finalPermissions, let permissionCopyError):
                if let permissionCopyError {
                    try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                }
                return .success(.init(finalPermissions: finalPermissions))
            case .failure(let error, _) where error.kind == .alreadyExists:
                return .failure(error)
            case .failure(let error, let operation):
                try errorCollector.handleError(error, operation: operation)
                return .failure(error)
        }
    }

    private mutating func overwriteDirectoryForCopy(
        at path: FilePath, 
        srcAttrs: borrowing CachedCopySrcItemAttrs
    ) throws(RecursiveCopyAbortError) -> Result<DirPermissionsState, LowLevelError> {
        switch Result(catching: { () throws(LowLevelError) in try InternalFS.type(ofItemAt: path) }) {
            case .success(.directory): 
                break
            case .failure(let error) where error.kind == .notFound:
                try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
                return .failure(.init(kind: .unknown))
            case .failure(let error): 
                try errorCollector.handleError(error, operation: .copyContents)
                return .failure(error)
            default: 
                try errorCollector.handleError(.init(kind: .notADirectory), operation: .copyContents)
                return .failure(.init(kind: .notADirectory))
        }
        guard let existingSD = try? InternalFS.getFileSecurity(forItemAt: path, flags: [.dacl, .owner, .group], followSymlink: false) else {
            return .success(.init(finalPermissions: .finalized(nil)))
        }
        var requiredAccessForDir = [.addFile, .addSubdirectory, .deleteChild, .readAttributes, .synchronize] as WindowsAccessMask
        if !options.metadataCopyOptions.isDisjoint(with: [.attributes, .timestamps]) { requiredAccessForDir.insert(.writeAttributes) }
        if srcAttrs.extendedAttributes != nil { requiredAccessForDir.insert(.writeExtendedAttrs) }
        if let effectiveAccessMask = try? effectiveAccessMaskForCurrentProcess(whenAccessing: existingSD),
           effectiveAccessMask.contains(requiredAccessForDir)
        {
            return .success(.init(finalPermissions: .finalized(existingSD)))
        } else {
            do {
                let extendedSD = try makeCurrentUserExtendedPermissionsForDirCopy(existingSD.makeAbsolute())
                try setSecurityDescriptor(forItemAt: path, with: extendedSD.view)
                return options.metadataCopyOptions.contains(.permissions)
                    ? .success(.init(finalPermissions: .inheritanceFinalized(existingSD)))
                    : .success(.init(finalPermissions: .recoveryWithInheritanceFinalized(existingSD)))
            } catch {
                return .success(.init(finalPermissions: .finalized(existingSD)))
            }
        }
    }

    private mutating func skipDirectoryForCopy(at path: FilePath, srcAttrs: borrowing CachedCopySrcItemAttrs) throws(RecursiveCopyAbortError) -> DirSkipResult {
        switch Result(catching: { () throws(LowLevelError) in try InternalFS.type(ofItemAt: path) }) {
            case .success(.directory): 
                break
            case .failure(let error) where error.kind == .notFound:
                try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
                return .error
            case .failure(let error):
                try errorCollector.handleError(error, operation: .copyContents)
                return .error
            default: 
                return .skippedNonDir
        }
        guard let existingSD = try? InternalFS.getFileSecurity(forItemAt: path, flags: [.dacl, .owner, .group], followSymlink: false) else {
            return .skipped(permissionsState: .init(finalPermissions: .finalized(nil)))
        }
        let requiredAccessForDir = [.addFile, .addSubdirectory, .deleteChild, .readAttributes, .synchronize] as WindowsAccessMask
        if let effectiveAccessMask = try? effectiveAccessMaskForCurrentProcess(whenAccessing: existingSD),
           effectiveAccessMask.contains(requiredAccessForDir)
        {
            return .skipped(permissionsState: .init(finalPermissions: .finalized(existingSD)))
        } else {
            do {
                let extendedSD = try makeCurrentUserExtendedPermissionsForDirCopy(existingSD.makeAbsolute())
                try setSecurityDescriptor(forItemAt: path, with: extendedSD.view)        
                return .skipped(permissionsState: .init(finalPermissions: .recoveryWithInheritanceFinalized(existingSD)))
            } catch {
                return .skipped(permissionsState: .init(finalPermissions: .finalized(existingSD)))
            }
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
    private func addOwnerBitsForDirCopy(at path: FilePath, stat: PlatformInteropTypes.Stat) -> DirPermissionsState {
        let mode = FilePermissions(rawValue: stat.st_mode & 0o7777)
        let addedOwnerBits = FilePermissions.ownerReadWriteExecute.subtracting(mode)
        // Only our own directory, and with setgid only when we are in its group. A chmod from outside the group drops
        // that bit for good
        guard
            !addedOwnerBits.isEmpty,
            geteuid() == stat.st_uid,
            !mode.contains(.setGroupID) || getegid() == stat.st_gid || (try? getGroups().contains(stat.st_gid)) == true
        else {
            return .init(addedOwnerPermissionBits: [], existingSetIDBitsLost: false)
        }
        // Just one try. Retrying with fewer bits would only drop the directory's own set-ID bits, and a failure is not
        // reported, the entries may just fail later
        do {
            try InternalFS.setPosixPermissions(
                forItemAt: path, 
                permissions: mode.union(.ownerReadWriteExecute),
                followSymlink: false
            )
        } catch {
            return .init(addedOwnerPermissionBits: [], existingSetIDBitsLost: false)
        }
        // Read the mode back when it had set-ID bits. A kernel that sees the group differently drops setgid and still
        // returns success
        let setIDBits = mode.intersection([.setUserID, .setGroupID])
        let setIDBitsLost = if !setIDBits.isEmpty, let stat = try? InternalFS.ulstat(path) {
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
        at path: FilePath, 
        srcAttrs: borrowing CachedCopySrcItemAttrs, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> Result<DirPermissionsState, LowLevelError> {
        // Only rwx at mkdir, the special bits come at the commit. With the owner and group to copy too, only the owner
        // gets in until then
        let creationPermissions = srcAttrs.permission.map { srcPermissions in
            srcAttrs.ownership != nil
                ? FilePermissions.ownerReadWriteExecute
                : srcPermissions.intersection(.init(rawValue: 0o777)).union(.ownerReadWriteExecute)
        }
        do {
            try InternalFS.mkdir(at: path, permissions: creationPermissions)
        } catch where error.kind == .alreadyExists {
            return .failure(error)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        guard let stat = try? InternalFS.ulstat(path) else { 
            return .success(.init(addedOwnerPermissionBits: [], existingSetIDBitsLost: false))
        }
        return .success(addOwnerBitsForDirCopy(at: path, stat: stat))
    }

    /// Enters the existing directory at `path` to merge the source into it. Neither its owner and group nor the mode of
    /// the source are written before its commit: it only gets the owner bits it lacks.
    private mutating func overwriteDirectoryForCopy(at path: FilePath, srcAttrs: borrowing CachedCopySrcItemAttrs) throws(RecursiveCopyAbortError) -> Result<DirPermissionsState, LowLevelError> {
        let stat: PlatformInteropTypes.Stat
        do {
            stat = try InternalFS.ulstat(path)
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
        return .success(addOwnerBitsForDirCopy(at: path, stat: stat))
    }

    private mutating func skipDirectoryForCopy(at path: FilePath, srcAttrs: borrowing CachedCopySrcItemAttrs) throws(RecursiveCopyAbortError) -> DirSkipResult {
        let stat: PlatformInteropTypes.Stat
        do {
            stat = try InternalFS.ulstat(path)
        } catch where error.kind == .notFound {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return .error
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .error
        }
        guard FileKind(mode: stat.st_mode) == .directory else { return .skippedNonDir }
        return .skipped(permissionsState: addOwnerBitsForDirCopy(at: path, stat: stat))
    }

    #endif


    fileprivate mutating func copyDir(
        itemRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs? = nil,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> DirCopyResult {
        let dstPath = dstAbsolutePath(of: itemRelativePath)
        let srcAttrsInternal = switch consume srcAttrs {
            case .some(let srcAttrs): srcAttrs
            case .none: try cacheItemAttrsForCopy(forItemAt: itemRelativePath)
        }
        guard let srcAttrsInternal else { return .error }
        guard srcAttrsInternal.type == .directory else {
            preconditionFailure("srcAttrs must represent a directory")
        }
        switch try createDirectory(at: dstPath, srcAttrs: srcAttrsInternal, context: context) {
            case .success(let permissionsState):
                return .copied(srcAttrsInternal, permissionsState: permissionsState, isExistingDir: false)
            case .failure(let error) where error.kind == .alreadyExists:
                switch options.existingTarget {
                    case .error: 
                        try errorCollector.handleError(error, operation: .copyContents)
                        return .error
                    case .skip: 
                        switch try skipDirectoryForCopy(at: dstPath, srcAttrs: srcAttrsInternal) {
                            case .error: 
                                return .error
                            case .skippedNonDir: 
                                return .skippedNonDir
                            case .skipped(let permissionsState): 
                                return .skipped(srcAttrsInternal, permissionsState: permissionsState)
                        }
                    case .overwrite:
                        switch try overwriteDirectoryForCopy(at: dstPath, srcAttrs: srcAttrsInternal) {
                            case .success(let permissionsState):
                                return .copied(srcAttrsInternal, permissionsState: permissionsState, isExistingDir: true)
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

    mutating func startCopyDirectoryRecursive(srcAttrs: consuming CachedCopySrcItemAttrs, context: inout CopyContext) throws(RecursiveCopyAbortError) {

        precondition(context.dirContext == nil, "There is already an in-progress directory copy context")
        precondition(context.itemContext == nil, "There is already an in-progress item copy context")

        try checkCancellationRequest()

        assert(srcAttrs.type == .directory, "srcAttrs must represent a directory")

        context.dirContext = .init(dirStack: .init(), enumerator: .init(path: srcAbsolutePath(of: .init())))

        switch try copyDir(itemRelativePath: .init(), srcAttrs: srcAttrs, context: context) {
            case .success(let dirState):
                context.dirContext?.dirStack.push(name: nil, state: dirState)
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
                if dirContext.pendingDirCommit == nil, dirContext.dirStack.isEmpty {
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


    fileprivate mutating func cleanCopyDirContext(_ context: consuming CopyDirContext) {
        assert(context.pendingDirCommit == nil, "A pending directory commit cleans up after itself")
        while context.dirStack.isNotEmpty {
            context.dirStack.removeTopAndPerform { dirRelativePath, state in
                if options.preserveSrcAccessTime {
                    try? InternalFS.setTimes(
                        forItemAt: srcAbsolutePath(of: dirRelativePath),
                        access: state.cachedAttrs.basicInfo.times.lastAccess,
                        modification: nil,
                        followSymlink: false
                    )
                }
                #if canImport(WinSDK)
                writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsolutePath(of: dirRelativePath), state.permissionsState.finalPermissions)
                #else
                writeDirOwnershipAndPermissionsBestEffort(
                    forItemAt: dstAbsolutePath(of: dirRelativePath),
                    cachedAttrs: state.cachedAttrs,
                    dirPermissionsState: state.permissionsState,
                    isExistingDir: state.isExistingDir
                )
                #endif
            }
        }
    }


    #if canImport(WinSDK)
    /// Writes back by path, ignoring errors, the permissions of a copied directory that are not in place yet: those
    /// still to write, or those an existing directory had before they were extended for the copy.
    fileprivate func writeNonFinalizedPermissionsBestEffort(forItemAt path: FilePath, _ permissions: borrowing ItemFinalPermissions) {
        func write(_ permissions: borrowing PlatformPermissions) {
            try? setSecurityDescriptor(forItemAt: path, with: permissions.view)
        }
        switch permissions {
            case .some(let permissions): write(permissions)
            case .inheritanceFinalized(.some(let permissions)): write(permissions)
            case .recovery(let permissions): write(permissions)
            case .recoveryWithInheritanceFinalized(let permissions): write(permissions)
            default: break
        }
    }


    fileprivate mutating func writeNonFinalizedPermissions(
        forHandle handle: borrowing UnsafeSystemHandle, 
        _ permissions: borrowing ItemFinalPermissions
    ) throws(RecursiveCopyAbortError) -> Bool {
        func write(_ permissions: borrowing PlatformPermissions) throws(LowLevelError) {
            try setSecurityDescriptor(forHandle: handle, with: permissions.view)
        }
        switch permissions {
            case .some(let permissions):
                do {
                    try write(permissions)
                    return true
                } catch {
                    try errorCollector.handleError(error, operation: .copyPermissions)
                }
            case .inheritanceFinalized(.some(let permissions)): 
                do {
                    try write(permissions)
                    return true
                } catch {
                    try errorCollector.handleError(error, operation: .copyPermissions)
                }
            case .recovery(let permissions): 
                return (try? write(permissions)) != nil
            case .recoveryWithInheritanceFinalized(let permissions): 
                return (try? write(permissions)) != nil
            default: return true
        }
        return false
    }
    #endif


    /// Commits the copy of a directory whose entries are all copied: writes back the access time of its source, then
    /// its metadata. On Windows, while one of its named streams is being copied, the directory returns its pending
    /// commit instead, the first of its streams already opened: `copyDirectoryRecursiveStep` copies the rest of its
    /// streams and then its metadata in the following steps. Always `nil` on other platforms.
    fileprivate mutating func _commitDirCopy(
        dirRelativePath: FilePath,
        state: consuming DirState
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        if options.preserveSrcAccessTime {
            try? InternalFS.setTimes(
                forItemAt: srcAbsolutePath(of: dirRelativePath),
                access: state.cachedAttrs.basicInfo.times.lastAccess,
                modification: nil,
                followSymlink: false
            )
        }

        #if canImport(WinSDK)
        return try commitDirCopyWindows(dirRelativePath: dirRelativePath, state: state)
        #else
        try commitDirCopyPosix(dirRelativePath: dirRelativePath, state: state)
        return nil
        #endif

    }


    #if !canImport(WinSDK)

    /// Commits the copy of a directory on POSIX through a handle to it: (on Darwin its extended attributes,) its times,
    /// its owner, group and mode, (on Darwin its ACL,) then its flags. A skipped directory only gets the owner bits it
    /// was given removed.
    ///
    /// The directory is off the stack already, so this commit writes the owner, group and mode itself whatever
    /// happens: by path when the directory cannot be opened, and best effort when an abort comes before them.
    fileprivate mutating func commitDirCopyPosix(
        dirRelativePath: FilePath,
        state: consuming DirState
    ) throws(RecursiveCopyAbortError) {

        let dstPath = dstAbsolutePath(of: dirRelativePath)
        let hasMetadataToCopy = !state.cachedAttrs.membersToWrite.isEmpty && options.hasMetadataToCopy

        // No metadata to write and no owner bits to take back
        guard hasMetadataToCopy || !state.permissionsState.addedOwnerPermissionBits.isEmpty else { return }

        let dstHandle: UnsafeSystemHandle
        do {
            dstHandle = try UnsafeSystemHandle.open(
                at: dstPath, 
                openOptions: .init(access: .readOnly, platformOpenFlagsDiff: .inserted([.posix.directory, .posix.noFollow]))
            )
        } catch {
            // Only this failure is reported, the rest goes by path without reporting anything
            defer {
                writeDirOwnershipAndPermissionsBestEffort(
                    forItemAt: dstPath, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
                )
            }
            if hasMetadataToCopy {
                try errorCollector.handleError(error, operation: .copyMetadata)
            }
            return
        }

        #if canImport(Darwin)
        var srcHandle: UnsafeSystemHandle?
        #endif

        do {

            #if canImport(Darwin)
            do {
                let copyEAOrAclRequired = state.cachedAttrs.membersToWrite.contains(.extendedAttributes) 
                    || state.cachedAttrs.membersToWrite.contains([.darwinACL, .permissions])
                if copyEAOrAclRequired {
                    srcHandle = try UnsafeSystemHandle.open(
                        at: srcAbsolutePath(of: dirRelativePath), 
                        openOptions: .init(access: .readOnly, platformOpenFlagsDiff: .inserted([.posix.directory, .posix.noFollow]))
                    )
                }
            } catch {
                if options.metadataCopyOptions.contains(.extendedAttributes) {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
                if options.metadataCopyOptions.contains([.darwinACL, .permissions]) {
                    try errorCollector.handleError(error, operation: .copyDarwinACL)
                }
            }
            if srcHandle != nil {
                try copyDarwinExtendedAttrs(fromHandle: srcHandle!, toHandle: dstHandle)
            }
            #endif

            // Times before the chown, once the directory belongs to someone else we may not set them anymore
            try writeCachedFileTimes(forHandle: dstHandle, cachedAttrs: state.cachedAttrs)

        } catch {
            // An abort before the owner, group and mode, so write them best effort like any directory left by an abort
            writeDirOwnershipAndPermissionsBestEffort(
                forItemAt: dstPath, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
            )
            throw error
        }

        try writeDirOwnershipAndPermissions(
            forHandle: dstHandle, cachedAttrs: state.cachedAttrs, dirPermissionsState: state.permissionsState, isExistingDir: state.isExistingDir
        )

        #if canImport(Darwin)
        if srcHandle != nil {
            try copyDarwinACL(fromHandle: srcHandle!, toHandle: dstHandle)
        }
        #endif

        try writeCachedItemFlags(forHandle: dstHandle, cachedAttrs: state.cachedAttrs)

        do {
            try dstHandle.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        #if canImport(Darwin)
        do {
            try srcHandle?.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }
        #endif

    }

    #else

    /// Commits the copy of a directory on Windows through a handle to the copied directory: its named streams, then its
    /// metadata. Returns the pending commit while one of its named streams is being copied, the first commit step
    /// already taken: `copyDirectoryRecursiveStep` takes the rest in the following steps. The directory is kept
    /// whatever happens to its streams.
    fileprivate mutating func commitDirCopyWindows(
        dirRelativePath: FilePath,
        state: consuming DirState
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        let dstAbsPath = dstAbsolutePath(of: dirRelativePath)

        // An existing directory the copy skips only gets back the permissions it had before the copy.
        let dirIsSkipped = state.isExistingDir && options.existingTarget == .skip
        guard !dirIsSkipped else {
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, state.permissionsState.finalPermissions)
            return nil
        }

        var srcHandle: UnsafeSystemHandle? = nil
        var alternateStreams = [WindowsAlternateDataStream]()
        var dstHandle: UnsafeSystemHandle? = nil

        // The directory is off the stack already: until its permissions are handed over, an abort writes them back
        // here.
        do throws(RecursiveCopyAbortError) {

            if options.windowsCopyAlternateDataStreams {
                let handle: UnsafeSystemHandle?
                do {
                    handle = try UnsafeSystemHandle.open(
                        at: srcAbsolutePath(of: dirRelativePath),
                        openOptions: .init(
                            access: .none,
                            followSymlink: false,
                            platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                            windowsExtraAccess: .readAttributes
                        )
                    )
                } catch {
                    try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                    handle = nil
                }
                if let handle {
                    alternateStreams = try listWindowsAlternateDataStreamsForCopy(forHandle: handle)
                    // The named streams of an encrypted directory are not copied, as those of an encrypted link.
                    if !alternateStreams.isEmpty {
                        do throws(LowLevelError) {
                            if try handle.attributes().contains(.windows.isEncrypted) {
                                throw .init(kind: .unsupported)
                            }
                        } catch {
                            alternateStreams = []
                            try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                        }
                    }
                    if !alternateStreams.isEmpty {
                        srcHandle = consume handle
                    }
                }
            }

            if state.permissionsState.finalPermissions.hasPermissionsToWrite || options.hasMetadataToCopy || !alternateStreams.isEmpty {
                var requiredAccess = [.readAttributes] as WindowsAccessMask
                if !options.metadataCopyOptions.isDisjoint(with: [.attributes, .timestamps]) { requiredAccess.insert(.writeAttributes) }
                var bestEffortAccess = [WindowsAccessMask]()
                if state.cachedAttrs.extendedAttributes != nil { bestEffortAccess.append(.writeExtendedAttrs) }
                if state.permissionsState.finalPermissions.hasPermissionsToWrite { bestEffortAccess.append(.writeDAC) }
                do {
                    dstHandle = try openHandleBestEffort(
                        forItemAt: dstAbsPath,
                        requiredAccess: requiredAccess,
                        bestEffortAccess: bestEffortAccess,
                        platformOpenFlagsDiff: .inserted(.windows.backupSemantics)
                    )
                } catch {
                    if !alternateStreams.isEmpty {
                        try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                    }
                    if options.hasMetadataToCopy {
                        try errorCollector.handleError(error, operation: .copyMetadata)
                    }
                }
            }

            if !alternateStreams.isEmpty, dstHandle != nil, !windowsVolumeSupportsNamedStreams(forHandle: dstHandle!) {
                alternateStreams = []
            }

        } catch {
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, state.permissionsState.finalPermissions)
            throw error
        }

        if !alternateStreams.isEmpty, let dstHandle = dstHandle.take(), let srcHandle = srcHandle.take() {
            return try commitDirStepWindows(.init(
                relativePath: dirRelativePath,
                srcAttrs: state.cachedAttrs,
                permissionsState: state.permissionsState,
                contentContext: .init(
                    srcHandle: srcHandle,
                    dstHandle: dstHandle,
                    hasMainStream: false,
                    pendingAlternateStreams: alternateStreams
                )
            ))
        }

        if let dstHandle {
            try writeDirMetadataWindows(
                dstAbsPath: dstAbsPath,
                dstHandle: dstHandle,
                srcAttrs: state.cachedAttrs,
                finalPermissions: state.permissionsState.finalPermissions
            )
            do {
                try dstHandle.close()
            } catch { try errorCollector.handleError(error, operation: .releaseResources) }
        } else {
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, state.permissionsState.finalPermissions)
        }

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

        let dstAbsPath = dstAbsolutePath(of: pendingDirCommit.relativePath)

        let contentResult: ContentStepResult
        do {
            contentResult = try copyItemContentStep(&pendingDirCommit.contentContext)
        } catch {
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, pendingDirCommit.permissionsState.finalPermissions)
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
            dstAbsPath: dstAbsPath,
            dstHandle: pendingDirCommit.contentContext.dstHandle,
            srcAttrs: pendingDirCommit.srcAttrs,
            finalPermissions: pendingDirCommit.permissionsState.finalPermissions
        )
        do {
            try pendingDirCommit.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }


    /// Writes the metadata of a copied directory through `dstHandle`: extended attributes, times, DACL and attributes.
    /// Permissions that cannot be written through the handle are written back by path, also when an error aborts the
    /// copy.
    fileprivate mutating func writeDirMetadataWindows(
        dstAbsPath: FilePath,
        dstHandle: borrowing UnsafeSystemHandle,
        srcAttrs: borrowing CachedCopySrcItemAttrs,
        finalPermissions: borrowing ItemFinalPermissions
    ) throws(RecursiveCopyAbortError) {

        var permissionsRecovered = false
        defer {
            // Always try to recover the permissions
            if !permissionsRecovered {
                writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, finalPermissions)
            }
        }

        try writeCachedExtendedAttributes(forHandle: dstHandle, cachedAttrs: srcAttrs)
        try writeCachedFileTimes(forHandle: dstHandle, cachedAttrs: srcAttrs)
        permissionsRecovered = try writeNonFinalizedPermissions(forHandle: dstHandle, finalPermissions)

        try writeCachedItemFlags(forHandle: dstHandle, cachedAttrs: srcAttrs)

    }

    #endif


    private mutating func _copyDirectoryRecursiveStep(context: inout CopyContext) throws(RecursiveCopyAbortError) -> StepResult {

        try checkCancellationRequest()

        func commitDirCopy(
            dirRelativePath: FilePath, 
            state: consuming DirState
        ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {
            try _commitDirCopy(dirRelativePath: dirRelativePath, state: state)
        }

        var dirContext: CopyDirContext { 
            _read { yield context.dirContext! }
            _modify { yield &context.dirContext! }
        }

        let entryResult = Result { () throws(LowLevelError) in
            try dirContext.enumerator.next(skipDescendants: dirContext.skipDescendants)
        }

        dirContext.skipDescendants = false

        let entry: DirectoryEntry

        switch entryResult {
            case .failure(let err):
                errorCollector.currentItemRelativePath = dirContext.enumerator.currentDirRelativePath
                try errorCollector.handleErrorAndAbort(err, operation: .copyContents)
            case .success(.none):
                // Finishing the root dir
                errorCollector.currentItemRelativePath = .init(root: nil)
                // The commit is stored once the access to the directory context through `dirContext` has ended. The
                // copy of the tree is complete unless the root has named streams left to copy.
                dirContext.pendingDirCommit = try dirContext.dirStack.removeTopAndPerform(commitDirCopy)
                assert(dirContext.dirStack.isEmpty, "Internal error: Unexpected non-empty dirAttrsStack after dir traversal")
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
                dirContext.pendingDirCommit = try dirContext.dirStack.removeTopAndPerform(commitDirCopy)
                return .paused
            case .success(.entry(let e)):
                errorCollector.currentItemRelativePath = e.path
                entry = e
        }

        // technically not necessary since the enumerator will skip '.' and '..' by default, just be defensive
        guard entry.path.lastComponent?.kind == .regular else { return .paused }

        // the enumerator's element paths are already relative to the source root, which is the copy root here
        let itemRelativePath = entry.path

        switch entry.type {
            case .regular:
                try startCopyFile(itemRelativePath: itemRelativePath, context: &context)
            case .symlink:
                try copySymlink(itemRelativePath: itemRelativePath, context: &context)
            case .directory:
                switch try copyDir(itemRelativePath: itemRelativePath, context: context) {
                    case .success(let state):
                        dirContext.dirStack.push(name: entry.name, state: state)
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
