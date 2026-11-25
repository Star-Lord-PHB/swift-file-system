import SystemPackage
import FileSystemCore
import PlatformCLib



#if !canImport(WinSDK)
extension CopyItemHandler {

    static func openHandle(
        for resolvedItemName: ResolvedItemName,
        access: UnsafeSystemHandle.OpenOptions.AccessMode,
        followSymlink: Bool = false,
        flags: UnsafeSystemHandle.OpenOptions.NativeOpenFlag = []
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        let openOptions = UnsafeSystemHandle.OpenOptions(
            access: access,
            creation: .never,
            followSymlink: followSymlink,
            platformOpenFlagsDiff: .inserted(flags)
        )

        switch resolvedItemName {
            case .fullPath(let path):
                return try UnsafeSystemHandle.open(at: path, openOptions: openOptions)
            case .dirRelative(let name, let parentDirHandle):
                return try parentDirHandle.openDescendant(at: .init(root: nil, components: name), options: openOptions)
        }

    }


    /// Opens a directory handle without requiring read access (if possible on the platform)
    /// 
    /// - Darwin and FreeBSD: `O_SEARCH`, requiring execute permission
    /// - Linux: `O_PATH`, requiring no permission, but does not allow writing metadata directly
    /// - OpenBSD: `O_RDONLY`, requiring read permission (does not provide O_SEARCH or O_PATH)
    static func openDirSearchHandle(for resolvedItemName: ResolvedItemName) throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(Darwin) || os(FreeBSD)
        let flags = O_SEARCH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        #elseif os(Linux) || os(Android)
        let flags = O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        #else
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        #endif

        let handle = switch resolvedItemName {
            case .fullPath(let path):
                path.withPlatformString { pathPtr in
                    open(pathPtr, flags)
                }
            case .dirRelative(let name, let parentDirHandle):
                name.withPlatformString { pathPtr in
                    openat(parentDirHandle.unsafeRawHandle, pathPtr, flags)
                }
        }

        guard handle >= 0 else { try LowLevelError.assertError() }

        return .init(owningRawHandle: handle)

    }

}
#endif



#if canImport(WinSDK)
extension CopyItemHandler {

    static func reOpenHandleBestEffort(
        _ handle: UnsafeUnownedSystemHandle,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask],
        options: WindowsNtOpenFlags = []
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try reOpenHandleBestEffort(
            at: .init(),
            handle: handle,
            requiredAccess: requiredAccess,
            bestEffortAccess: bestEffortAccess,
            options: options
        )
    }

    static func openHandleBestEffort(
        forItemAt resolvedItemName: ResolvedItemName,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask] = [],
        followSymlink: Bool = false,
        isDir: Bool = false
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        if let parentHandle = resolvedItemName.dirHandle {
            return try reOpenHandleBestEffort(
                at: resolvedItemName.path,
                handle: parentHandle,
                requiredAccess: requiredAccess,
                bestEffortAccess: bestEffortAccess,
                options: followSymlink ? [] : .openReparsePoint
            )
        } else {
            return try openHandleBestEffort(
                forItemAt: resolvedItemName.path,
                requiredAccess: requiredAccess,
                bestEffortAccess: bestEffortAccess,
                followSymlink: followSymlink,
                platformOpenFlagsDiff: .inserted(isDir ? .windows.backupSemantics : [])
            )
        }
    }

    /// Opens the item at `path` with `requiredAccess` and as much of `bestEffortAccess` as is granted: only
    /// `requiredAccess` can fail the open, and a right left out only fails the operation that needs it. The handle
    /// is opened for synchronous I/O.
    ///
    /// The item is first opened with every right at once. When that is denied, it is opened with `requiredAccess`
    /// alone, whose failure is the one reported, and each mask of `bestEffortAccess` is then added in turn through
    /// a reopen, leaving out the ones that are denied.
    fileprivate static func openHandleBestEffort(
        forItemAt path: FilePath,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask],
        followSymlink: Bool = false,
        platformOpenFlagsDiff: UnsafeSystemHandle.OpenOptions.NativeFlagDiff<UnsafeSystemHandle.OpenOptions.NativeOpenFlag> = .init()
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        var openOptions = UnsafeSystemHandle.OpenOptions(
            access: .none,
            followSymlink: followSymlink,
            platformOpenFlagsDiff: platformOpenFlagsDiff,
            windowsExtraAccess: bestEffortAccess.reduce([requiredAccess, .synchronize]) { $0.union($1) }
        )

        // Only a denial can come from the rights the callers ask for best effort: share modes do not apply to them,
        // and none needs a privilege. Any other failure would be the one of the required rights as well.
        if !bestEffortAccess.isEmpty {
            do throws(LowLevelError) {
                return try UnsafeSystemHandle.open(at: path, openOptions: openOptions)
            } catch where error.systemCode == .accessDenied {}
        }

        openOptions.windowsExtraAccess = [requiredAccess, .synchronize]
        var handle = try UnsafeSystemHandle.open(at: path, openOptions: openOptions)
        var access = openOptions.windowsExtraAccess

        // The reopens resolve the item the way the open did.
        var flags = WindowsNtOpenFlags.synchronousIONonAlert
        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0 {
            flags.insert(.openReparsePoint)
        }
        if openOptions.openFlags & DWORD(FILE_FLAG_BACKUP_SEMANTICS) != 0 {
            flags.insert(.openForBackupIntent)
        }

        for extraAccess in bestEffortAccess {
            do {
                handle = try handle.reOpen(withAccess: [access, extraAccess], openOptions: flags)
                access.insert(extraAccess)
            } catch {}
        }

        return handle

    }


    fileprivate static func reOpenHandleBestEffort(
        at relativePath: FilePath, 
        handle: UnsafeUnownedSystemHandle, 
        requiredAccess: WindowsAccessMask, 
        bestEffortAccess: [WindowsAccessMask],
        options: WindowsNtOpenFlags = []
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        let options = options.subtracting(.synchronousIONonAlert)

        if !bestEffortAccess.isEmpty {
            do {
                let access = bestEffortAccess.reduce(requiredAccess) { $0.union($1) }
                return try handle.reOpen(
                    at: relativePath,
                    withAccess: access,
                    openOptions: options.union(access.contains(.synchronize) ? .synchronousIONonAlert : [])
                )
            } catch where error.systemCode == .accessDenied {}
        }

        var newHandle = try handle.reOpen(
            at: relativePath, 
            withAccess: requiredAccess, 
            openOptions: options.union(requiredAccess.contains(.synchronize) ? .synchronousIONonAlert : [])
        )

        var access = requiredAccess

        for extraAccess in bestEffortAccess {
            do {
                let newAccess = access.union(extraAccess)
                newHandle = try newHandle.reOpen(
                    withAccess: newAccess, 
                    openOptions: options.union(newAccess.contains(.synchronize) ? .synchronousIONonAlert : [])
                )
                access = newAccess
            } catch {}
        }

        return newHandle

    }

}
#endif
