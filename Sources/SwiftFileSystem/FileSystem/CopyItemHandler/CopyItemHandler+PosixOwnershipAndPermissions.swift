import FileSystemCore
import SystemPackage
import PlatformCLib



#if !canImport(WinSDK)

// The owner, group and mode the copy gives its items on POSIX.
//
// They are written together, the owner and group first: a successful chown clears the set-user-ID and set-group-ID
// bits, and whether the copy may keep those of its source depends on the identity it ends up with. They stand for the
// owner and group of the source, so the copy only gets them when both `.permissions` and `.ownership` are selected
// and the owner and group read back are those of the source. With another identity they would run code as someone
// else, or as the copier on behalf of whoever can run the copy. The sticky bit has nothing to do with the identity
// and goes with the permissions.

extension CopyItemHandler {

    /// The owner and group of an item.
    struct PosixOwnership: Equatable {
        let owner: UInt32
        let group: UInt32
        init(stat: PlatformInteropTypes.Stat) {
            self.owner = stat.st_uid
            self.group = stat.st_gid
        }
    }


    /// How ``writeModeRetryingSpecialBits(_:currentMode:writeModeOperation:)`` ended.
    enum PosixModeWriteResult {
        /// The item already had the mode to write: nothing was called.
        case unchanged
        /// A mode was written: the mode to write, or one with fewer special bits once the calls before it were
        /// refused. The chain also ends here at a mode equal to the current one, which is not written. `firstRefusal`
        /// is the error of the first refused call, `nil` when the mode to write went through at once.
        case written(firstRefusal: LowLevelError?)
        /// The mode was left as it was: every mode of the chain was refused, or a call failed with an error that is
        /// not a refusal. The error is that of the last call.
        case gaveUp(LowLevelError)
    }


    /// Writes `mode` through `writeModeOperation`, dropping the special bits the system refuses.
    ///
    /// A refusal (`EPERM`, `EACCES`, and on Darwin and the BSDs `EFTYPE`) does not tell which bits are refused, and
    /// environments refuse different ones: a sandbox refuses set-user-ID and set-group-ID, a BSD refuses the sticky bit
    /// of a file, a remote file system only one of them. So the subsets of the special bits of `mode` are tried in
    /// turn, always with the permission bits of `mode`: those keeping more bits first, and among those keeping as many,
    /// those keeping set-user-ID, then set-group-ID, then sticky (`07755` tries `07755`, `06755`, `05755`, `03755`,
    /// `04755`, `02755`, `01755`, then `0755`). The chain ends with the first mode written, and gives up at an error
    /// that is not a refusal: no other mode would do better.
    ///
    /// A mode equal to `currentMode` is not written. At the start of the chain, the item already has the mode to
    /// write; further on, the chain ends there as if the mode were written. A chmod to the same mode is not free: it
    /// pushes the change time, fails on the directory of another user, and on Linux drops the set-group-ID of a
    /// directory whose group the process is not in. A refused call writes nothing, so `currentMode` stays the mode of
    /// the item all along the chain. When it is `nil` (the mode could not be read), every mode is written.
    ///
    /// Linux, and the C library of Darwin, drop a set-group-ID the process may not set and still succeed: only a read
    /// of the mode tells.
    fileprivate static func writeModeRetryingSpecialBits(
        _ mode: FilePermissions,
        currentMode: FilePermissions?,
        writeModeOperation: (FilePermissions) throws(LowLevelError) -> Void
    ) -> PosixModeWriteResult {
        let specialBits = mode.rawValue & 0o7000
        // Keeping more bits comes first, and with as many bits setuid goes before setgid and setgid before sticky
        let specialBitSubsets = [0o7000, 0o6000, 0o5000, 0o3000, 0o4000, 0o2000, 0o1000, 0o0000]
            as [FilePermissions.RawValue]
        var firstRefusal: LowLevelError? = nil
        // Only the subsets of the special bits the mode really has
        for bits in specialBitSubsets where bits & ~specialBits == 0 {
            let candidate = FilePermissions(rawValue: mode.rawValue & 0o777 | bits)
            // Already the current mode, so no chmod. On the first round there is nothing to write at all, and later on
            // the chain stops here as if this mode had been written
            if candidate == currentMode {
                return firstRefusal == nil ? .unchanged : .written(firstRefusal: firstRefusal)
            }
            do {
                try writeModeOperation(candidate)
                return .written(firstRefusal: firstRefusal)
            } catch {
                // The mode without special bits is the last one, nothing left to try
                guard bits != 0 else { return .gaveUp(error) }
                var isRefusal = error.systemCode == .operationNotPermitted || error.systemCode == .permissionDenied
                #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
                isRefusal = isRefusal || error.systemCode == .fileTypeNotSupported
                #endif
                // Any other error won't go away with fewer bits, so give up right here
                guard isRefusal else { return .gaveUp(error) }
                // Keep the first refusal, its errno goes into the report if bits end up missing
                firstRefusal = firstRefusal ?? error
            }
        }
        preconditionFailure("The chain ends with the mode without special bits")
    }


    /// Gives an item `owner` and `group` through `writeOwnershipOperation`, leaving a `nil` one as it is.
    ///
    /// When both are given and the call fails with `EPERM` or `EINVAL` (a process that may set the group but not the
    /// owner, an id unmapped in a user namespace), the group alone is written, best effort: the call with both writes
    /// neither. Returns the error of the first call, the one to report.
    fileprivate static func writeOwnershipFallingBackToGroup(
        owner: UInt32?,
        group: UInt32?,
        writeOwnershipOperation: (PlatformIdentity?, PlatformIdentity?) throws(LowLevelError) -> Void
    ) -> LowLevelError? {
        let ownerIdentity = owner.map { PlatformIdentity(rawId: $0, platformKind: .user) }
        let groupIdentity = group.map { PlatformIdentity(rawId: $0, platformKind: .group) }
        do {
            try writeOwnershipOperation(ownerIdentity, groupIdentity)
            return nil
        } catch {
            // A call with both fields writes neither, so try the group alone. The first error is still the one reported
            if ownerIdentity != nil, groupIdentity != nil,
               error.systemCode == .operationNotPermitted || error.systemCode == .invalidArgument
            {
                try? writeOwnershipOperation(nil, groupIdentity)
            }
            return error
        }
    }

}



// MARK: - Regular files and symbolic links

extension CopyItemHandler {

    /// Writes the owner, group and mode of the source to a regular file or a symbolic link of the copy, through
    /// `readStatOperation`, `writeOwnershipOperation` and `writeModeOperation`, and reports what is not copied.
    ///
    /// - The owner and group, with ``FileOperationOptions/MetadataCopyOptions/ownership``: only the fields that differ
    ///   are written, a chown clearing set-ID bits and pushing the change time even when nothing changes, and they
    ///   are read back. A failed call or read, or an identity read back that is not the source's (a volume ignoring
    ///   owners returns success), is reported once with ``RecursiveCopyResult/ItemOperation/copyOwnership``.
    /// - The mode, with ``FileOperationOptions/MetadataCopyOptions/permissions``: the mode of the source, without its
    ///   set-user-ID and set-group-ID unless the owner and group read back are those of the source. It is written
    ///   through ``writeModeRetryingSpecialBits(_:currentMode:writeModeOperation:)``, and not at all when the item
    ///   already has it. When it has special bits and is written, it is read back, since special bits may be dropped
    ///   silently. A mode given up on, or read back missing bits, is reported once with
    ///   ``RecursiveCopyResult/ItemOperation/copyPermissions``.
    ///
    /// A symbolic link on Linux has no mode to write (`EOPNOTSUPP`), which is not reported.
    fileprivate mutating func writeCachedOwnershipAndPermissions(
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        readStatOperation: () throws(LowLevelError) -> PlatformInteropTypes.Stat,
        writeOwnershipOperation: (PlatformIdentity?, PlatformIdentity?) throws(LowLevelError) -> Void,
        writeModeOperation: (FilePermissions) throws(LowLevelError) -> Void
    ) throws(RecursiveCopyAbortError) {

        var ownershipFailure: LowLevelError? = nil
        // Only true when the owner and group read back match the source, and only then do its set-ID bits come along
        var hasSrcOwnershipWritten = false
        var currentMode: FilePermissions? = nil

        // Owner and group first, since a successful chown clears the set-ID bits
        if let ownership = cachedAttrs.ownership {
            do throws(LowLevelError) {
                var stat = try readStatOperation()
                // Only write the fields that differ, a chown to the same value still clears set-ID bits and bumps ctime
                let owner = stat.st_uid != ownership.owner ? ownership.owner : nil
                let group = stat.st_gid != ownership.group ? ownership.group : nil
                if owner != nil || group != nil {
                    ownershipFailure = Self.writeOwnershipFallingBackToGroup(
                        owner: owner, group: group, writeOwnershipOperation: writeOwnershipOperation
                    )
                    // Read back, a volume that ignores owners returns success without changing anything
                    stat = try readStatOperation()
                }
                // This read also gives the current mode for the chmod below
                currentMode = .init(rawValue: stat.st_mode & 0o7777)
                if ownershipFailure == nil, PosixOwnership(stat: stat) != ownership {
                    ownershipFailure = .init(kind: .permissionDenied)
                }
                hasSrcOwnershipWritten = ownershipFailure == nil
            } catch {
                ownershipFailure = ownershipFailure ?? error
            }
        }

        var permissionsFailure: LowLevelError? = nil

        // Then the mode
        if let srcPermissions = cachedAttrs.permission {
            // Without the identity of the source, setuid and setgid stay out and sticky still goes along
            let modeToWrite = hasSrcOwnershipWritten ? srcPermissions : srcPermissions.subtracting([.setUserID, .setGroupID])
            // Nothing read yet, or the read back failed. If this read fails too it is not reported, every mode of the
            // chain just gets written
            if currentMode == nil {
                currentMode = try? FilePermissions(rawValue: readStatOperation().st_mode & 0o7777)
            }
            switch Self.writeModeRetryingSpecialBits(modeToWrite, currentMode: currentMode, writeModeOperation: writeModeOperation) {
                case .unchanged:
                    break
                #if os(Linux) || os(Android)
                // Links on Linux have no mode at all, so this is no failure
                case .gaveUp(let error) where cachedAttrs.type == .symlink && error.kind == .unsupported:
                    break
                #endif
                case .gaveUp(let error):
                    permissionsFailure = error
                case .written(let firstRefusal):
                    // Only special bits get dropped without an error, so without them there is nothing to check
                    guard !modeToWrite.isDisjoint(with: [.setUserID, .setGroupID, .saveText]) else { break }
                    do throws(LowLevelError) {
                        let modeReadBack = FilePermissions(rawValue: try readStatOperation().st_mode & 0o7777)
                        // Missing bits go with the first refusal, or with no errno when they were dropped silently
                        if !modeToWrite.isSubset(of: modeReadBack) {
                            permissionsFailure = firstRefusal ?? .init(kind: .permissionDenied)
                        }
                    } catch {
                        permissionsFailure = firstRefusal ?? error
                    }
            }
        }

        // Report last, at most one failure each
        if let ownershipFailure {
            try errorCollector.handleError(ownershipFailure, operation: .copyOwnership)
        }
        if let permissionsFailure {
            try errorCollector.handleError(permissionsFailure, operation: .copyPermissions)
        }

    }


    /// Writes the owner, group and mode of the source to a regular file or a symbolic link of the copy through
    /// `handle`, as
    /// ``writeCachedOwnershipAndPermissions(cachedAttrs:readStatOperation:writeOwnershipOperation:writeModeOperation:)``
    /// describes.
    mutating func writeCachedOwnershipAndPermissions(
        forHandle handle: borrowing UnsafeSystemHandle,
        cachedAttrs: borrowing CachedCopySrcItemAttrs
    ) throws(RecursiveCopyAbortError) {
        try writeCachedOwnershipAndPermissions(
            cachedAttrs: cachedAttrs,
            readStatOperation: { () throws(LowLevelError) in try handle.fstat() },
            writeOwnershipOperation: { (owner, group) throws(LowLevelError) in try handle.fchown(owner: owner, group: group) },
            writeModeOperation: { (mode) throws(LowLevelError) in try handle.setPosixPermissions(mode) }
        )
    }


    #if !canImport(Darwin)
    /// Writes the owner, group and mode of the source to the symbolic link at `path`, which cannot be opened outside
    /// Darwin, as
    /// ``writeCachedOwnershipAndPermissions(cachedAttrs:readStatOperation:writeOwnershipOperation:writeModeOperation:)``
    /// describes.
    mutating func writeCachedOwnershipAndPermissions(
        forItemAt resolvedItemName: ResolvedItemName,
        cachedAttrs: borrowing CachedCopySrcItemAttrs
    ) throws(RecursiveCopyAbortError) {
        try writeCachedOwnershipAndPermissions(
            cachedAttrs: cachedAttrs,
            readStatOperation: { () throws(LowLevelError) in 
                try Self.posixStat(forItemAt: resolvedItemName)
            },
            writeOwnershipOperation: { (owner, group) throws(LowLevelError) in
                try Self.chown(forItemAt: resolvedItemName, owner: owner, group: group)
            },
            writeModeOperation: { (mode) throws(LowLevelError) in
                try Self.chmod(forItemAt: resolvedItemName, with: mode)
            }
        )
    }
    #endif

}



// MARK: - Directories

extension CopyItemHandler {

    /// Writes the owner, group and mode of a directory of the copy once its entries are copied, through
    /// `readStatOperation`, `writeOwnershipOperation` and `writeModeOperation`, and returns the failures to report:
    /// with ``RecursiveCopyResult/ItemOperation/copyOwnership`` and with
    /// ``RecursiveCopyResult/ItemOperation/copyPermissions``.
    ///
    /// `srcPermissions` is the mode of the source when ``FileOperationOptions/MetadataCopyOptions/permissions`` is
    /// selected and the directory is not skipped, and `ownership` the owner and group to give the directory, `nil` to
    /// leave them. `dirPermissionsState` is what entering the directory did to its mode, and `isExistingDir` whether
    /// the directory was there before the copy.
    ///
    /// The directory may have set-ID bits of its own, which do not come from the source: the set-group-ID a new
    /// directory inherits, those an existing directory has. They are no identity grant, only where the group of new
    /// entries comes from, so they stay unless the set-ID bits of the source replace them.
    ///
    /// 1. The current mode is read (`C0`). Its set-ID bits are written back from it, as a chown may clear those of a
    ///    directory (always on Darwin).
    /// 2. Without `srcPermissions`, the owner bits added on entry are removed before the owner and group are written:
    ///    once the directory is another user's, they may no longer be.
    /// 3. The owner and group are written and read back as for a regular file, and the current mode is read again
    ///    (`C1`) when anything was written.
    /// 4. With `srcPermissions`, the mode written is that of the source with its set-ID bits replaced by those of the
    ///    directory, unless the owner and group read back are those of the source. Bits read back missing are reported,
    ///    except the inherited ones of a new directory: the kernel adds those, and a copy that wrote everything the
    ///    source has is no failure. Unless the set-ID bits of the source replace them, an existing directory also
    ///    reports the set-ID bits it lost when the owner bits were added. Without `srcPermissions`, the mode written is
    ///    `C1` without the added owner bits, with the set-ID bits of `C0`, and nothing is reported.
    ///
    /// Every mode is written through ``writeModeRetryingSpecialBits(_:currentMode:writeModeOperation:)``, and only
    /// when the directory does not have it yet. When `C0` cannot be read, nothing is written, and the error is the
    /// failure of what was to be written.
    fileprivate static func writeDirOwnershipAndPermissions(
        srcPermissions: FilePermissions?,
        ownership: PosixOwnership?,
        dirPermissionsState: CopyDirContext.DirPermissionsState,
        isExistingDir: Bool,
        readStatOperation: () throws(LowLevelError) -> PlatformInteropTypes.Stat,
        writeOwnershipOperation: (PlatformIdentity?, PlatformIdentity?) throws(LowLevelError) -> Void,
        writeModeOperation: (FilePermissions) throws(LowLevelError) -> Void
    ) -> (ownershipFailure: LowLevelError?, permissionsFailure: LowLevelError?) {

        let setIDBits = [.setUserID, .setGroupID] as FilePermissions
        let specialBits = [.setUserID, .setGroupID, .saveText] as FilePermissions
        let addedOwnerBits = dirPermissionsState.addedOwnerPermissionBits

        // No identity, no mode and no owner bits to take back, so nothing to do
        guard srcPermissions != nil || ownership != nil || !addedOwnerBits.isEmpty else { return (nil, nil) }

        // C0 is read before the chown, which may clear the set-ID bits of a directory. They get written back from here
        let statBefore: PlatformInteropTypes.Stat
        do {
            statBefore = try readStatOperation()
        } catch {
            // Without C0 nothing is safe to write, so the read failure goes to whatever was to be written
            return (ownership != nil ? error : nil, srcPermissions != nil ? error : nil)
        }
        let modeBeforeOwnershipSet = FilePermissions(rawValue: statBefore.st_mode & 0o7777)
        // The directory's own set-ID bits, inherited by a new one or already there on an existing one
        let existingSetIDBits = modeBeforeOwnershipSet.intersection(setIDBits)

        var currentMode = modeBeforeOwnershipSet as FilePermissions?

        // Without .permissions the added owner bits go before the chown, the directory may not be ours afterwards
        if srcPermissions == nil, ownership != nil {
            let result = writeModeRetryingSpecialBits(
                modeBeforeOwnershipSet.subtracting(addedOwnerBits), currentMode: modeBeforeOwnershipSet, writeModeOperation: writeModeOperation
            )
            switch result {
                case .unchanged: break
                // The mode may have changed, so read it again later
                case .gaveUp, .written: currentMode = nil
            }
        }

        var ownershipFailure: LowLevelError? = nil
        // Only true when the owner and group read back match the source, and only then do its set-ID bits come along
        var hasSrcOwnershipWritten = false

        // Same as for a file, write the fields that differ and read them back
        if let ownership {
            let owner = statBefore.st_uid != ownership.owner ? ownership.owner : nil
            let group = statBefore.st_gid != ownership.group ? ownership.group : nil
            if owner != nil || group != nil {
                ownershipFailure = writeOwnershipFallingBackToGroup(owner: owner, group: group, writeOwnershipOperation: writeOwnershipOperation)
                do throws(LowLevelError) {
                    let stat = try readStatOperation()
                    currentMode = .init(rawValue: stat.st_mode & 0o7777)
                    if ownershipFailure == nil, PosixOwnership(stat: stat) != ownership {
                        ownershipFailure = .init(kind: .permissionDenied)
                    }
                } catch {
                    ownershipFailure = ownershipFailure ?? error
                    // Counts as not read
                    currentMode = nil
                }
            }
            hasSrcOwnershipWritten = ownershipFailure == nil
        }

        // This is C1. A failed read back counts as no read, so try once more, and if that fails too every mode of the
        // chain gets written
        if currentMode == nil {
            currentMode = try? FilePermissions(rawValue: readStatOperation().st_mode & 0o7777)
        }

        // Without .permissions only take back the added owner bits and put back set-ID bits a chown cleared, and
        // report nothing
        guard let srcPermissions else {
            let modeToWrite = (currentMode ?? modeBeforeOwnershipSet).subtracting(addedOwnerBits).union(existingSetIDBits)
            _ = writeModeRetryingSpecialBits(modeToWrite, currentMode: currentMode, writeModeOperation: writeModeOperation)
            return (ownershipFailure, nil)
        }

        // Without the identity of the source, its set-ID bits are swapped for the directory's own
        let modeToWrite = hasSrcOwnershipWritten
            ? srcPermissions
            : srcPermissions.subtracting(setIDBits).union(existingSetIDBits)

        var permissionsFailure: LowLevelError? = nil

        switch writeModeRetryingSpecialBits(modeToWrite, currentMode: currentMode, writeModeOperation: writeModeOperation) {
            case .unchanged:
                break
            case .gaveUp(let error):
                permissionsFailure = error
            case .written(let firstRefusal):
                guard !modeToWrite.isDisjoint(with: specialBits) else { break }
                do throws(LowLevelError) {
                    let modeReadBack = FilePermissions(rawValue: try readStatOperation().st_mode & 0o7777)
                    var bitsLost = modeToWrite.intersection(specialBits).subtracting(modeReadBack)
                    // A new directory losing an inherited set-ID bit is no failure, the kernel put that bit there
                    // anyway. Inherited set-ID bits are used only when ownership is not fully written, so only exclude
                    // the failure in this case.
                    if !isExistingDir && !hasSrcOwnershipWritten {
                        bitsLost.subtract(existingSetIDBits)
                    }
                    if !bitsLost.isEmpty {
                        permissionsFailure = firstRefusal ?? .init(kind: .permissionDenied)
                    }
                } catch {
                    permissionsFailure = firstRefusal ?? error
                }
        }

        // Set-ID bits lost on entry have no errno of their own. When the chmod above already reports, that covers them
        if isExistingDir, !hasSrcOwnershipWritten, dirPermissionsState.existingSetIDBitsLost, permissionsFailure == nil {
            permissionsFailure = .init(kind: .permissionDenied)
        }

        return (ownershipFailure, permissionsFailure)

    }


    /// Writes the owner, group and mode of a directory of the copy through `handle` at its commit, as
    /// ``writeDirOwnershipAndPermissions(srcPermissions:ownership:dirPermissionsState:isExistingDir:readStatOperation:writeOwnershipOperation:writeModeOperation:)``
    /// describes, then reports the failures: with ``RecursiveCopyResult/ItemOperation/copyOwnership`` first, then with
    /// ``RecursiveCopyResult/ItemOperation/copyPermissions``.
    ///
    /// The handle is taken as a parameter: closures capturing the handle of the commit directly, a `let` initialized
    /// in a `do` block, crash the move-only checker of the compiler.
    mutating func writeDirOwnershipAndPermissions(
        forHandle handle: borrowing UnsafeSystemHandle,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        dirPermissionsState: CopyDirContext.DirPermissionsState,
        isExistingDir: Bool
    ) throws(RecursiveCopyAbortError) {
        // Write both before reporting either, so an abort on the owner and group still leaves the final mode in place
        let (ownershipFailure, permissionsFailure) = Self.writeDirOwnershipAndPermissions(
            srcPermissions: cachedAttrs.permission,
            ownership: cachedAttrs.ownership,
            dirPermissionsState: dirPermissionsState,
            isExistingDir: isExistingDir,
            readStatOperation: { () throws(LowLevelError) in try handle.fstat() },
            writeOwnershipOperation: { (owner, group) throws(LowLevelError) in try handle.fchown(owner: owner, group: group) },
            writeModeOperation: { (mode) throws(LowLevelError) in try handle.setPosixPermissions(mode) }
        )
        if let ownershipFailure {
            try errorCollector.handleError(ownershipFailure, operation: .copyOwnership)
        }
        if let permissionsFailure {
            try errorCollector.handleError(permissionsFailure, operation: .copyPermissions)
        }
    }


    #if os(Linux) || os(Android)
    mutating func writeDirOwnershipAndPermissions(
        forItemAt resolvedItemName: ResolvedItemName,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        dirPermissionsState: CopyDirContext.DirPermissionsState,
        isExistingDir: Bool
    ) throws(RecursiveCopyAbortError) {
        let (ownershipFailure, permissionsFailure) = Self.writeDirOwnershipAndPermissions(
            srcPermissions: cachedAttrs.permission,
            ownership: cachedAttrs.ownership,
            dirPermissionsState: dirPermissionsState,
            isExistingDir: isExistingDir,
            readStatOperation: { () throws(LowLevelError) in 
                try Self.posixStat(forItemAt: resolvedItemName)
            },
            writeOwnershipOperation: { (owner, group) throws(LowLevelError) in
                try Self.chown(forItemAt: resolvedItemName, owner: owner, group: group)
            },
            writeModeOperation: { (mode) throws(LowLevelError) in
                try Self.chmod(forItemAt: resolvedItemName, with: mode)
            }
        )
        if let ownershipFailure {
            try errorCollector.handleError(ownershipFailure, operation: .copyOwnership)
        }
        if let permissionsFailure {
            try errorCollector.handleError(permissionsFailure, operation: .copyPermissions)
        }
    }
    #endif


    /// Writes through `handle`, without reporting anything, the owner, group and mode of a directory of the copy that
    /// an abort or a cancellation leaves before its commit writes them. The `forItemAt:` variant writes them by name
    /// instead: Linux and Android use it relative to the `O_PATH` descriptor they hold (`"."`), for a directory an
    /// abort leaves on the stack and for one that cannot be reopened for reading at its commit.
    ///
    /// When ``FileOperationOptions/MetadataCopyOptions/permissions`` is selected (`cachedAttrs.permission` is set),
    /// the commit is gone through as usual, owner and group included
    /// (``writeDirOwnershipAndPermissions(srcPermissions:ownership:dirPermissionsState:isExistingDir:readStatOperation:writeOwnershipOperation:writeModeOperation:)``).
    /// Otherwise, as for a skipped directory, the owner and group are left, and only the owner bits added on entry
    /// are removed.
    static func writeDirOwnershipAndPermissionsBestEffortNoReport(
        forHandle handle: borrowing UnsafeSystemHandle,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        dirPermissionsState: CopyDirContext.DirPermissionsState,
        isExistingDir: Bool,
    ) {
        _ = Self.writeDirOwnershipAndPermissions(
            srcPermissions: cachedAttrs.permission,
            // On abort, ownership should be written together if permissions copy is required. Otherwise, we
            // are just clearing the added owner bits and ownership doesn't have to be written.
            ownership: cachedAttrs.permission != nil ? cachedAttrs.ownership : nil,
            dirPermissionsState: dirPermissionsState,
            isExistingDir: isExistingDir,
            readStatOperation: { () throws(LowLevelError) in 
                try handle.fstat()
            },
            writeOwnershipOperation: { (owner, group) throws(LowLevelError) in
                try handle.fchown(owner: owner, group: group)
            },
            writeModeOperation: { (mode) throws(LowLevelError) in
                try handle.setPosixPermissions(mode)
            }
        )
    }


    static func writeDirOwnershipAndPermissionsBestEffortNoReport(
        forItemAt resolvedItemName: ResolvedItemName,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        dirPermissionsState: CopyDirContext.DirPermissionsState,
        isExistingDir: Bool,
    ) {
        _ = Self.writeDirOwnershipAndPermissions(
            srcPermissions: cachedAttrs.permission,
            // On abort, ownership should be written together if permissions copy is required. Otherwise, we
            // are just clearing the added owner bits and ownership doesn't have to be written.
            ownership: cachedAttrs.permission != nil ? cachedAttrs.ownership : nil,
            dirPermissionsState: dirPermissionsState,
            isExistingDir: isExistingDir,
            readStatOperation: { () throws(LowLevelError) in
                try posixStat(forItemAt: resolvedItemName)
            },
            writeOwnershipOperation: { (owner, group) throws(LowLevelError) in
                try chown(forItemAt: resolvedItemName, owner: owner, group: group)
            },
            writeModeOperation: { (mode) throws(LowLevelError) in
                try chmod(forItemAt: resolvedItemName, with: mode)
            }
        )
    }

}



extension CopyItemHandler {

    fileprivate static func chown(forItemAt resolvedItemName: ResolvedItemName, owner: PlatformIdentity?, group: PlatformIdentity?) throws(LowLevelError) {
        if let dirHandle = resolvedItemName.dirHandle {
            try InternalFS.fchownat(dir: dirHandle, at: resolvedItemName.path, owner: owner, group: group, followSymlink: false)
        } else {
            try InternalFS.chown(forItemAt: resolvedItemName.path, owner: owner, group: group, followSymlink: false)
        }
    }


    static func chmod(forItemAt resolvedItemName: ResolvedItemName, with mode: FilePermissions) throws(LowLevelError) {
        if let dirHandle = resolvedItemName.dirHandle {
            try InternalFS.setPosixPermissions(forDescendantAt: resolvedItemName.path, inDir: dirHandle, permissions: mode, followSymlink: false)
        } else {
            try InternalFS.setPosixPermissions(forItemAt: resolvedItemName.path, permissions: mode, followSymlink: false)
        }
    }


    static func getGroups() throws(LowLevelError) -> [gid_t] {
        let count = getgroups(0, nil)
        guard count >= 0 else {
            try LowLevelError.assertError()
        }
        var groups = [gid_t](repeating: 0, count: Int(count))
        guard getgroups(count, &groups) >= 0 else {
            try LowLevelError.assertError()
        }
        return groups
    }

}

#endif
