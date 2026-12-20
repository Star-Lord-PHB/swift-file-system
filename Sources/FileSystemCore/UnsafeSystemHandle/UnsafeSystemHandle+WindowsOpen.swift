import SystemPackage
import PlatformCLib



#if canImport(WinSDK)
extension UnsafeSystemHandle {

    /// What a `CreateFileW` call does when the item exists and when it doesn't.
    ///
    /// It is the `dwCreationDisposition` argument of `CreateFileW`. It is available only on Windows.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public struct Win32CreationDisposition: Sendable, RawRepresentable, Hashable {

        /// The native creation disposition.
        public let rawValue: DWORD

        /// Creates a creation disposition from a native value.
        ///
        /// - Parameter rawValue: The native value. It isn't checked.
        public init(rawValue: DWORD) {
            self.rawValue = rawValue
        }

        /// Creates a file, and fails if the item already exists.
        ///
        /// Mapped to `CREATE_NEW`. If the path is a symbolic link whose target is missing, `CreateFileW` follows the
        /// link and creates its target, unless ``Win32CreateFileFlags/openReparsePoint`` is set.
        public static let createNew: Self = .init(rawValue: DWORD(CREATE_NEW))

        /// Creates a file, and overwrites the item if it already exists.
        ///
        /// Mapped to `CREATE_ALWAYS`. When the path names a file itself rather than one of its alternate data
        /// streams, overwriting it also removes its alternate data streams and extended attributes.
        ///
        /// - Warning: `CreateFileW` accepts it with ``Win32CreateFileFlags/openReparsePoint``, although its
        ///   documentation says they can't be used together. It then overwrites a file symbolic link itself, which
        ///   becomes an empty file.
        public static let createAlways: Self = .init(rawValue: DWORD(CREATE_ALWAYS))

        /// Opens the item, and fails if there is none.
        ///
        /// Mapped to `OPEN_EXISTING`.
        public static let openExisting: Self = .init(rawValue: DWORD(OPEN_EXISTING))

        /// Opens the item, and creates a file if there is none.
        ///
        /// Mapped to `OPEN_ALWAYS`.
        public static let openAlways: Self = .init(rawValue: DWORD(OPEN_ALWAYS))

        /// Opens the item and truncates it to zero length, and fails if there is none.
        ///
        /// Mapped to `TRUNCATE_EXISTING`. Access without the `GENERIC_WRITE` bit itself makes the open fail with
        /// `ERROR_INVALID_PARAMETER`, even if it can write, such as ``WindowsAccessMask/mappedGenericWrite``.
        ///
        /// `CreateFileW` opens the item and then empties it. If emptying it fails, the open fails and leaves the item
        /// as it is. With ``Win32CreateFileFlags/deleteOnClose``, such a failure deletes the item instead, as
        /// `CreateFileW` closes the handle.
        public static let truncateExisting: Self = .init(rawValue: DWORD(TRUNCATE_EXISTING))

    }


    /// The flags and attributes of a `CreateFileW` call.
    ///
    /// It is the `dwFlagsAndAttributes` argument of `CreateFileW`. It holds the `FILE_FLAG_*` flags, the
    /// `FILE_ATTRIBUTE_*` attributes and the security quality of service. It is available only on Windows.
    ///
    /// - Warning: This type doesn't check whether the flags are valid or safe. This matters most for flags that no
    ///   member names, added through ``init(rawValue:)``. Use such flags only if you understand what they do. For
    ///   example, `FILE_FLAG_OPEN_NO_RECALL` and `SECURITY_SQOS_PRESENT` have the same value, so `CreateFileW` takes
    ///   either of them as both.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public struct Win32CreateFileFlags: Sendable, OptionSet, Hashable {

        /// The native flags and attributes.
        public let rawValue: DWORD

        /// Creates flags and attributes from native ones.
        ///
        /// - Parameter rawValue: The native flags and attributes. They aren't checked.
        public init(rawValue: DWORD) {
            self.rawValue = rawValue
        }

        /// Opens the item with backup semantics, which opening a directory needs.
        ///
        /// Mapped to `FILE_FLAG_BACKUP_SEMANTICS`.
        public static let backupSemantics: Self = .init(rawValue: DWORD(FILE_FLAG_BACKUP_SEMANTICS))

        /// Deletes the item after all of its handles are closed.
        ///
        /// Mapped to `FILE_FLAG_DELETE_ON_CLOSE`. `CreateFileW` then adds `DELETE` to the access. The handle has it,
        /// and the open fails with access denied if the caller can't get it. The open also fails with access denied on
        /// a read-only file, and when it creates the file with ``attributeReadOnly``.
        ///
        /// A directory that isn't empty when the handle of the open is closed stays, and no error is reported.
        public static let deleteOnClose: Self = .init(rawValue: DWORD(FILE_FLAG_DELETE_ON_CLOSE))

        /// Reads and writes the file without the system cache.
        ///
        /// Mapped to `FILE_FLAG_NO_BUFFERING`.
        public static let noBuffering: Self = .init(rawValue: DWORD(FILE_FLAG_NO_BUFFERING))

        /// Opens a reparse point at the final path component itself, such as a symbolic link or a junction.
        ///
        /// Mapped to `FILE_FLAG_OPEN_REPARSE_POINT`.
        public static let openReparsePoint: Self = .init(rawValue: DWORD(FILE_FLAG_OPEN_REPARSE_POINT))

        /// Opens the file for overlapped I/O.
        ///
        /// Mapped to `FILE_FLAG_OVERLAPPED`.
        ///
        /// - Warning: Don't use synchronous reads or writes on a handle opened with this flag. Use only overlapped
        ///   I/O on it.
        public static let overlappedIO: Self = .init(rawValue: DWORD(FILE_FLAG_OVERLAPPED))

        /// Tells the system cache that the file is read at random positions.
        ///
        /// Mapped to `FILE_FLAG_RANDOM_ACCESS`.
        public static let randomAccess: Self = .init(rawValue: DWORD(FILE_FLAG_RANDOM_ACCESS))

        /// Tells the system cache that the file is read from beginning to end.
        ///
        /// Mapped to `FILE_FLAG_SEQUENTIAL_SCAN`.
        public static let sequentialScan: Self = .init(rawValue: DWORD(FILE_FLAG_SEQUENTIAL_SCAN))

        /// Makes writes go through the system cache to the storage device.
        ///
        /// Mapped to `FILE_FLAG_WRITE_THROUGH`.
        public static let writeThrough: Self = .init(rawValue: DWORD(FILE_FLAG_WRITE_THROUGH))

        /// Makes the file hidden when the open creates or overwrites it.
        ///
        /// Mapped to `FILE_ATTRIBUTE_HIDDEN`.
        public static let attributeHidden: Self = .init(rawValue: DWORD(FILE_ATTRIBUTE_HIDDEN))

        /// Makes the file read-only when the open creates or overwrites it.
        ///
        /// Mapped to `FILE_ATTRIBUTE_READONLY`. The handle of the open can still write to the file.
        public static let attributeReadOnly: Self = .init(rawValue: DWORD(FILE_ATTRIBUTE_READONLY))

        /// Makes the file a system file when the open creates or overwrites it.
        ///
        /// Mapped to `FILE_ATTRIBUTE_SYSTEM`.
        public static let attributeSystem: Self = .init(rawValue: DWORD(FILE_ATTRIBUTE_SYSTEM))

        /// Marks the file as temporary when the open creates or overwrites it.
        ///
        /// Mapped to `FILE_ATTRIBUTE_TEMPORARY`.
        public static let attributeTemporary: Self = .init(rawValue: DWORD(FILE_ATTRIBUTE_TEMPORARY))

    }


    /// What other opens of an item can do while a handle from `CreateFileW` is open.
    ///
    /// It is the `dwShareMode` argument of `CreateFileW`. It is available only on Windows.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public struct Win32ShareMode: Sendable, OptionSet, Hashable {

        /// The native share mode.
        public let rawValue: DWORD

        /// Creates a share mode from a native one.
        ///
        /// - Parameter rawValue: The native share mode. It isn't checked.
        public init(rawValue: DWORD) {
            self.rawValue = rawValue
        }

        /// Lets other opens read the item.
        ///
        /// Mapped to `FILE_SHARE_READ`.
        public static let read: Self = .init(rawValue: DWORD(FILE_SHARE_READ))

        /// Lets other opens write to the item.
        ///
        /// Mapped to `FILE_SHARE_WRITE`.
        public static let write: Self = .init(rawValue: DWORD(FILE_SHARE_WRITE))

        /// Lets other opens delete or rename the item.
        ///
        /// Mapped to `FILE_SHARE_DELETE`.
        public static let delete: Self = .init(rawValue: DWORD(FILE_SHARE_DELETE))

    }


    /// Opens a handle to the item at a path with `CreateFileW`.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - access: The access of the handle.
    ///   - creation: What the open does when the item exists and when it doesn't. The default opens an existing
    ///     item, and fails if there is none.
    ///   - flags: The flags and attributes of the open. The default is none.
    ///   - inheritable: Whether child processes created to inherit handles get the handle. The default is `false`.
    ///   - shareMode: What other opens of the item can do while the handle is open. By default other opens can read,
    ///     write, delete and rename the item.
    ///   - creationPermissions: The security descriptor of a file that the open creates. An open that doesn't create
    ///     a file ignores it. With the default, `nil`, a new file gets the permissions it inherits from its parent
    ///     directory.
    ///
    /// - Returns: The opened handle.
    ///
    /// The arguments are passed to `CreateFileW` as they are, and nothing is added to them.
    ///
    /// `CreateFileW` itself adds `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE` to the access of every open. The handle
    /// always has them, and the open fails with access denied if the caller can't get them.
    ///
    /// It is available only on Windows.
    ///
    /// - Warning: `CreateFileW` accepts ``Win32CreationDisposition/createAlways`` with
    ///   ``Win32CreateFileFlags/openReparsePoint``, although its documentation says they can't be used together. It
    ///   then overwrites a file symbolic link itself, which becomes an empty file.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public static func win32CreateFile(
        at path: FilePath,
        access: WindowsAccessMask,
        creation: Win32CreationDisposition = .openExisting,
        flags: Win32CreateFileFlags = [],
        inheritable: Bool = false,
        shareMode: Win32ShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        var securityAttributes = SECURITY_ATTRIBUTES()
        securityAttributes.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        securityAttributes.lpSecurityDescriptor = UnsafeMutableRawPointer(creationPermissions?.psd.unsafelyCastedMutableRawPtr)
        securityAttributes.bInheritHandle = WindowsBool(inheritable)

        let rawHandle = path.withPlatformString { cStr in
            CreateFileW(cStr, access.rawValue, shareMode.rawValue, &securityAttributes, creation.rawValue, flags.rawValue, nil)
        }
        guard let rawHandle, rawHandle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: rawHandle)

    }


    /// Opens a handle to the item at a path with `CreateFileW`, giving a file that the open creates a security
    /// descriptor.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - access: The access of the handle.
    ///   - creation: What the open does when the item exists and when it doesn't. The default opens an existing
    ///     item, and fails if there is none.
    ///   - flags: The flags and attributes of the open. The default is none.
    ///   - inheritable: Whether child processes created to inherit handles get the handle. The default is `false`.
    ///   - shareMode: What other opens of the item can do while the handle is open. By default other opens can read,
    ///     write, delete and rename the item.
    ///   - creationPermissions: The security descriptor of a file that the open creates. An open that doesn't create
    ///     a file ignores it.
    ///
    /// - Returns: The opened handle.
    ///
    /// It opens the item as the overload that takes a `WindowsRawSecurityDescriptor.View` does.
    ///
    /// It is available only on Windows.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public static func win32CreateFile(
        at path: FilePath,
        access: WindowsAccessMask,
        creation: Win32CreationDisposition = .openExisting,
        flags: Win32CreateFileFlags = [],
        inheritable: Bool = false,
        shareMode: Win32ShareMode = [.read, .write, .delete],
        creationPermissions: borrowing WindowsRawSecurityDescriptor
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try win32CreateFile(
            at: path,
            access: access,
            creation: creation,
            flags: flags,
            inheritable: inheritable,
            shareMode: shareMode,
            creationPermissions: creationPermissions.view
        )
    }

}



// MARK: - NT open

/// The create options of `NtCreateFile` (the open options of `NtOpenFile`), as taken by
/// ``UnsafeSystemHandle/reOpen(at:withAccess:openOptions:attributes:creation:shareMode:creationPermissions:)``.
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



extension UnsafeSystemHandle {

    package static func ntCreateFileWrapped(
        handle: UnsafeUnownedSystemHandle?,
        path: FilePath,
        access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows(.isNormal),
        creation: UnsafeSystemHandle.OpenOptions.Creation = .never(),
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        nonisolated(unsafe) let handle = try path.withPlatformStringTypedThrow { relativeName throws(LowLevelError) in
            var ntPath = UNICODE_STRING_COMPAT()
            InitUnicodeString(&ntPath, relativeName)
            return try ntCreateFileWrapped(
                handle: handle, path: &ntPath, access: access, openOptions: openOptions, attributes: attributes,
                creation: creation, shareMode: shareMode, creationPermissions: creationPermissions
            )
        }
        return handle
    }


    package static func ntCreateFileWrapped(
        handle: UnsafeUnownedSystemHandle?,
        path: PUNICODE_STRING_COMPAT,
        access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows(.isNormal),
        creation: UnsafeSystemHandle.OpenOptions.Creation = .never(),
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        
        // Like `CreateFileW` for `TRUNCATE_EXISTING`, `never(truncate: true)` opens the item as it is and then empties
        // it through the handle. `FILE_OVERWRITE` would also delete the named streams and extended attributes of the
        // item, turn a link opened itself into an empty file, and refuse a hidden or system item.
        let createDisposition = switch creation {
            case .never:                            ULONG(FILE_OPEN)
            case .createIfMissing(truncate: false): ULONG(FILE_OPEN_IF)
            case .createIfMissing(truncate: true):  ULONG(FILE_OVERWRITE_IF)
            case .assertMissing:                    ULONG(FILE_CREATE)
        }

        let newHandle = NtCreateFileWrapped(
            handle?.unsafeRawHandle, path, access.rawValue, shareMode.rawValue, attributes.rawValue, 
            createDisposition, openOptions.rawValue, creationPermissions?.psd.unsafelyCastedMutableRawPtr
        )

        guard let newHandle, newHandle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        // This new handle is completely independent of the original one, so we can safely send it
        nonisolated(unsafe) let reOpenHandle = UnsafeSystemHandle(owningRawHandle: newHandle)
        if creation == .never(truncate: true) {
            try reOpenHandle.setAllocationSizeToZero()
        }
        return reOpenHandle

    }


    /// Opens `relativePath` relative to this handle as an independent handle with exactly the given access.
    ///
    /// An empty path reopens the object itself, a stream for a stream handle. Relative to a directory, the path names
    /// an entry of it; relative to a file or a directory, a name of the form `:name:$DATA` (or `:name`) names an
    /// alternate data stream of that item. Relative to a symbolic link, `openOptions` must contain `.openReparsePoint`,
    /// or the path resolves through the link. An empty path instead fails without it relative to a link itself, to a
    /// junction itself on a local volume, or to an item whose reparse tag no filter handles. Over SMB, a reopen is
    /// rebuilt from the name the handle was opened with, so an empty path resolves that name again rather than naming
    /// the object behind the handle: it follows a junction named there without `.openReparsePoint` and opens the
    /// junction itself with it, whichever item the handle refers to. See `NtCreateFileWrapped` in CFileSystem for the
    /// details.
    ///
    /// With `never(truncate: true)`, an existing stream is opened as it is (`FILE_OPEN`) and then emptied through the
    /// new handle, as `CreateFileW` does for `TRUNCATE_EXISTING`. Only the data of the stream is emptied: the other
    /// streams, extended attributes, attributes and reparse point of the item stay, only `FILE_ATTRIBUTE_ARCHIVE` is
    /// set, as any write sets it, and a hidden or system item is emptied as well. If emptying fails, the reopen fails
    /// and leaves the stream as it is; an `access` without `FILE_WRITE_DATA` fails this way with access denied. With
    /// `.deleteOnClose`, a failure to empty the stream deletes the item instead, as the handle is closed.
    ///
    /// With `createIfMissing(truncate: true)`, an existing stream is emptied as it is opened (`FILE_OVERWRITE_IF`), in
    /// the same operation: an open that fails neither creates nor empties anything. The DACL must grant
    /// `FILE_WRITE_DATA`, even when `access` does not ask for it. Emptying a named stream leaves the item alone: its
    /// attributes, extended attributes, reparse point and other streams stay, only `FILE_ATTRIBUTE_ARCHIVE` is set, as
    /// any write sets it. Emptying the unnamed data stream also deletes every named stream and extended attribute of
    /// the item, and with `.openReparsePoint` removes the reparse point of a link, which becomes an empty regular file.
    /// The unnamed data stream of a hidden or system item cannot be emptied this way with the default `attributes`,
    /// `FILE_ATTRIBUTE_NORMAL`: the open is denied.
    ///
    /// `creationPermissions` is the security descriptor given to an item the open creates; an open of an existing
    /// item ignores it.
    package func reOpen(
        at relativePath: FilePath = FilePath(),
        withAccess access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows(.isNormal),
        creation: UnsafeSystemHandle.OpenOptions.Creation = .never(),
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try self.unownedHandle().reOpen(
            at: relativePath,
            withAccess: access,
            openOptions: openOptions,
            attributes: attributes,
            creation: creation,
            shareMode: shareMode,
            creationPermissions: creationPermissions
        )
    }

}



extension UnsafeUnownedSystemHandle {

    package func reOpen(
        at relativePath: FilePath = FilePath(),
        withAccess access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows(.isNormal),
        creation: UnsafeSystemHandle.OpenOptions.Creation = .never(),
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try UnsafeSystemHandle.ntCreateFileWrapped(
            handle: self,
            path: relativePath,
            access: access,
            openOptions: openOptions,
            attributes: attributes,
            creation: creation,
            shareMode: shareMode,
            creationPermissions: creationPermissions
        )
    }

}
#endif
