import SystemPackage
import PlatformCLib



extension UnsafeSystemHandle {

    /// Opens a handle to the item at a path.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - openOptions: The options of the open.
    ///   - creationPermissions: The permissions of a file that the open creates, or `nil` for the default ones. An
    ///     open that doesn't create a file ignores them.
    ///
    /// - Returns: The opened handle.
    ///
    /// On POSIX platforms the options and the permissions are passed to `open` as they are.
    ///
    /// On Windows the options are passed to `CreateFileW`, with these differences:
    /// - For `never(truncate: true)`, the item is opened with `OPEN_EXISTING` and then emptied through the handle,
    ///   which is what `CreateFileW` does for `TRUNCATE_EXISTING`. Unlike `TRUNCATE_EXISTING`, it doesn't need
    ///   `GENERIC_WRITE` in the access, and the handle keeps the access it asks for. If emptying the file fails, the
    ///   open fails and leaves the file as it is. An access that can neither write nor append data fails this way
    ///   with access denied. With ``OpenOptions/PlatformOpenFlags/Windows/deleteOnClose``, a failure to empty the
    ///   file deletes it instead, as the handle is closed.
    /// - `createIfMissing(truncate: true)` with ``OpenOptions/PlatformOpenFlags/symlinkItself`` fails with
    ///   ``PlatformErrorKind/unsupported``, as ``OpenOptions/Creation`` describes.
    ///
    /// ### Creation Permissions
    ///
    /// On POSIX platforms the permissions are the mode argument of `open`. The default is `0o644` (`rw-r--r--`).
    ///
    /// On Windows the permissions are mapped to a DACL as closely as possible:
    ///
    /// | POSIX class | Windows trustee |
    /// | -- | -- |
    /// | Owner | The current user |
    /// | Group | The primary group of the current user |
    /// | Other | Everyone |
    ///
    /// | POSIX permission | Windows access |
    /// | -- | -- |
    /// | Read | `FILE_READ_ATTRIBUTES \| FILE_READ_EA \| FILE_READ_DATA \| STANDARD_RIGHTS_READ \| SYNCHRONIZE` |
    /// | Write | `FILE_WRITE_ATTRIBUTES \| FILE_WRITE_EA \| FILE_WRITE_DATA \| STANDARD_RIGHTS_WRITE \| SYNCHRONIZE` |
    /// | Execute | `FILE_EXECUTE \| STANDARD_RIGHTS_EXECUTE \| SYNCHRONIZE` |
    ///
    /// The mapping doesn't keep every POSIX meaning. For example, `0o044` lets everyone except the owner read a file
    /// on POSIX platforms, but the owner can read it on Windows too. Without permissions, a new file on Windows gets
    /// the permissions it inherits from its parent directory.
    ///
    /// - Seealso: ``UnsafeSystemHandle/OpenOptions``
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(),
        creationPermissions: FilePermissions? = nil
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        if let creationPermissions {
            let sd = try WindowsRawSecurityDescriptor.makeForCurrentUser(fromPosixPermissions: creationPermissions)
            return try openOnWindows(at: path, openOptions: openOptions, securityDescriptor: sd.view)
        }
        return try openOnWindows(at: path, openOptions: openOptions, securityDescriptor: nil)

        #else 

        let handle = path.withPlatformString { strPtr in
            PlatformCLib.open(strPtr, openOptions.openFlags, (creationPermissions ?? [.ownerReadWrite, .groupRead, .otherRead]).rawValue)
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

        #endif 

    }


    #if canImport(WinSDK)
    /// Opens a handle to the item at a path, giving a file that the open creates a security descriptor.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - openOptions: The options of the open.
    ///   - creationPermissions: The security descriptor of a file that the open creates. An open that doesn't
    ///     create a file ignores it.
    ///
    /// - Returns: The opened handle.
    ///
    /// It opens the item as the overload that takes `FilePermissions` does.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try openOnWindows(at: path, openOptions: openOptions, securityDescriptor: creationPermissions)
    }


    /// Opens a handle to the item at a path, giving a file that the open creates a security descriptor.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - openOptions: The options of the open.
    ///   - creationPermissions: The security descriptor of a file that the open creates. An open that doesn't
    ///     create a file ignores it.
    ///
    /// - Returns: The opened handle.
    ///
    /// It opens the item as the overload that takes `FilePermissions` does.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: borrowing WindowsRawSecurityDescriptor
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try openOnWindows(at: path, openOptions: openOptions, securityDescriptor: creationPermissions.view)
    }


    private static func openOnWindows(
        at path: FilePath,
        openOptions: OpenOptions,
        securityDescriptor: WindowsRawSecurityDescriptor.View?
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        // `CreateFileW` accepts `CREATE_ALWAYS` with `FILE_FLAG_OPEN_REPARSE_POINT`, and turns a file symbolic link
        // into an empty file.
        if openOptions.creation == .createIfMissing(truncate: true) && openOptions.flags.contains(.symlinkItself) {
            throw .init(kind: .unsupported)
        }

        // `TRUNCATE_EXISTING` needs the `GENERIC_WRITE` bit itself in the access. Instead the item is opened as it is
        // and then emptied through the handle, which is what `CreateFileW` does for `TRUNCATE_EXISTING`. A handle that
        // can append but not write data is opened with `FILE_WRITE_DATA` as well, and reduced to its own access after
        // the truncation. Writes through it then still go to the end of the file.
        let truncatesExisting = openOptions.creation == .never(truncate: true)
        var desiredAccess = openOptions.desiredAccess
        var reducedAccess = nil as WindowsAccessMask?
        if truncatesExisting && desiredAccess & DWORD(MAXIMUM_ALLOWED) == 0 {
            let mappedAccess = openOptions.estimatedMappedWindowsAccess
            if mappedAccess.contains(.appendData) && !mappedAccess.contains(.writeData) {
                desiredAccess |= WindowsAccessMask.writeData.rawValue
                reducedAccess = mappedAccess
            }
        }

        var securityAttributes = openOptions.securityAttributes
        securityAttributes.lpSecurityDescriptor = UnsafeMutableRawPointer(securityDescriptor?.psd.unsafelyCastedMutableRawPtr)
        if reducedAccess != nil {
            // Only the reduced handle may be inherited, never the one that can write anywhere in the file.
            securityAttributes.bInheritHandle = false
        }

        let rawHandle = path.withPlatformString { cStr in
            CreateFileW(
                cStr, 
                desiredAccess, 
                openOptions.windowsShareMode.rawValue, 
                &securityAttributes, 
                truncatesExisting ? DWORD(OPEN_EXISTING) : openOptions.creationDisposition,
                openOptions.flagsAndAttributes,
                nil
            )
        }
        guard let rawHandle, rawHandle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }
        let handle = UnsafeSystemHandle(owningRawHandle: rawHandle)

        if truncatesExisting {
            try handle.setAllocationSizeToZero()
        }

        return if let reducedAccess {
            try handle.duplicate(withAccess: reducedAccess, inheritable: !openOptions.closeOnExec)
        } else {
            handle
        }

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

        let handle = relativePath.withPlatformString { strPtr in 
            openat(unsafeRawHandle, strPtr, options.openFlags, (creationPermissions ?? [.ownerReadWrite, .groupRead, .otherRead]).rawValue)
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

    }

}
#endif
