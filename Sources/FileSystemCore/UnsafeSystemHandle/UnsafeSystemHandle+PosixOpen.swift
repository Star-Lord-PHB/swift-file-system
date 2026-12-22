import SystemPackage
import PlatformCLib



#if !canImport(WinSDK)
extension UnsafeSystemHandle {

    /// The access mode of an `open` call on POSIX platforms.
    ///
    /// It is `O_RDONLY`, `O_WRONLY` or `O_RDWR`, or another access mode that the platform has, such as `O_EXEC` or
    /// `O_PATH`. An open takes exactly one access mode, so this type isn't an option set. The other flags of an open
    /// are ``PosixOpenFlags``.
    ///
    /// The presets are the native values of the current platform. A preset that the platform doesn't have, such as
    /// `executeOnly` on Linux, isn't available there.
    ///
    /// It is available only on POSIX platforms.
    ///
    /// - Warning: This type doesn't check whether the access mode is valid. This matters for a value from
    ///   ``init(rawValue:)``. Use such a value only if you understand what it does on each platform you support.
    ///
    /// - Seealso: [open, openat][posix-open]
    ///
    /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
    public struct PosixAccessMode: Sendable, RawRepresentable, Hashable {

        /// The native access mode.
        public let rawValue: CInt

        /// Creates an access mode from native flags.
        ///
        /// - Parameter rawValue: The native flags. Flags that aren't part of the access mode are dropped. These are
        ///   all the flags except `O_RDONLY`, `O_WRONLY`, `O_RDWR`, and `O_EXEC` or `O_PATH` on the platforms that
        ///   have them.
        ///
        /// The flags that it keeps aren't checked. On Apple platforms, `O_SEARCH` keeps only its `O_EXEC` bit. Give its
        /// `O_DIRECTORY` bit through ``PosixOpenFlags/directory``.
        public init(rawValue: CInt) {
            self.rawValue = rawValue & Self.coveredFlags
        }

        /// The native flags that this type covers on the current platform.
        package static var coveredFlags: CInt {
            #if os(Linux) || os(Android)
            O_ACCMODE | O_PATH
            #elseif os(FreeBSD)
            O_ACCMODE | O_PATH | O_EXEC
            #elseif canImport(Darwin)
            O_ACCMODE | O_EXEC
            #else
            O_ACCMODE
            #endif
        }

        /// Read access.
        ///
        /// Mapped to `O_RDONLY`.
        public static var readOnly: Self { .init(rawValue: O_RDONLY) }

        /// Write access.
        ///
        /// Mapped to `O_WRONLY`.
        public static var writeOnly: Self { .init(rawValue: O_WRONLY) }

        /// Read and write access.
        ///
        /// Mapped to `O_RDWR`.
        public static var readWrite: Self { .init(rawValue: O_RDWR) }

        #if canImport(Darwin) || os(FreeBSD)
        /// Access for executing a file or searching a directory.
        ///
        /// Mapped to `O_EXEC`, on Apple platforms and FreeBSD only. On Apple platforms, together with
        /// ``PosixOpenFlags/directory`` it makes `O_SEARCH`. Opening a directory without ``PosixOpenFlags/directory``
        /// fails there.
        public static var executeOnly: Self { .init(rawValue: O_EXEC) }
        #endif

        #if os(Linux) || os(Android) || os(FreeBSD)
        /// Access for identifying the item rather than reading or writing it.
        ///
        /// Mapped to `O_PATH`, on Linux, Android and FreeBSD only.
        ///
        /// - Seealso: [open(2)][linux-open]
        ///
        /// [linux-open]: https://man7.org/linux/man-pages/man2/open.2.html
        public static var path: Self { .init(rawValue: O_PATH) }
        #endif

    }


    /// The flags of an `open` call on POSIX platforms, other than the access mode and `O_CLOEXEC`.
    ///
    /// The access mode is ``PosixAccessMode``. A member that only some platforms have, such as `symlink` on Apple
    /// platforms, isn't available on the others.
    ///
    /// It is available only on POSIX platforms.
    ///
    /// - Warning: This type doesn't check whether the flags are valid or safe. This matters most for flags that no
    ///   member names, added through ``init(rawValue:)``. Use such flags only if you understand what they do on each
    ///   platform you support.
    ///
    /// - Seealso: [open, openat][posix-open]
    ///
    /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
    public struct PosixOpenFlags: Sendable, OptionSet, Hashable {

        /// The native flags.
        public let rawValue: CInt

        /// Creates flags from native flags.
        ///
        /// - Parameter rawValue: The native flags. The flags of the access mode, which ``PosixAccessMode`` covers,
        ///   and `O_CLOEXEC` are dropped.
        ///
        /// The flags that it keeps aren't checked.
        public init(rawValue: CInt) {
            self.rawValue = rawValue & ~(PosixAccessMode.coveredFlags | O_CLOEXEC)
        }

        /// Creates a file if there is none.
        ///
        /// Mapped to `O_CREAT`.
        public static var create: Self { .init(rawValue: O_CREAT) }

        /// With ``create``, fails the open if the item already exists.
        ///
        /// Mapped to `O_EXCL`.
        public static var exclusiveCreate: Self { .init(rawValue: O_EXCL) }

        /// Truncates an existing file to zero length.
        ///
        /// Mapped to `O_TRUNC`. With ``PosixAccessMode/readOnly`` it still truncates the file on Apple platforms and
        /// Linux, although POSIX leaves the result undefined.
        public static var truncate: Self { .init(rawValue: O_TRUNC) }

        /// Writes go to the end of the file.
        ///
        /// Mapped to `O_APPEND`. On Linux and Android a write at a given offset (`pwrite`) also goes to the end. On
        /// Apple platforms it goes to that offset.
        public static var append: Self { .init(rawValue: O_APPEND) }

        /// Opens the item in non-blocking mode.
        ///
        /// Mapped to `O_NONBLOCK`.
        public static var nonBlocking: Self { .init(rawValue: O_NONBLOCK) }

        /// Fails the open if the final path component is a symbolic link.
        ///
        /// Mapped to `O_NOFOLLOW`. On Linux and Android, with the `path` access mode it opens the link itself instead.
        public static var noFollow: Self { .init(rawValue: O_NOFOLLOW) }

        /// Fails the open if the item isn't a directory.
        ///
        /// Mapped to `O_DIRECTORY`. Don't use it with ``create``. Depending on the platform and kernel version, the
        /// open then fails or creates a regular file.
        public static var directory: Self { .init(rawValue: O_DIRECTORY) }

        /// Keeps an opened terminal from becoming the controlling terminal of the process.
        ///
        /// Mapped to `O_NOCTTY`.
        public static var noCtty: Self { .init(rawValue: O_NOCTTY) }

        /// Makes each write complete only after the data and the metadata of the file reach the storage device.
        ///
        /// Mapped to `O_SYNC`.
        public static var sync: Self { .init(rawValue: O_SYNC) }

        /// Makes each write complete only after the data, and the metadata needed to read it back, reach the
        /// storage device.
        ///
        /// Mapped to `O_DSYNC`.
        public static var dataSync: Self { .init(rawValue: O_DSYNC) }

        #if canImport(Darwin)
        /// Opens a symbolic link at the final path component itself.
        ///
        /// Mapped to `O_SYMLINK`, on Apple platforms only. The link opens with any access mode except
        /// ``PosixAccessMode/executeOnly``. The data of the link can't be read or written through the handle. With
        /// ``noFollow``, the open fails on a link.
        public static var symlink: Self { .init(rawValue: O_SYMLINK) }

        /// Opens the item for monitoring its changes, such as with `kqueue`.
        ///
        /// Mapped to `O_EVTONLY`, on Apple platforms only. The handle still has the access of its access mode.
        public static var eventOnly: Self { .init(rawValue: O_EVTONLY) }
        #endif

    }


    /// Opens a handle to the item at a path with `open`.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - access: The access mode of the open.
    ///   - flags: The other flags of the open. The default is none.
    ///   - closeOnExec: Whether to add `O_CLOEXEC`, which closes the handle when the process runs a new program.
    ///     The default is `true`.
    ///   - creationPermissions: The permissions of a file that the open creates. The default is `0o644`
    ///     (`rw-r--r--`).
    ///
    /// - Returns: The opened handle.
    ///
    /// The flags of the open are `access` and `flags`, plus `O_CLOEXEC` when `closeOnExec` is `true`. The flags and
    /// the permissions are passed to `open` as they are, and nothing else is added.
    ///
    /// An open that a signal interrupts with `EINTR` isn't retried.
    ///
    /// It is available only on POSIX platforms.
    ///
    /// - Seealso: [open, openat][posix-open]
    ///
    /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
    public static func posixOpen(
        at path: FilePath,
        access: PosixAccessMode,
        flags: PosixOpenFlags = [],
        closeOnExec: Bool = true,
        creationPermissions: FilePermissions = [.ownerReadWrite, .groupRead, .otherRead]
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        let openFlags = oflag(access: access, flags: flags, closeOnExec: closeOnExec)
        let handle = path.withPlatformString { cStr in
            PlatformCLib.open(cStr, openFlags, creationPermissions.rawValue)
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

    }


    /// Opens a handle to the item at a path relative to a directory with `openat`.
    ///
    /// - Parameters:
    ///   - path: The path of the item. A relative path starts from `directory`. An absolute path ignores
    ///     `directory`.
    ///   - directory: The directory that a relative path starts from.
    ///   - access: The access mode of the open.
    ///   - flags: The other flags of the open. The default is none.
    ///   - closeOnExec: Whether to add `O_CLOEXEC`, which closes the handle when the process runs a new program.
    ///     The default is `true`.
    ///   - creationPermissions: The permissions of a file that the open creates. The default is `0o644`
    ///     (`rw-r--r--`).
    ///
    /// - Returns: The opened handle. It doesn't depend on `directory`. Closing `directory` leaves the handle open.
    ///
    /// The path isn't kept inside `directory`. Components such as `..` and symbolic links can lead it to an item
    /// outside the directory.
    ///
    /// The flags of the open are `access` and `flags`, plus `O_CLOEXEC` when `closeOnExec` is `true`. The flags and
    /// the permissions are passed to `openat` as they are, and nothing else is added.
    ///
    /// An open that a signal interrupts with `EINTR` isn't retried.
    ///
    /// It is available only on POSIX platforms.
    ///
    /// - Seealso: [open, openat][posix-open]
    ///
    /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
    public static func posixOpen(
        at path: FilePath,
        relativeTo directory: borrowing UnsafeSystemHandle,
        access: PosixAccessMode,
        flags: PosixOpenFlags = [],
        closeOnExec: Bool = true,
        creationPermissions: FilePermissions = [.ownerReadWrite, .groupRead, .otherRead]
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {
        return try posixOpen(
            at: path,
            relativeTo: directory.unownedHandle(),
            access: access,
            flags: flags,
            closeOnExec: closeOnExec,
            creationPermissions: creationPermissions
        )
    }


    /// Opens a handle to the item at a path with `openat`, relative to `directory` if it isn't `nil`.
    ///
    /// Without a directory, a relative path starts from the current directory, as with `open`. With one, it opens
    /// the item as the public overload that takes a borrowed directory does.
    package static func posixOpen(
        at path: FilePath,
        relativeTo directory: UnsafeUnownedSystemHandle?,
        access: PosixAccessMode,
        flags: PosixOpenFlags = [],
        closeOnExec: Bool = true,
        creationPermissions: FilePermissions = [.ownerReadWrite, .groupRead, .otherRead]
    ) throws(LowLevelError) -> sending UnsafeSystemHandle {

        let openFlags = oflag(access: access, flags: flags, closeOnExec: closeOnExec)
        let directoryRawHandle = directory?.unsafeRawHandle ?? AT_FDCWD
        let handle = path.withPlatformString { cStr in
            openat(directoryRawHandle, cStr, openFlags, creationPermissions.rawValue)
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

    }


    /// The flags argument of `open` and `openat`: the access mode and the flags, plus `O_CLOEXEC` when `closeOnExec` is
    /// `true`.
    static func oflag(access: PosixAccessMode, flags: PosixOpenFlags, closeOnExec: Bool) -> CInt {
        return access.rawValue | flags.rawValue | (closeOnExec ? O_CLOEXEC : 0)
    }

}
#endif
