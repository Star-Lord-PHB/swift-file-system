import SystemPackage
import PlatformCLib



extension UnsafeSystemHandle {

    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file. 
    ///             Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// ### Creation Permissions Behavior
    /// 
    /// On both Windows and Posix platforms, the posix-style [`FilePermissions`] can be used to specify 
    /// the permissions when creating a new file, but it behaves differently on the two platforms.
    /// 
    /// On Posix, it is mapped directly to the standard file mode bits. If specified as `nil` while creation
    /// is requested, it will be defaulted to `0o644` (rw-r--r--).
    /// 
    /// On Windows, the permissions will be mapped to a DACL with the best effect with the following rules:
    /// 
    /// | Posix Permission Identity | Mapped Win ACE Identity |
    /// | -- | -- |
    /// | Owner | Current User |
    /// | Group | Primary Group of Current User |
    /// | Other | "Everyone" Group |
    /// 
    /// | Posix Permission | Mapped Win Permission |
    /// | -- | -- |
    /// | Read | FILE_READ_ATTRIBUTES \| FILE_READ_EA \| FILE_READ_DATA \| STANDARD_RIGHTS_READ \| SYNCHRONIZE |
    /// | Write | FILE_WRITE_ATTRIBUTES \| FILE_WRITE_EA \| FILE_WRITE_DATA \| STANDARD_RIGHTS_WRITE \| SYNCHRONIZE |
    /// | Execute | FILE_EXECUTE \| STANDARD_RIGHTS_EXECUTE \| SYNCHRONIZE |
    /// 
    /// Such mapping is not exactly the same as the semantics of Posix file mode. For example, 0o044 means that 
    /// anyone can read the file except the owner. However, on Windows, the owner will also have read access.
    /// 
    /// Beside the difference in permission semantics, the default value behavior (when `creationPermissions` 
    /// parameter is set to `nil`) is also different, as described in the table below:
    /// 
    /// | Platform | Default Creation Permissions |
    /// | -- | -- |
    /// | Posix | 0o644 (rw-r--r--) |
    /// | Windows | Inherited from Parent Directory |
    /// 
    /// - Seealso: ``UnsafeSystemHandle/OpenOptions``
    /// 
    /// [`FilePermissions`]: https://swiftpackageindex.com/apple/swift-system/documentation/systempackage/filepermissions
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(),
        creationPermissions: FilePermissions? = nil
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0
           && openOptions.truncate
           && openOptions.creation != .assertMissing
           && openOptions.platformCreationFlagsOverride == nil {
            // On Windows, opening a symlink with truncate may erase the symlink to a regular file
            // To avoid this, we need to delay the truncate operation after opening the handle, which need to be done by
            // the caller themselves.
            throw .init(kind: .unsupported)
        }

        var securityAttributes = openOptions.securityAttributes

        // Set up security descriptor only when file creation may occur. 
        let sd = if openOptions.willCreate, let creationPermissions {
            try WindowsRawSecurityDescriptor.makeForCurrentUser(fromPosixPermissions: creationPermissions)
        } else {
            nil as WindowsRawSecurityDescriptor?
        }
        switch sd {
            case .some(let sd): securityAttributes.lpSecurityDescriptor = .init(sd.psd.unsafelyCastedMutableRawPtr)
            case .none: break
        }

        let handle = path.withPlatformString { cStr in
            CreateFileW(
                cStr, 
                openOptions.accessModeFlags, 
                openOptions.windowsShareMode.rawValue, 
                &securityAttributes, 
                openOptions.creationFlags,
                openOptions.openFlags,
                nil
            )
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        extendLifetime(sd)

        return .init(owningRawHandle: handle)

        #else 

        let flags = openOptions.accessModeFlags | openOptions.creationFlags | openOptions.openFlags

        let handle = if openOptions.willCreate {
            // on Posix, when creating file is requested, there must be a creation permission specified,
            // if not, use default permission 0o644 (rw-r--r--)
            path.withPlatformString { strPtr in 
                PlatformCLib.open(strPtr, flags, (creationPermissions ?? [.ownerReadWrite, .groupRead, .otherRead]).rawValue)
            }
        } else {
            path.withPlatformString { strPtr in 
                PlatformCLib.open(strPtr, flags)
            }
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

        #endif 

    }


    #if canImport(WinSDK)
    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file.
    ///            Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// This is an overload of the `open(at:openOptions:creationPermissions:)` method that accepts a 
    /// ``WindowsRawSecurityDescriptor/View`` for specifying creation permissions, which allows for more 
    /// fine-grained control over the security attributes of the created file on Windows platforms.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0
           && openOptions.truncate
           && openOptions.creation != .assertMissing
           && openOptions.platformCreationFlagsOverride == nil {
            // On Windows, opening a symlink with truncate may erase the symlink to a regular file
            // To avoid this, we need to delay the truncate operation after opening the handle, which need to be done by
            // the caller themselves.
            throw .init(kind: .unsupported)
        }

        var securityAttributes = openOptions.securityAttributes
        securityAttributes.lpSecurityDescriptor = .init(creationPermissions.psd.unsafelyCastedMutableRawPtr)

        let handle = path.withPlatformString { cStr in
            CreateFileW(
                cStr, 
                openOptions.accessModeFlags, 
                openOptions.windowsShareMode.rawValue, 
                &securityAttributes, 
                openOptions.creationFlags,
                openOptions.openFlags,
                nil
            )
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

    }


    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file.
    ///            Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// This is an overload of the `open(at:openOptions:creationPermissions:)` method that accepts a 
    /// ``WindowsRawSecurityDescriptor`` for specifying creation permissions, which allows for more 
    /// fine-grained control over the security attributes of the created file on Windows platforms.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: borrowing WindowsRawSecurityDescriptor
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try open(at: path, openOptions: openOptions, creationPermissions: creationPermissions.view)
    }
    #endif 


    /// Open a directory handle at the specified path.
    /// - Parameter path: The path to the directory to open.
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened directory handle.
    /// 
    /// On Posix, this method can only be used to open a directory, and will fail if the item is not a directory.
    /// 
    /// On Windows, this method can open a directory or a file.
    /// 
    /// Symbolic links are always resolved to the target for this method.
    public static func openDir(at path: FilePath) throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        let openFlags = DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_BACKUP_SEMANTICS)

        let handle = path.withPlatformString { cStr in
            CreateFileW(cStr, GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), openFlags, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

        #else

        let handle = path.withPlatformString { cStr in
            PlatformCLib.open(cStr, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)
        
        #endif 

    }

}



#if canImport(WinSDK)
/// The create options of `NtCreateFile` (the open options of `NtOpenFile`), as taken by
/// ``UnsafeSystemHandle/reOpen(at:withAccess:openOptions:attributes:creation:truncate:shareMode:creationPermissions:)``.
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
    package static func ntCreateFileWrapped(
        handle: UnsafeUnownedSystemHandle?,
        path: FilePath,
        access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows.isNormal,
        creation: FileOperationOptions.CreateFile = .never,
        truncate: Bool = false,
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsNativeShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        nonisolated(unsafe) let handle = try path.withPlatformStringTypedThrow { relativeName throws(LowLevelError) in
            var ntPath = UNICODE_STRING_COMPAT()
            InitUnicodeString(&ntPath, relativeName)
            return try ntCreateFileWrapped(
                handle: handle, path: &ntPath, access: access, openOptions: openOptions, attributes: attributes,
                creation: creation, truncate: truncate, shareMode: shareMode, creationPermissions: creationPermissions
            )
        }
        return handle
    }


    package static func ntCreateFileWrapped(
        handle: UnsafeUnownedSystemHandle?,
        path: PUNICODE_STRING_COMPAT,
        access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows.isNormal,
        creation: FileOperationOptions.CreateFile = .never,
        truncate: Bool = false,
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsNativeShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        
        let createDisposition = switch (creation, truncate) {
            case (.never, false):           ULONG(FILE_OPEN)
            case (.never, true):            ULONG(FILE_OVERWRITE)
            case (.createIfMissing, false): ULONG(FILE_OPEN_IF)
            case (.createIfMissing, true):  ULONG(FILE_OVERWRITE_IF)
            case (.assertMissing, _):       ULONG(FILE_CREATE)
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
        return reOpenHandle

    }


    /// Opens `relativePath` relative to this handle as an independent handle with exactly the given access.
    ///
    /// An empty path reopens the object itself, a stream for a stream handle. Relative to a directory, the path names
    /// an entry of it; relative to a file or a directory, a name of the form `:name:$DATA` (or `:name`) names an
    /// alternate data stream of that item. Relative to a symbolic link, `openOptions` must contain
    /// `.openReparsePoint`, or the path resolves through the link. See `NtCreateFileWrapped` in CFileSystem for the details.
    ///
    /// With `truncate`, an existing stream is emptied as it is opened (`FILE_OVERWRITE` / `FILE_OVERWRITE_IF`), in
    /// the same operation: an open that fails neither creates nor empties anything. It has no effect with
    /// `.assertMissing`. The DACL must grant `FILE_WRITE_DATA`, even when `access` does not ask for it. Emptying a
    /// named stream leaves the item alone: its attributes, extended attributes, reparse point and other streams stay,
    /// only `FILE_ATTRIBUTE_ARCHIVE` is set, as any write sets it. Emptying the unnamed data stream also deletes every
    /// named stream and extended attribute of the item, and with `.openReparsePoint` removes the reparse point of a
    /// link, which becomes an empty regular file. The unnamed data stream of a hidden or system item cannot be emptied
    /// this way with the default `attributes`, `FILE_ATTRIBUTE_NORMAL`: the open is denied.
    ///
    /// `creationPermissions` is the security descriptor given to an item the open creates; an open of an existing
    /// item ignores it.
    package func reOpen(
        at relativePath: FilePath = FilePath(),
        withAccess access: WindowsAccessMask,
        openOptions: WindowsNtOpenFlags = [],
        attributes: PlatformFileAttributes = .windows.isNormal,
        creation: FileOperationOptions.CreateFile = .never,
        truncate: Bool = false,
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsNativeShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try self.unownedHandle().reOpen(
            at: relativePath,
            withAccess: access,
            openOptions: openOptions,
            attributes: attributes,
            creation: creation,
            truncate: truncate,
            shareMode: shareMode,
            creationPermissions: creationPermissions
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
        attributes: PlatformFileAttributes = .windows.isNormal,
        creation: FileOperationOptions.CreateFile = .never,
        truncate: Bool = false,
        shareMode: UnsafeSystemHandle.OpenOptions.WindowsNativeShareMode = [.read, .write, .delete],
        creationPermissions: WindowsRawSecurityDescriptor.View? = nil
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try UnsafeSystemHandle.ntCreateFileWrapped(
            handle: self,
            path: relativePath,
            access: access,
            openOptions: openOptions,
            attributes: attributes,
            creation: creation,
            truncate: truncate,
            shareMode: shareMode,
            creationPermissions: creationPermissions
        )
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

}
#endif
