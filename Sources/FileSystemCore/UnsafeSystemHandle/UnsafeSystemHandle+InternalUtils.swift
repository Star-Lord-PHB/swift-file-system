import SystemPackage
import PlatformCLib


#if canImport(WinSDK)
/// The create options of `NtCreateFile` (the open options of `NtOpenFile`), as taken by
/// ``UnsafeSystemHandle/reOpen(at:withAccess:openOptions:creation:truncate:shareMode:)``.
package struct WindowsNtOpenFlags: OptionSet, Sendable {

    package let rawValue: ULONG

    package init(rawValue: ULONG) {
        self.rawValue = rawValue
    }

    /// `FILE_DIRECTORY_FILE`: the object must be a directory, otherwise the open fails with `ERROR_DIRECTORY`.
    package static let directoryFile: Self = .init(rawValue: ULONG(FILE_DIRECTORY_FILE))
    /// `FILE_NON_DIRECTORY_FILE`: the object must not be a directory.
    package static let nonDirectoryFile: Self = .init(rawValue: ULONG(FILE_NON_DIRECTORY_FILE))
    /// `FILE_SYNCHRONOUS_IO_NONALERT`: I/O through the handle is synchronous and uses a file position. Requires
    /// `SYNCHRONIZE`. Without this flag or ``synchronousIOAlert`` the handle is opened for asynchronous I/O.
    package static let synchronousIONonAlert: Self = .init(rawValue: ULONG(FILE_SYNCHRONOUS_IO_NONALERT))
    /// `FILE_SYNCHRONOUS_IO_ALERT`: like ``synchronousIONonAlert``, with alertable waits. Requires `SYNCHRONIZE`.
    package static let synchronousIOAlert: Self = .init(rawValue: ULONG(FILE_SYNCHRONOUS_IO_ALERT))
    /// `FILE_OPEN_REPARSE_POINT`: open a reparse point itself rather than what it refers to.
    package static let openReparsePoint: Self = .init(rawValue: ULONG(FILE_OPEN_REPARSE_POINT))
    /// `FILE_OPEN_FOR_BACKUP_INTENT`: lets an enabled backup or restore privilege override the access check.
    package static let openForBackupIntent: Self = .init(rawValue: ULONG(FILE_OPEN_FOR_BACKUP_INTENT))
    /// `FILE_SEQUENTIAL_ONLY`: the file is accessed sequentially.
    package static let sequentialOnly: Self = .init(rawValue: ULONG(FILE_SEQUENTIAL_ONLY))
    /// `FILE_RANDOM_ACCESS`: the file is accessed randomly.
    package static let randomAccess: Self = .init(rawValue: ULONG(FILE_RANDOM_ACCESS))
    /// `FILE_WRITE_THROUGH`: writes reach the disk before they complete.
    package static let writeThrough: Self = .init(rawValue: ULONG(FILE_WRITE_THROUGH))
    /// `FILE_NO_INTERMEDIATE_BUFFERING`: no caching; offsets and lengths must be sector-aligned.
    package static let noIntermediateBuffering: Self = .init(rawValue: ULONG(FILE_NO_INTERMEDIATE_BUFFERING))
    /// `FILE_DELETE_ON_CLOSE`: the object is deleted when the last handle to it is closed. Requires `DELETE`.
    package static let deleteOnClose: Self = .init(rawValue: ULONG(FILE_DELETE_ON_CLOSE))

}
#endif


extension UnsafeSystemHandle {

    package func reOpenForDir() throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try self.unownedHandle().reOpenForDir()
    }


    #if canImport(WinSDK)
    /// Opens `relativePath` relative to this handle as an independent handle with exactly the given access.
    ///
    /// An empty path reopens the object itself, a stream for a stream handle. Relative to a directory, the path names
    /// an entry of it; relative to a file or a directory, a name of the form `:name:$DATA` (or `:name`) names an
    /// alternate data stream of that item. Relative to a symbolic link, `openOptions` must contain
    /// `.openReparsePoint`, or the path resolves through the link. See `ReOpenHandle` in CFileSystem for the details.
    ///
    /// With `truncate`, an existing stream is emptied as it is opened (`FILE_OVERWRITE` / `FILE_OVERWRITE_IF`), in
    /// the same operation: an open that fails neither creates nor empties anything. It has no effect with
    /// `.assertMissing`. The DACL must grant `FILE_WRITE_DATA`, even when `access` does not ask for it. Emptying a
    /// named stream leaves the item alone: its attributes, extended attributes, reparse point and other streams stay,
    /// only `FILE_ATTRIBUTE_ARCHIVE` is set, as any write sets it. Emptying the unnamed data stream also deletes every
    /// named stream and extended attribute of the item, and with `.openReparsePoint` removes the reparse point of a
    /// link, which becomes an empty regular file. The unnamed data stream of a hidden or system item cannot be emptied
    /// this way: the reopen passes `FILE_ATTRIBUTE_NORMAL`, so the open is denied.
    package func reOpen(
        at relativePath: FilePath = FilePath(),
        withAccess access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        creation: FileOperationOptions.CreateFile = .never,
        truncate: Bool = false,
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsNativeShareMode = [.read, .write, .delete]
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try self.unownedHandle().reOpen(
            at: relativePath,
            withAccess: access,
            openOptions: openOptions,
            creation: creation,
            truncate: truncate,
            shareMode: shareMode
        )
    }
    #endif

}



extension UnsafeUnownedSystemHandle {

    package func reOpenForDir() throws(LowLevelError) -> sending UnsafeSystemHandle {

        #if canImport(WinSDK)

        return try reOpen(
            withAccess: [.listDirectory, .readAttributes, .synchronize],
            openOptions: [.directoryFile, .synchronousIONonAlert, .openForBackupIntent]
        )

        #else

        let newHandle = openat(unsafeRawHandle, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard newHandle >= 0 else {
            try LowLevelError.assertError()
        }

        // This new handle is completely independent of the original one, so we can safely send it
        nonisolated(unsafe) let reOpenHandle = UnsafeSystemHandle(owningRawHandle: newHandle)
        return reOpenHandle

        #endif

    }


    #if canImport(WinSDK)
    package func reOpen(
        at relativePath: FilePath = FilePath(),
        withAccess access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        creation: FileOperationOptions.CreateFile = .never,
        truncate: Bool = false,
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsNativeShareMode = [.read, .write, .delete]
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {

        let createDisposition = switch (creation, truncate) {
            case (.never, false):           ULONG(FILE_OPEN)
            case (.never, true):            ULONG(FILE_OVERWRITE)
            case (.createIfMissing, false): ULONG(FILE_OPEN_IF)
            case (.createIfMissing, true):  ULONG(FILE_OVERWRITE_IF)
            case (.assertMissing, _):       ULONG(FILE_CREATE)
        }

        let newHandle = relativePath.withPlatformString { relativeName in
            ReOpenHandle(unsafeRawHandle, relativeName, access.rawValue, shareMode.rawValue, createDisposition, openOptions.rawValue)
        }

        guard let newHandle, newHandle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        // This new handle is completely independent of the original one, so we can safely send it
        nonisolated(unsafe) let reOpenHandle = UnsafeSystemHandle(owningRawHandle: newHandle)
        return reOpenHandle

    }
    #endif

}



#if !canImport(WinSDK)
extension UnsafeSystemHandle {

    package func openDescendant(
        at relativePath: FilePath, 
        options: OpenOptions = .init(),
        creationPermissions: FilePermissions? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try self.unownedHandle().openDescendant(at: relativePath, options: options, creationPermissions: creationPermissions)
    }

    package func info(ofDescendantAt relativePath: FilePath, followSymlink: Bool) throws(LowLevelError) -> FileInfo {
        return try self.unownedHandle().info(ofDescendantAt: relativePath, followSymlink: followSymlink)
    }

}



extension UnsafeUnownedSystemHandle {

    /// Posix `openat`, relativePath must be a relative path and `self` must be a directory handle.
    package func openDescendant(
        at relativePath: FilePath, 
        options: UnsafeSystemHandle.OpenOptions = .init(),
        creationPermissions: FilePermissions? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {

        precondition(relativePath.isRelative, "The path must be relative")

        let flags = options.accessModeFlags | options.creationFlags | options.openFlags

        let handle = if options.willCreate {
            // on Posix, when creating file is requested, there must be a creation permission specified,
            // if not, use default permission 0o644 (rw-r--r--)
            relativePath.withPlatformString { strPtr in 
                openat(unsafeRawHandle, strPtr, flags, (creationPermissions ?? [.ownerReadWrite, .groupRead, .otherRead]).rawValue)
            }
        } else {
            relativePath.withPlatformString { strPtr in 
                openat(unsafeRawHandle, strPtr, flags)
            }
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

    }


    package func info(ofDescendantAt relativePath: FilePath, followSymlink: Bool) throws(LowLevelError) -> FileInfo {

        precondition(relativePath.isRelative, "The path must be relative")

        var st = PlatformInteropTypes.Stat.PlatformStat()

        var flags = 0 as Int32
        if !followSymlink { flags |= AT_SYMLINK_NOFOLLOW }

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in
                PlatformCLib.fstatat(unsafeRawHandle, pathPtr, &st, flags)
            }
        }
        #else
        if relativePath.isEmpty { flags |= AT_EMPTY_PATH }
        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in
                _statx(unsafeRawHandle, pathPtr, flags, &st)
            }
        }
        #endif

        return .init(stat: .init(platformStat: st))

    }

}
#endif
