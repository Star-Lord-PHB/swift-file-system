import FileSystemCore
import BasicContainers
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    struct RecursiveCopyDirStack: ~Copyable {

        enum DirCachedAttrs: ~Copyable {

            // NOTE: The 2 storage types here are used to bypass a compiler bug stopping us to do borrowing
            //       pattern matching on enum with multiple non-copyable associated values.
            struct FullStorage: ~Copyable {
                var srcAttrs: CachedCopySrcItemAttrs
                var finalPermissions: ItemFinalPermissions
            }
            struct SkippedStorage: ~Copyable {
                var srcAccessTime: FileTimeSpec
                var finalPermissions: ItemFinalPermissions
            }

            case full(FullStorage)
            case skipped(SkippedStorage)

            static func full(_ srcAttrs: consuming CachedCopySrcItemAttrs, finalPermissions: consuming ItemFinalPermissions) -> Self {
                .full(.init(srcAttrs: srcAttrs, finalPermissions: finalPermissions))
            }
            static func skipped(srcAccessTime: consuming FileTimeSpec, finalPermissions: consuming ItemFinalPermissions) -> Self {
                .skipped(.init(srcAccessTime: srcAccessTime, finalPermissions: finalPermissions))
            }
        }

        fileprivate private(set) var dirAttrsStack: UniqueArray<DirCachedAttrs> = .init()
        fileprivate private(set) var currDirRelativePath: FilePath = .init(root: nil)

        var isEmpty: Bool { dirAttrsStack.isEmpty }
        var isNotEmpty: Bool { !isEmpty }

        fileprivate mutating func push(name: FilePath.Component?, attrs: consuming DirCachedAttrs) {
            if self.isEmpty {
                assert(name == nil, "Internal error: Unexpected non-empty name when pushing to an empty dirAttrsStack")
            } else {
                assert(name != nil, "Internal error: Unexpected empty name when pushing to a non-empty dirAttrsStack")
            }
            dirAttrsStack.append(attrs)
            if let name {
                currDirRelativePath.append(name)
            }
        }

        private mutating func popAndPerform<R: ~Copyable, E: Error>(
            _ action: (_ relativePath: FilePath, _ attrs: consuming DirCachedAttrs?
        ) throws(E) -> R) throws(E) -> R {
            let attrs = dirAttrsStack.popLast()
            defer { currDirRelativePath.removeLastComponent() }
            return try action(currDirRelativePath, attrs)
        }

        fileprivate mutating func removeTopAndPerform<R: ~Copyable, E: Error>(
            _ action: (_ relativePath: FilePath, _ attrs: consuming DirCachedAttrs?) throws(E) -> R
        ) throws(E) -> R {
            assert(isNotEmpty, "Internal error: Unexpected empty dirAttrsStack when removing top")
            return try popAndPerform { (relativePath, attrs) throws(E) in
                return try action(relativePath, attrs)
            }
        }

    }

    struct CopyDirContext: ~Copyable {

        /// The commit of a directory whose entries are all copied, while its named streams are copied one block per
        /// step before its metadata is written. Only made on Windows.
        struct PendingDirCommit: ~Copyable {
            let relativePath: FilePath
            let srcAttrs: CachedCopySrcItemAttrs
            let finalPermissions: ItemFinalPermissions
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

        var stackTopHasPermissionsInheritanceFinalized: Bool {
            guard dirStack.isNotEmpty else { return true }
            switch dirStack.dirAttrsStack[dirStack.dirAttrsStack.count - 1] {
                case .full(let storage): return storage.finalPermissions.isInheritanceFinalized
                case .skipped(let storage): return storage.finalPermissions.isInheritanceFinalized
            }
        }

        #if canImport(WinSDK)
        var stackTopFinalPermissions: WindowsSecurityDescriptorView? {
            @_lifetime(borrow self) get {
                guard dirStack.isNotEmpty else { return nil }
                switch dirStack.dirAttrsStack[dirStack.dirAttrsStack.count - 1] {
                    case .full(let storage): 
                        return _overrideLifetime(storage.finalPermissions.finalPermissions, borrowing: self)
                    case .skipped(let storage):
                        return _overrideLifetime(storage.finalPermissions.finalPermissions, borrowing: self)
                }
            }
        }
        #endif

    }

}



extension CopyItemHandler {

    fileprivate enum DirCopyResult: ~Copyable {
        case copied(CachedCopySrcItemAttrs, finalPermissions: ItemFinalPermissions)
        case skipped(srcAccessTime: FileTimeSpec, finalPermissions: ItemFinalPermissions)
        case skippedNonDir
        case error
    }

    fileprivate enum DirSkipResult: ~Copyable {
        case skipped(recoveryPermissions: ItemFinalPermissions)
        case skippedNonDir
        case error
    }


    #if canImport(WinSDK)

    private mutating func makeCurrentUserExtendedPermissionsForDirCopy(
        _ sd: consuming WindowsAbsoluteSecurityDescriptor
    ) throws(LowLevelError) -> WindowsAbsoluteSecurityDescriptor {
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
    ) throws(RecursiveCopyAbortError) -> Result<ItemFinalPermissions, LowLevelError> {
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
                let creationSD = try? InternalFS.getFileSecurity(forItemAt: path, members: .dacl, followSymlink: false)
                return .success(.finalized(creationSD?.makeAbsolute()))
            case .success(_, let finalPermissions, let permissionCopyError):
                if let permissionCopyError {
                    try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                }
                return .success(finalPermissions)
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
    ) throws(RecursiveCopyAbortError) -> Result<ItemFinalPermissions, LowLevelError> {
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
        guard let existingSD = try? InternalFS.getFileSecurity(forItemAt: path, members: [.dacl, .owner, .group], followSymlink: false) else {
            return .success(.finalized(nil))
        }
        var requiredAccessForDir = [.addFile, .addSubdirectory, .deleteChild, .readAttributes, .synchronize] as WindowsAccessMask
        if !options.metadataCopyOptions.isDisjoint(with: [.attributes, .timestamps]) { requiredAccessForDir.insert(.writeAttributes) }
        if srcAttrs.extendedAttributes != nil { requiredAccessForDir.insert(.writeExtendedAttrs) }
        if let effectiveAccessMask = try? effectiveAccessMaskForCurrentProcess(whenAccessing: existingSD),
           effectiveAccessMask.contains(requiredAccessForDir)
        {
            return .success(.finalized(existingSD.makeAbsolute()))
        } else {
            do {
                let extendedSD = try makeCurrentUserExtendedPermissionsForDirCopy(existingSD.makeAbsolute())
                try setSecurityDescriptor(forItemAt: path, with: extendedSD.view)
                return options.metadataCopyOptions.contains(.permissions)
                    ? .success(.inheritanceFinalized(existingSD.makeAbsolute()))
                    : .success(.recoveryWithInheritanceFinalized(existingSD.makeAbsolute()))
            } catch {
                return .success(.finalized(existingSD.makeAbsolute()))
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
        guard let existingSD = try? InternalFS.getFileSecurity(forItemAt: path, members: [.dacl, .owner, .group], followSymlink: false) else {
            return .skipped(recoveryPermissions: .finalized(nil))
        }
        let requiredAccessForDir = [.addFile, .addSubdirectory, .deleteChild, .readAttributes, .synchronize] as WindowsAccessMask
        if let effectiveAccessMask = try? effectiveAccessMaskForCurrentProcess(whenAccessing: existingSD),
           effectiveAccessMask.contains(requiredAccessForDir)
        {
            return .skipped(recoveryPermissions: .finalized(existingSD.makeAbsolute()))
        } else {
            do {
                let extendedSD = try makeCurrentUserExtendedPermissionsForDirCopy(existingSD.makeAbsolute())
                try setSecurityDescriptor(forItemAt: path, with: extendedSD.view)        
                return .skipped(recoveryPermissions: .recoveryWithInheritanceFinalized(existingSD.makeAbsolute()))
            } catch {
                return .skipped(recoveryPermissions: .finalized(existingSD.makeAbsolute()))
            }
        }
    }

    #else

    private func makeExtendedPermissionsForDirCopy(_ permissions: FilePermissions) -> FilePermissions {
        [permissions, .ownerReadWriteExecute]
    }

    @discardableResult
    private func extendPermissionsForDirCopy(at path: FilePath, stat: PlatformInteropTypes.Stat) -> Bool {
        let originalPermissions = FilePermissions(rawValue: stat.st_mode & 0o7777)
        guard 
            !originalPermissions.contains(.ownerReadWriteExecute), 
            geteuid() == stat.st_uid,
            !(originalPermissions.contains(.setGroupID) && geteuid() != 0 && getegid() != stat.st_gid && (try? getGroups().contains(stat.st_gid)) != true)
        else { return false }
        do {
            try InternalFS.setPosixPermissions(
                forItemAt: path, 
                permissions: makeExtendedPermissionsForDirCopy(originalPermissions),
                followSymlink: false
            )
            return true
        } catch {
            return false
        }
    }

    private mutating func createDirectory(
        at path: FilePath, 
        srcAttrs: borrowing CachedCopySrcItemAttrs, 
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) -> Result<ItemFinalPermissions, LowLevelError> {
        let srcPermissions = srcAttrs.permission
        do {
            try InternalFS.mkdir(at: path, permissions: srcPermissions.map { makeExtendedPermissionsForDirCopy($0) })
        } catch where error.kind == .alreadyExists {
            return .failure(error)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return .failure(error)
        }
        guard let stat = try? InternalFS.ulstat(path) else { 
            return .success(.init(srcPermissions))
        }
        if let srcPermissions {
            extendPermissionsForDirCopy(at: path, stat: stat)
            return .success(.some(srcPermissions))
        } else {
            let creationPermissions = FilePermissions(rawValue: stat.st_mode & 0o7777)
            if extendPermissionsForDirCopy(at: path, stat: stat) {
                return .success(.recovery(creationPermissions))
            } else {
                return .success(.finalized(creationPermissions))
            }
        }
    }

    private mutating func overwriteDirectoryForCopy(at path: FilePath, srcAttrs: borrowing CachedCopySrcItemAttrs) throws(RecursiveCopyAbortError) -> Result<ItemFinalPermissions, LowLevelError> {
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
        let existingPermissions = FilePermissions(rawValue: stat.st_mode & 0o7777)
        if var srcPermissions = srcAttrs.permission {
            lazy var currentGidBelongsToGroups = getegid() == stat.st_gid || (try? getGroups().contains(stat.st_gid)) == true
            lazy var isRoot = geteuid() == 0
            if srcPermissions.contains(.setGroupID) && !isRoot && !currentGidBelongsToGroups {
                srcPermissions.remove(.setGroupID)
            }
            if existingPermissions.contains(.setGroupID) && !isRoot && !currentGidBelongsToGroups {
                // Linux will remove the set-gid bit if the group of the the current user does not belong to the group of the file.
                return .success(.some(srcPermissions))
            }
            var permission = stat.st_uid == geteuid() ? makeExtendedPermissionsForDirCopy(srcPermissions) : srcPermissions
            permission.formUnion(existingPermissions.intersection(.setGroupID))
            if permission == existingPermissions {
                return .success(.init(srcPermissions, isFinalized: srcPermissions == existingPermissions))
            }
            do {
                try InternalFS.setPosixPermissions(forItemAt: path, permissions: permission, followSymlink: false)
                return .success(.init(srcPermissions, isFinalized: srcPermissions == permission))
            } catch {
                return .success(.init(srcPermissions, isFinalized: srcPermissions == existingPermissions))
            }
        } else {
            if extendPermissionsForDirCopy(at: path, stat: stat) {
                return .success(.recovery(existingPermissions))
            } else {
                return .success(.finalized(existingPermissions))
            }
        }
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
        let existingPermissions = FilePermissions(rawValue: stat.st_mode & 0o7777)
        if extendPermissionsForDirCopy(at: path, stat: stat) {
            return .skipped(recoveryPermissions: .recovery(existingPermissions))
        } else {
            return .skipped(recoveryPermissions: .finalized(existingPermissions))
        }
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
            case .success(let finalPermissions):
                return .copied(srcAttrsInternal, finalPermissions: finalPermissions)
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
                            case .skipped(let recoveryPermissions): 
                                return .skipped(
                                    srcAccessTime: srcAttrsInternal.basicInfo.times.lastAccess, 
                                    finalPermissions: recoveryPermissions
                                )
                        }
                    case .overwrite:
                        switch try overwriteDirectoryForCopy(at: dstPath, srcAttrs: srcAttrsInternal) {
                            case .success(let finalPermissions):
                                return .copied(srcAttrsInternal, finalPermissions: finalPermissions)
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
            case .copied(let srcAttrs, let finalPermissions):             // dst not exist or dst is sucessfully overwritten
                context.dirContext?.dirStack.push(name: nil, attrs: .full(srcAttrs, finalPermissions: finalPermissions))
            case .skipped(let srcAccessTime, let finalPermissions):       // dst is an existing directory and overwrite is .skip
                context.dirContext?.dirStack.push(name: nil, attrs: .skipped(srcAccessTime: srcAccessTime, finalPermissions: finalPermissions))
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
            context.dirStack.removeTopAndPerform { dirRelativePath, attrs in
                let finalPermissions: ItemFinalPermissions
                let srcAccessTime: FileTimeSpec
                switch consume attrs {
                    case .full(let storage):
                        srcAccessTime = storage.srcAttrs.basicInfo.times.lastAccess
                        finalPermissions = storage.finalPermissions
                    case .skipped(let storage):
                        srcAccessTime = storage.srcAccessTime
                        finalPermissions = storage.finalPermissions
                    case .none:
                        return
                }
                if options.preserveSrcAccessTime {
                    try? InternalFS.setTimes(
                        forItemAt: srcAbsolutePath(of: dirRelativePath),
                        access: srcAccessTime,
                        modification: nil,
                        followSymlink: false
                    )
                }
                writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsolutePath(of: dirRelativePath), finalPermissions)
            }
        }
    }


    /// Writes back by path, ignoring errors, the permissions of a copied directory that are not in place yet: those
    /// still to write, or those an existing directory had before they were extended for the copy.
    fileprivate func writeNonFinalizedPermissionsBestEffort(forItemAt path: FilePath, _ permissions: borrowing ItemFinalPermissions) {
        func write(_ permissions: borrowing PlatformPermissions) {
            #if canImport(WinSDK)
            try? setSecurityDescriptor(forItemAt: path, with: permissions.view)
            #else
            try? InternalFS.setPosixPermissions(forItemAt: path, permissions: permissions, followSymlink: false)
            #endif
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
            #if canImport(WinSDK)
            try setSecurityDescriptor(forHandle: handle, with: permissions.view)
            #else
            try handle.setPosixPermissions(permissions)
            #endif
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


    /// Commits the copy of a directory whose entries are all copied: writes back the access time of its source, then
    /// its metadata. On Windows, while one of its named streams is being copied, the directory returns its pending
    /// commit instead, the first of its streams already opened: `copyDirectoryRecursiveStep` copies the rest of its
    /// streams and then its metadata in the following steps. Always `nil` on other platforms.
    fileprivate mutating func _commitDirCopy(
        dirRelativePath: FilePath,
        attrs: consuming RecursiveCopyDirStack.DirCachedAttrs?
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        guard let attrs else { return nil }

        let srcAccessTime: FileTimeSpec
        let srcAttrs: CachedCopySrcItemAttrs?
        let finalPermissions: ItemFinalPermissions
        switch consume attrs {
            case .full(let storage):
                srcAccessTime = storage.srcAttrs.basicInfo.times.lastAccess
                srcAttrs = .some(storage.srcAttrs)
                finalPermissions = storage.finalPermissions
            case .skipped(let storage):
                srcAccessTime = storage.srcAccessTime
                srcAttrs = nil
                finalPermissions = storage.finalPermissions
        }

        if options.preserveSrcAccessTime {
            try? InternalFS.setTimes(
                forItemAt: srcAbsolutePath(of: dirRelativePath),
                access: srcAccessTime,
                modification: nil,
                followSymlink: false
            )
        }

        #if canImport(WinSDK)
        return try commitDirCopyWindows(dirRelativePath: dirRelativePath, srcAttrs: srcAttrs, finalPermissions: finalPermissions)
        #else
        try commitDirCopyPosix(dirRelativePath: dirRelativePath, srcAttrs: srcAttrs, finalPermissions: finalPermissions)
        return nil
        #endif

    }


    #if !canImport(WinSDK)

    fileprivate mutating func commitDirCopyPosix(
        dirRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs?,
        finalPermissions: consuming ItemFinalPermissions
    ) throws(RecursiveCopyAbortError) {

        var permissionsRecovered = false
        defer {
            // Always try to recover the permissions
            if !permissionsRecovered {
                writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsolutePath(of: dirRelativePath), finalPermissions)
            }
        }

        var dstHandle: UnsafeSystemHandle?

        if finalPermissions.hasPermissionsToWrite || (srcAttrs != nil && options.hasMetadataToCopy) {
            do {
                dstHandle = try UnsafeSystemHandle.open(
                    at: dstAbsolutePath(of: dirRelativePath), 
                    openOptions: .init(access: .readOnly, platformOpenFlagsDiff: .inserted([.posix.directory, .posix.noFollow]))
                )
            } catch {
                if (srcAttrs != nil && options.hasMetadataToCopy) {
                    try errorCollector.handleError(error, operation: .copyMetadata)
                }
            }
        }

        #if canImport(Darwin)
        var srcHandle: UnsafeSystemHandle?
        do {
            let copyEAOrAclRequired = options.metadataCopyOptions.contains(.extendedAttributes) 
                || options.metadataCopyOptions.contains([.darwinACL, .permissions])
            if dstHandle != nil, srcAttrs != nil, copyEAOrAclRequired {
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
        #endif

        if let dstHandle {

            #if canImport(Darwin)
            if srcHandle != nil {
                try copyDarwinExtendedAttrs(fromHandle: srcHandle!, toHandle: dstHandle)
            }
            #endif

            if srcAttrs != nil {
                try writeCachedFileTimes(forHandle: dstHandle, cachedAttrs: srcAttrs!)
            }

            permissionsRecovered = try writeNonFinalizedPermissions(forHandle: dstHandle, finalPermissions)

            #if canImport(Darwin)
            if srcHandle != nil {
                try copyDarwinACL(fromHandle: srcHandle!, toHandle: dstHandle)
            }
            #endif

            if srcAttrs != nil {
                try writeCachedItemFlags(forHandle: dstHandle, cachedAttrs: srcAttrs!)
            }

            do {
                try dstHandle.close()
            } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        }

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
        srcAttrs: consuming CachedCopySrcItemAttrs?,
        finalPermissions: consuming ItemFinalPermissions
    ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {

        let dstAbsPath = dstAbsolutePath(of: dirRelativePath)

        // An existing directory the copy skips only gets back the permissions it had before the copy.
        guard let srcAttrs else {
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, finalPermissions)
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

            if finalPermissions.hasPermissionsToWrite || options.hasMetadataToCopy || !alternateStreams.isEmpty {
                var requiredAccess = [.readAttributes] as WindowsAccessMask
                if !options.metadataCopyOptions.isDisjoint(with: [.attributes, .timestamps]) { requiredAccess.insert(.writeAttributes) }
                var bestEffortAccess = [WindowsAccessMask]()
                if srcAttrs.extendedAttributes != nil { bestEffortAccess.append(.writeExtendedAttrs) }
                if finalPermissions.hasPermissionsToWrite { bestEffortAccess.append(.writeDAC) }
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
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, finalPermissions)
            throw error
        }

        if !alternateStreams.isEmpty, let dstHandle = dstHandle.take(), let srcHandle = srcHandle.take() {
            return try commitDirStepWindows(.init(
                relativePath: dirRelativePath,
                srcAttrs: srcAttrs,
                finalPermissions: finalPermissions,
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
                srcAttrs: srcAttrs,
                finalPermissions: finalPermissions
            )
            do {
                try dstHandle.close()
            } catch { try errorCollector.handleError(error, operation: .releaseResources) }
        } else {
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, finalPermissions)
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
            writeNonFinalizedPermissionsBestEffort(forItemAt: dstAbsPath, pendingDirCommit.finalPermissions)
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
            finalPermissions: pendingDirCommit.finalPermissions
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
            attrs: consuming RecursiveCopyDirStack.DirCachedAttrs?
        ) throws(RecursiveCopyAbortError) -> CopyDirContext.PendingDirCommit? {
            try _commitDirCopy(dirRelativePath: dirRelativePath, attrs: attrs)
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
                    case .copied(let srcAttrs, let finalPermissions):
                        dirContext.dirStack.push(name: entry.name, attrs: .full(srcAttrs, finalPermissions: finalPermissions))
                    case .skipped(let srcAccessTime, let finalPermissions):
                        dirContext.dirStack.push(name: entry.name, attrs: .skipped(srcAccessTime: srcAccessTime, finalPermissions: finalPermissions))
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
