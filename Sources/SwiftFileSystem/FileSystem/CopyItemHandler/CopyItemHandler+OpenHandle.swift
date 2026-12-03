import SystemPackage
import FileSystemCore
import PlatformCLib



#if !canImport(WinSDK)
extension CopyItemHandler {

    static func openHandle(
        forItemAt resolvedItemName: ResolvedItemName,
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
    static func openDirSearchHandle(forItemAt resolvedItemName: ResolvedItemName) throws(LowLevelError) -> UnsafeSystemHandle {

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

    /// Reopens `handle` with `requiredAccess` and as much of `bestEffortAccess` as is granted: only `requiredAccess` can
    /// fail the reopen. The new handle is for synchronous I/O only when the rights it gets include `SYNCHRONIZE`.
    static func reOpenHandle(
        _ handle: UnsafeUnownedSystemHandle,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask],
        options: WindowsNtOpenFlags = []
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try _reOpenHandle(
            at: .init(),
            handle: handle,
            requiredAccess: requiredAccess,
            bestEffortAccess: bestEffortAccess,
            options: options
        )
    }

    /// Reopens `handle` as the overload taking an unowned handle does. The handle is only borrowed for the call: the
    /// caller can still close it afterwards, which it cannot once it has taken an unowned view of it itself.
    static func reOpenHandle(
        _ handle: borrowing UnsafeSystemHandle,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask],
        options: WindowsNtOpenFlags = []
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try reOpenHandle(
            handle.unownedHandle(),
            requiredAccess: requiredAccess,
            bestEffortAccess: bestEffortAccess,
            options: options
        )
    }

    /// Opens the existing item at `resolvedItemName` with `requiredAccess` and as much of `bestEffortAccess` as is
    /// granted: only `requiredAccess` can fail the open.
    ///
    /// An item relative to its parent opens through a reopen of the parent handle, for synchronous I/O only when the
    /// rights it gets include `SYNCHRONIZE`. An item by path always gets `SYNCHRONIZE` and synchronous I/O, and opens
    /// with backup semantics when `allowDir`, which a directory needs.
    static func openHandle(
        forItemAt resolvedItemName: ResolvedItemName,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask] = [],
        followSymlink: Bool = false,
        allowDir: Bool = false
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        if let parentHandle = resolvedItemName.dirHandle {
            return try _reOpenHandle(
                at: resolvedItemName.path,
                handle: parentHandle,
                requiredAccess: requiredAccess,
                bestEffortAccess: bestEffortAccess,
                options: followSymlink ? [] : .openReparsePoint
            )
        } else {
            return try _openHandle(
                forItemAt: resolvedItemName.path,
                requiredAccess: requiredAccess,
                bestEffortAccess: bestEffortAccess,
                followSymlink: followSymlink,
                platformOpenFlagsDiff: .inserted(allowDir ? .windows.backupSemantics : [])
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
    fileprivate static func _openHandle(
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


    fileprivate static func _reOpenHandle(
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



extension CopyItemHandler {

    #if canImport(WinSDK)
    /// Opens the source item at `resolvedItemName`, without following it, for its metadata: with
    /// `FILE_READ_ATTRIBUTES`, `SYNCHRONIZE` as well when `requireSynchronize`, and best effort the rights the metadata
    /// selected needs besides: `READ_CONTROL` for the permissions or the owner and group, `FILE_READ_EA` for the
    /// extended attributes. A source denying them is copied without them, the failure reported when they are read
    /// (``completeSrcMetadata(_:forHandle:)``).
    ///
    /// An item of a tree opens relative to its parent, whatever its kind. A copy root opens by path, which always takes
    /// `SYNCHRONIZE` for synchronous I/O, and with backup semantics when `allowDir`, which a directory needs.
    func openWindowsSrcMetadataHandle(
        forItemAt resolvedItemName: ResolvedItemName,
        requireSynchronize: Bool = false,
        allowDir: Bool = false
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        var access = [WindowsAccessMask]()
        if !options.metadataCopyOptions.isDisjoint(with: [.permissions, .ownership]) { access.append(.readControl) }
        if options.metadataCopyOptions.contains(.extendedAttributes) { access.append(.readExtentedAttrs) }
        return try Self.openHandle(
            forItemAt: resolvedItemName,
            requiredAccess: [.readAttributes, requireSynchronize ? .synchronize : []],
            bestEffortAccess: access,
            followSymlink: false,
            allowDir: allowDir
        )
    }
    #endif

    /// Closes `handle`, a handle that read a source. Given `srcBasicInfo`, the access time cached in it is written back
    /// as the handle is closed, whether the close succeeds or not, through
    /// ``restoreSrcAccessTime(forHandle:srcBasicInfo:)``. Throws the error of the close.
    ///
    /// On POSIX the time is written through `handle`, before closing it: reads push the access time as they are made,
    /// a close does not. On Windows it is written once `handle` is closed, through a reopen taken before: on FAT the
    /// close of a handle that read the file pushes its access time again. The reopen needs `FILE_WRITE_ATTRIBUTES`,
    /// which the DACL of the source may deny, and takes `FILE_READ_ATTRIBUTES` best effort: without it the access time
    /// is written without being compared first. It does not follow a reparse point, so that it reaches the item read, a
    /// link itself, without a filter owning a reparse point acting on it.
    static func closeSrcHandle(
        _ handle: consuming UnsafeSystemHandle,
        restoringAccessTimeWith srcBasicInfo: BasicInfo?
    ) throws(LowLevelError) {
        #if canImport(WinSDK)
        let srcTimesHandle = if srcBasicInfo != nil {
            try? reOpenHandle(
                handle,
                requiredAccess: .writeAttributes,
                bestEffortAccess: [.readAttributes],
                options: .openReparsePoint
            )
        } else {
            nil as UnsafeSystemHandle?
        }
        var closeError: LowLevelError? = nil
        do {
            try handle.close()
        } catch {
            closeError = error
        }
        if let srcTimesHandle, let srcBasicInfo {
            restoreSrcAccessTime(forHandle: srcTimesHandle, srcBasicInfo: srcBasicInfo)
        }
        if let closeError { throw closeError }
        #else
        if let srcBasicInfo {
            restoreSrcAccessTime(forHandle: handle, srcBasicInfo: srcBasicInfo)
        }
        try handle.close()
        #endif
    }

}
