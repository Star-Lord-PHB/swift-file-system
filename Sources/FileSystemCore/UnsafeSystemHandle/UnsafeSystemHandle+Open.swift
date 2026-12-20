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

        return try posixOpen(
            at: path,
            access: openOptions.posixAccessMode,
            flags: openOptions.posixOpenFlags,
            closeOnExec: openOptions.closeOnExec,
            creationPermissions: creationPermissions ?? [.ownerReadWrite, .groupRead, .otherRead]
        )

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
        var access = WindowsAccessMask(rawValue: openOptions.desiredAccess)
        var reducedAccess = nil as WindowsAccessMask?
        if truncatesExisting && access.rawValue & DWORD(MAXIMUM_ALLOWED) == 0 {
            let mappedAccess = openOptions.estimatedMappedWindowsAccess
            if mappedAccess.contains(.appendData) && !mappedAccess.contains(.writeData) {
                access.insert(.writeData)
                reducedAccess = mappedAccess
            }
        }

        let handle = try win32CreateFile(
            at: path,
            access: access,
            creation: truncatesExisting ? .openExisting : .init(rawValue: openOptions.creationDisposition),
            flags: .init(rawValue: openOptions.flagsAndAttributes),
            // Only the reduced handle may be inherited, never the one that can write anywhere in the file.
            inheritable: reducedAccess == nil && !openOptions.closeOnExec,
            shareMode: openOptions.windowsShareMode,
            creationPermissions: securityDescriptor
        )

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


    /// Opens a handle to the directory at a path.
    ///
    /// - Parameter path: The path of the directory.
    ///
    /// - Returns: The opened handle.
    ///
    /// It opens the item as ``open(at:openOptions:creationPermissions:)`` does, with read access and the flags
    /// ``OpenOptions/PlatformOpenFlags/Posix/directory`` and ``OpenOptions/PlatformOpenFlags/Windows/backupSemantics``.
    /// A symbolic link is followed.
    ///
    /// On POSIX platforms the open fails if the item isn't a directory. On Windows it opens a file as well.
    public static func openDir(at path: FilePath) throws(LowLevelError) -> UnsafeSystemHandle {
        return try open(at: path, openOptions: .init(flags: [.posix.directory, .windows.backupSemantics]))
    }

}



extension UnsafeSystemHandle {

    package func reOpenForDir() throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try self.unownedHandle().reOpenForDir()
    }

}



extension UnsafeUnownedSystemHandle {

    package func reOpenForDir() throws(LowLevelError) -> sending UnsafeSystemHandle {

        #if canImport(WinSDK)

        return try reOpen(
            withAccess: [.listDirectory, .readAttributes, .synchronize],
            openOptions: [.directoryFile, .synchronousIONonAlert, .openForBackupIntent]
        )

        #else

        return try UnsafeSystemHandle.posixOpen(at: ".", relativeTo: self, access: .readOnly, flags: .directory)

        #endif

    }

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
