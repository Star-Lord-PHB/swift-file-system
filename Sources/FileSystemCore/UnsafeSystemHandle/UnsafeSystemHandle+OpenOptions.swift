import SystemPackage
import PlatformCLib



extension UnsafeSystemHandle {

    /// Options for opening a file handle.
    ///
    /// Each option sets part of the native arguments of the open:
    /// - ``access`` sets what the handle can do with the item.
    /// - ``creation`` sets whether the open creates a file, and whether it truncates an existing one.
    /// - ``flags`` holds the other native flags.
    /// - ``closeOnExec`` sets whether programs that the process starts get the handle.
    /// - ``windowsShareMode`` sets what other opens of the item can do while the handle is open on Windows.
    ///
    /// On POSIX platforms the options make up the flags of `open` (``openFlags``). On Windows they make up the
    /// arguments of `CreateFileW` (`desiredAccess`, `creationDisposition`, `flagsAndAttributes`, `securityAttributes`
    /// and the share mode).
    ///
    /// Each option keeps only the native bits it covers, and drops the others. For example, `O_CREAT` given to
    /// ``PlatformOpenFlags`` is dropped, because ``Creation`` covers it.
    ///
    /// Option values for another platform are 0 on the current one. Options for several platforms can therefore be
    /// written together. For example, the flags `[.posix.directory, .windows.backupSemantics]` are `O_DIRECTORY` on
    /// POSIX platforms and `FILE_FLAG_BACKUP_SEMANTICS` on Windows.
    ///
    /// This type has not yet been built or tested on FreeBSD and OpenBSD.
    ///
    /// - Warning: This type doesn't check whether the options are valid or safe. This matters most for native
    ///   values that no member names, such as flags added through ``PlatformOpenFlags/init(rawValue:)`` or an access
    ///   mode added through ``PosixAccess/init(rawValue:)``. Use such a value only if you understand what it does on
    ///   each platform you support.
    ///
    /// - Seealso: [open, openat][posix-open]
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public struct OpenOptions: Sendable, Hashable {

        /// The access of an open on POSIX platforms.
        ///
        /// It covers the access mode (`O_RDONLY`, `O_WRONLY` or `O_RDWR`), `O_APPEND`, and the `O_PATH` or `O_EXEC`
        /// flag that ``path`` and ``executeOnly`` use on platforms that have them. On Windows it covers nothing, and
        /// every value is 0.
        ///
        /// - Seealso: ``PlatformAccess``
        /// - Seealso: [open, openat][posix-open]
        ///
        /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
        public struct PosixAccess: Sendable, RawRepresentable, Hashable {

            /// The native flags.
            public let rawValue: Int32

            /// Creates an access from native flags.
            ///
            /// - Parameter rawValue: The native flags. Flags that this type doesn't cover are dropped.
            ///
            /// The flags that it keeps aren't checked.
            public init(rawValue: Int32) {
                self.rawValue = rawValue & Self.coveredFlags
            }

            /// The native flags that this type covers on the current platform.
            package static var coveredFlags: Int32 {
                #if canImport(WinSDK)
                0
                #elseif os(Linux) || os(Android)
                O_ACCMODE | O_APPEND | O_PATH
                #elseif os(FreeBSD)
                O_ACCMODE | O_APPEND | O_PATH | O_EXEC
                #elseif canImport(Darwin)
                O_ACCMODE | O_APPEND | O_EXEC
                #else
                O_ACCMODE | O_APPEND
                #endif
            }

            /// Whether writes go to the end of the file.
            ///
            /// Mapped to `O_APPEND`. It has an effect only with write access. On Linux and Android a write at a given
            /// offset (`pwrite`) also goes to the end. On Apple platforms it goes to that offset.
            ///
            /// On Windows it is always `false`, and setting it has no effect.
            public var append: Bool {
                get {
                    #if canImport(WinSDK)
                    false
                    #else
                    self.rawValue & O_APPEND != 0
                    #endif
                }
                set {
                    #if !canImport(WinSDK)
                    if newValue {
                        self = .init(rawValue: self.rawValue | O_APPEND)
                    } else {
                        self = .init(rawValue: self.rawValue & (~O_APPEND))
                    }
                    #endif
                }
            }

            /// Read access.
            ///
            /// Mapped to `O_RDONLY`, and 0 on Windows.
            public static var readOnly: Self {
                #if canImport(WinSDK)
                .init(rawValue: 0)
                #else
                .init(rawValue: O_RDONLY)
                #endif
            }

            /// Write access.
            ///
            /// Mapped to `O_WRONLY`, and 0 on Windows.
            public static var writeOnly: Self {
                #if canImport(WinSDK)
                .init(rawValue: 0)
                #else
                .init(rawValue: O_WRONLY)
                #endif
            }

            /// Read and write access.
            ///
            /// Mapped to `O_RDWR`, and 0 on Windows.
            public static var readWrite: Self {
                #if canImport(WinSDK)
                .init(rawValue: 0)
                #else
                .init(rawValue: O_RDWR)
                #endif
            }

            /// Write access where writes go to the end of the file.
            ///
            /// Mapped to `O_WRONLY | O_APPEND`, and 0 on Windows. On Linux and Android a write at a given offset
            /// (`pwrite`) also goes to the end. On Apple platforms it goes to that offset.
            public static var appendOnly: Self {
                #if canImport(WinSDK)
                .init(rawValue: 0)
                #else
                .init(rawValue: O_WRONLY | O_APPEND)
                #endif
            }

            /// Access for identifying the item rather than reading or writing it.
            ///
            /// Mapped to `O_PATH` on Linux, Android and FreeBSD. On Linux and Android, such an open needs no
            /// permission on the item and doesn't block on a FIFO. It also ignores ``Creation`` and the other flags
            /// there, except ``PlatformOpenFlags/Posix/directory``, ``PlatformOpenFlags/Posix/noFollow`` and
            /// ``PlatformOpenFlags/symlinkItself``.
            ///
            /// It is `O_RDONLY` on other POSIX platforms, and 0 on Windows. On Apple platforms that is a real read
            /// open. It needs read permission and applies ``Creation``. It can also block on a FIFO, unless
            /// ``PlatformOpenFlags/Posix/nonBlocking`` is set.
            public static var path: Self {
                #if canImport(WinSDK)
                .init(rawValue: 0)
                #elseif os(Linux) || os(Android) || os(FreeBSD)
                .init(rawValue: O_PATH)
                #else
                .init(rawValue: O_RDONLY)
                #endif
            }

            /// Access for executing a file or searching a directory.
            ///
            /// Mapped to `O_EXEC` on Apple platforms and FreeBSD. On Apple platforms it checks execute permission
            /// (search permission for a directory) when opening. A directory there also needs
            /// ``PlatformOpenFlags/Posix/directory``. Without it, opening a directory fails.
            ///
            /// Mapped to `O_PATH` on Linux and Android. Such a handle can be passed to `fexecve`. It checks permission
            /// only when the handle is used. The notes on ``path`` apply to it.
            ///
            /// It is `O_RDONLY` on other POSIX platforms, and 0 on Windows.
            public static var executeOnly: Self {
                #if canImport(WinSDK)
                .init(rawValue: 0)
                #elseif canImport(Darwin) || os(FreeBSD)
                .init(rawValue: O_EXEC)
                #elseif os(Linux) || os(Android)
                .init(rawValue: O_PATH)
                #else
                .init(rawValue: O_RDONLY)
                #endif
            }

        }


        /// The access of an open on each platform.
        ///
        /// It holds only the value for the current platform. The presets, such as ``readOnly``, have a value for
        /// every platform. To give both values yourself, use ``init(posix:windows:)``. For a single platform, use
        /// ``posix(_:)`` or `windows(_:)`, each of which is available only on its own platform.
        ///
        /// On Windows, `CreateFileW` adds `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE` to the access of every open. The
        /// handle always has them, and the open fails with access denied if the caller can't get them.
        ///
        /// - Seealso: ``PosixAccess``
        /// - Seealso: [open, openat][posix-open]
        /// - Seealso: [CreateFileW function][createfilew]
        ///
        /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
        /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
        public struct PlatformAccess: Sendable, Hashable {

            #if canImport(WinSDK)
            /// The type of the native access on the current platform.
            public typealias RawValue = WindowsAccessMask.RawValue
            #else
            /// The type of the native access on the current platform.
            public typealias RawValue = PosixAccess.RawValue
            #endif

            #if canImport(WinSDK)
            private var value: WindowsAccessMask
            #else
            private var value: PosixAccess
            #endif

            /// The access on POSIX platforms.
            ///
            /// On Windows, reading it gives an access of 0, and setting it has no effect.
            public var posix: PosixAccess {
                get {
                    #if canImport(WinSDK)
                    .path
                    #else
                    value
                    #endif
                }
                set {
                    #if !canImport(WinSDK)
                    value = newValue
                    #endif
                }
            }

            /// The access on Windows.
            ///
            /// On other platforms, reading it gives an empty mask, and setting it has no effect.
            public var windows: WindowsAccessMask {
                get {
                    #if canImport(WinSDK)
                    value
                    #else
                    []
                    #endif
                }
                set {
                    #if canImport(WinSDK)
                    value = newValue
                    #endif
                }
            }

            /// The native access on the current platform.
            public var rawValue: RawValue {
                value.rawValue
            }

            /// Creates an access with a value for each platform.
            ///
            /// - Parameters:
            ///   - posix: The access on POSIX platforms.
            ///   - windows: The access on Windows.
            public init(posix: PosixAccess, windows: WindowsAccessMask) {
                #if canImport(WinSDK)
                self.value = windows
                #else
                self.value = posix
                #endif
            }

            #if canImport(WinSDK)
            @available(*, unavailable, message: "Not available on Windows")
            public static func posix(_ access: PosixAccess) -> Self { fatalError() }
            /// Creates an access for Windows.
            ///
            /// - Parameter access: The access on Windows.
            ///
            /// It is available only on Windows.
            public static func windows(_ access: WindowsAccessMask) -> Self { .init(posix: .path, windows: access) }
            #else
            /// Creates an access for POSIX platforms.
            ///
            /// - Parameter access: The access on POSIX platforms.
            ///
            /// It is available only on POSIX platforms.
            public static func posix(_ access: PosixAccess) -> Self { .init(posix: access, windows: []) }
            @available(*, unavailable, message: "Not available on POSIX")
            public static func windows(_ access: WindowsAccessMask) -> Self { fatalError() }
            #endif

            /// Read access.
            ///
            /// It is `O_RDONLY` on POSIX platforms and `GENERIC_READ` on Windows.
            public static let readOnly: Self = .init(posix: .readOnly, windows: .genericRead)
            /// Write access.
            ///
            /// It is `O_WRONLY` on POSIX platforms and `GENERIC_WRITE` on Windows.
            public static let writeOnly: Self = .init(posix: .writeOnly, windows: .genericWrite)
            /// Read and write access.
            ///
            /// It is `O_RDWR` on POSIX platforms and `GENERIC_READ | GENERIC_WRITE` on Windows.
            public static let readWrite: Self = .init(posix: .readWrite, windows: [.genericRead, .genericWrite])
            /// Write access where writes go to the end of the file.
            ///
            /// On POSIX platforms it is ``PosixAccess/appendOnly`` (`O_WRONLY | O_APPEND`). On Apple platforms a write
            /// at a given offset (`pwrite`) goes to that offset.
            ///
            /// On Windows it is the write access of `GENERIC_WRITE` without `FILE_WRITE_DATA`. For local files, Windows
            /// then writes at the end of the file every time, even when a write gives an offset. The handle also can't
            /// set the size of the file.
            public static let appendOnly: Self = .init(posix: .appendOnly, windows: .mappedGenericWrite.subtracting(.writeData))
            /// As little access as the platform allows.
            ///
            /// It is ``PosixAccess/path`` on POSIX platforms, and the notes on it apply. On Apple platforms that is a
            /// read open, which needs read permission.
            ///
            /// On Windows it asks for no access. The handle then has only the access that `CreateFileW` adds, such as
            /// `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE`. The open doesn't need permission to read the data of the item.
            public static let minimal: Self = .init(posix: .path, windows: [])

        }


        /// Whether an open creates a file, and whether it truncates an existing one.
        ///
        /// | Creation | POSIX flags | Windows disposition |
        /// | -- | -- | -- |
        /// | `never()` | none | `OPEN_EXISTING` |
        /// | `never(truncate: true)` | `O_TRUNC` | `TRUNCATE_EXISTING` |
        /// | `createIfMissing()` | `O_CREAT` | `OPEN_ALWAYS` |
        /// | `createIfMissing(truncate: true)` | `O_CREAT \| O_TRUNC` | `CREATE_ALWAYS` |
        /// | `assertMissing` | `O_CREAT \| O_EXCL` | `CREATE_NEW` |
        ///
        /// Truncating needs write permission on the file. It doesn't change the access of the handle. Use it with
        /// ``PlatformAccess/writeOnly`` or ``PlatformAccess/readWrite``. With other access, the result depends on
        /// the platform.
        ///
        /// On Windows the two ways of truncating differ. `never(truncate: true)` only empties the data of the file.
        /// `createIfMissing(truncate: true)` overwrites the file, even with read access. When the path names the
        /// file itself rather than one of its alternate data streams, it also removes the alternate data streams
        /// and extended attributes of the file. It then also fails with access denied on a hidden or system file,
        /// unless ``flags`` has the same attributes (``PlatformOpenFlags/Windows/attributeHidden`` or
        /// ``PlatformOpenFlags/Windows/attributeSystem``).
        ///
        /// `CreateFileW` itself accepts `CREATE_ALWAYS` with ``PlatformOpenFlags/symlinkItself``, although its
        /// documentation says they can't be used together. It then overwrites a file symbolic link itself, which
        /// becomes an empty file. The open functions of ``UnsafeSystemHandle`` therefore fail with
        /// ``PlatformErrorKind/unsupported`` for `createIfMissing(truncate: true)` with
        /// ``PlatformOpenFlags/symlinkItself`` on Windows.
        ///
        /// On Linux and Android, the `O_PATH` access of ``PosixAccess/path`` and ``PosixAccess/executeOnly`` ignores
        /// the creation. The open then never creates or truncates a file.
        ///
        /// - Seealso: ``FileHandleOpenOptions/Writing/Creation``
        /// - Seealso: [open, openat][posix-open]
        /// - Seealso: [CreateFileW function][createfilew]
        ///
        /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
        /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
        public enum Creation: Sendable, Hashable {

            /// Opens an existing item, and fails if there is none.
            ///
            /// - Parameter truncate: Whether to truncate an existing file to zero length.
            case never(truncate: Bool = false)
            /// Opens the item, and creates a file if there is none.
            ///
            /// - Parameter truncate: Whether to truncate an existing file to zero length.
            ///
            /// On Windows, truncating overwrites the file, as ``Creation`` describes. On Linux and Android, the open
            /// fails if the item is a directory.
            ///
            /// If the path is a symbolic link whose target is missing, the link is followed and the target is created.
            /// ``PlatformOpenFlags/symlinkItself`` prevents this, and so does ``PlatformOpenFlags/Posix/noFollow`` on
            /// POSIX platforms.
            ///
            /// On Linux and Android, the `O_PATH` access of ``PosixAccess/path`` and ``PosixAccess/executeOnly``
            /// ignores it. The open then doesn't create or truncate a file, and doesn't fail on a directory.
            case createIfMissing(truncate: Bool = false)
            /// Creates a file, and fails if an item already exists at the path.
            ///
            /// On POSIX platforms it also fails if the path is a symbolic link, even one whose target is missing. On
            /// Windows such a link is followed and its target is created, unless ``PlatformOpenFlags/symlinkItself``
            /// is set.
            ///
            /// On Linux and Android, the `O_PATH` access of ``PosixAccess/path`` and ``PosixAccess/executeOnly``
            /// ignores it. The open then doesn't create a file, and doesn't fail on an existing item.
            case assertMissing

            /// Creates the option for a ``FileHandleOpenOptions/Writing/Creation`` value.
            ///
            /// - Parameters:
            ///   - createFile: Whether the open creates a file.
            ///   - truncate: Whether the open truncates an existing file. It is ignored for
            ///     ``FileHandleOpenOptions/Writing/Creation/assertMissing``.
            public init(_ createFile: FileHandleOpenOptions.Writing.Creation, truncate: Bool = false) {
                self = switch createFile {
                    case .never:            .never(truncate: truncate)
                    case .createIfMissing:  .createIfMissing(truncate: truncate)
                    case .assertMissing:    .assertMissing
                }
            }

            /// Whether the open truncates an existing file to zero length.
            ///
            /// It is always `false` for ``assertMissing``, where setting it has no effect.
            public var truncate: Bool {
                get {
                    switch self {
                        case .never(let truncate):              truncate
                        case .createIfMissing(let truncate):    truncate
                        case .assertMissing:                    false
                    }
                }
                set {
                    switch self {
                        case .never:            self = .never(truncate: newValue)
                        case .createIfMissing:  self = .createIfMissing(truncate: newValue)
                        case .assertMissing:    break
                    }
                }
            }

            #if canImport(WinSDK)

            /// The `dwCreationDisposition` argument of `CreateFileW` for this option.
            package var win32Disposition: DWORD {
                switch self {
                    case .never(truncate: false):           DWORD(OPEN_EXISTING)
                    case .never(truncate: true):            DWORD(TRUNCATE_EXISTING)
                    case .createIfMissing(truncate: false): DWORD(OPEN_ALWAYS)
                    case .createIfMissing(truncate: true):  DWORD(CREATE_ALWAYS)
                    case .assertMissing:                    DWORD(CREATE_NEW)
                }
            }

            #else

            /// The flags of `open` for this option.
            package var posixFlags: Int32 {
                switch self {
                    case .never(truncate: false):           0
                    case .never(truncate: true):            O_TRUNC
                    case .createIfMissing(truncate: false): O_CREAT
                    case .createIfMissing(truncate: true):  O_CREAT | O_TRUNC
                    case .assertMissing:                    O_CREAT | O_EXCL
                }
            }

            #endif

        }


        /// The other native flags of an open.
        ///
        /// On POSIX platforms these are the flags of `open` that ``PosixAccess``, ``Creation`` and ``closeOnExec``
        /// don't cover. Flags they cover are dropped.
        ///
        /// On Windows these are the `dwFlagsAndAttributes` argument of `CreateFileW`. Every bit is kept. They hold the
        /// `FILE_FLAG_*` flags and the `FILE_ATTRIBUTE_*` attributes. The attributes apply only when the open creates
        /// or overwrites a file.
        ///
        /// The members under ``posix``, ``windows`` and ``darwin`` are 0 on other platforms. Because such a member is
        /// 0, `contains(_:)` is always `true` for it there.
        ///
        /// - Seealso: [open, openat][posix-open]
        /// - Seealso: [CreateFileW function][createfilew]
        ///
        /// [posix-open]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html
        /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
        public struct PlatformOpenFlags: Sendable, OptionSet, Hashable {

            #if canImport(WinSDK)
            /// The type of the native flags on the current platform.
            public typealias RawValue = DWORD
            #else
            /// The type of the native flags on the current platform.
            public typealias RawValue = Int32
            #endif

            /// The native flags.
            public let rawValue: RawValue

            /// Creates flags from native flags.
            ///
            /// - Parameter rawValue: The native flags. On POSIX platforms, flags that ``PosixAccess``, ``Creation``
            ///   and ``closeOnExec`` cover are dropped.
            ///
            /// The flags that it keeps aren't checked.
            public init(rawValue: RawValue) {
                #if canImport(WinSDK)
                let mask = ~0 as DWORD
                #else
                let mask = ~(PosixAccess.coveredFlags | O_CREAT | O_EXCL | O_TRUNC | O_CLOEXEC)
                #endif
                self.rawValue = rawValue & mask
            }

            /// Opens a symbolic link at the final path component itself, instead of the item it points to.
            ///
            /// Links earlier in the path are still followed. On POSIX platforms, an item that isn't a link opens as
            /// usual. The flag and what it opens differ by platform:
            /// - On Windows it is `FILE_FLAG_OPEN_REPARSE_POINT`. It opens any reparse point itself, including a
            ///   junction. A directory link also needs ``PlatformOpenFlags/Windows/backupSemantics``.
            /// - On Apple platforms it is `O_SYMLINK`. The link opens with any access except
            ///   ``PosixAccess/executeOnly``, but its data can't be read or written through the handle.
            /// - On Linux and Android it is `O_NOFOLLOW`. The link opens only with the `O_PATH` access of
            ///   ``PosixAccess/path`` or ``PosixAccess/executeOnly``, and the open fails with other access.
            /// - Elsewhere it is `O_NOFOLLOW`.
            ///
            /// ``PlatformAccess/minimal`` can open a link itself on Apple platforms, Linux, Android and Windows.
            ///
            /// - Seealso: ``PlatformOpenFlags/Posix/noFollow``
            public static var symlinkItself: PlatformOpenFlags {
                #if canImport(WinSDK)
                .init(rawValue: DWORD(FILE_FLAG_OPEN_REPARSE_POINT))
                #elseif canImport(Darwin)
                .init(rawValue: O_SYMLINK)
                #else
                .init(rawValue: O_NOFOLLOW)
                #endif
            }

            /// The flags and attributes for Windows, as in `.windows.backupSemantics`.
            public static var windows: Windows.Type { Windows.self }
            /// The flags for POSIX platforms, as in `.posix.directory`.
            public static var posix: Posix.Type { Posix.self }
            /// The flags for Apple platforms, as in `.darwin.symlink`.
            public static var darwin: Darwin.Type { Darwin.self }

            /// Flags for POSIX platforms, which are 0 on Windows.
            public enum Posix {
                /// Doesn't follow a symbolic link at the final path component.
                ///
                /// Mapped to `O_NOFOLLOW`, and 0 on Windows. A symbolic link at the final path component fails the
                /// open. On Linux and Android, the `O_PATH` access of ``PosixAccess/path`` and
                /// ``PosixAccess/executeOnly`` opens the link itself instead.
                ///
                /// - Seealso: ``PlatformOpenFlags/symlinkItself``
                public static var noFollow: PlatformOpenFlags {
                    #if !canImport(WinSDK)
                    .init(rawValue: O_NOFOLLOW)
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Opens the file in non-blocking mode.
                ///
                /// Mapped to `O_NONBLOCK`, and 0 on Windows.
                public static var nonBlocking: PlatformOpenFlags {
                    #if !canImport(WinSDK)
                    .init(rawValue: O_NONBLOCK)
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Keeps an opened terminal from becoming the controlling terminal of the process.
                ///
                /// Mapped to `O_NOCTTY`, and 0 on Windows.
                public static var noCtty: PlatformOpenFlags {
                    #if !canImport(WinSDK)
                    .init(rawValue: O_NOCTTY)
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Fails the open if the item isn't a directory.
                ///
                /// Mapped to `O_DIRECTORY`, and 0 on Windows. Don't use it with a ``Creation`` that creates a file.
                /// Depending on the platform and kernel version, the open then fails or creates a regular file.
                public static var directory: PlatformOpenFlags {
                    #if !canImport(WinSDK)
                    .init(rawValue: O_DIRECTORY)
                    #else
                    .init(rawValue: 0)
                    #endif
                }
            }

            /// Flags for Apple platforms, which are 0 on other platforms.
            public enum Darwin {
                /// Opens a symbolic link at the final path component itself.
                ///
                /// Mapped to `O_SYMLINK`, and 0 on other platforms. It is the flag that
                /// ``PlatformOpenFlags/symlinkItself`` uses on Apple platforms.
                public static var symlink: PlatformOpenFlags {
                    #if canImport(Darwin)
                    .init(rawValue: O_SYMLINK)
                    #else
                    .init(rawValue: 0)
                    #endif
                }
            }

            /// Flags and attributes for Windows, which are 0 on other platforms.
            public enum Windows {
                /// Opens a reparse point at the final path component itself.
                ///
                /// Mapped to `FILE_FLAG_OPEN_REPARSE_POINT`, and 0 on other platforms. It is the flag that
                /// ``PlatformOpenFlags/symlinkItself`` uses on Windows.
                public static var openReparsePoint: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_FLAG_OPEN_REPARSE_POINT))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Opens the file for overlapped I/O.
                ///
                /// Mapped to `FILE_FLAG_OVERLAPPED`, and 0 on other platforms.
                ///
                /// - Warning: Don't use synchronous reads or writes on a handle opened with this flag. Use only
                ///   overlapped I/O on it.
                public static var overlappedIO: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_FLAG_OVERLAPPED))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Opens the item with backup semantics, which opening a directory needs.
                ///
                /// Mapped to `FILE_FLAG_BACKUP_SEMANTICS`, and 0 on other platforms. If the process has enabled its
                /// backup and restore privileges, it also skips the security checks of the open.
                public static var backupSemantics: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_FLAG_BACKUP_SEMANTICS))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Deletes the item after all of its handles are closed.
                ///
                /// Mapped to `FILE_FLAG_DELETE_ON_CLOSE`, and 0 on other platforms. `CreateFileW` then adds `DELETE`
                /// to the access. The handle has it, and the open fails with access denied if the caller can't get it.
                /// The open also fails with access denied on a read-only file, and when it creates the file with
                /// ``attributeReadOnly``.
                ///
                /// A directory that isn't empty when the handle of the open is closed stays, and no error is reported.
                public static var deleteOnClose: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_FLAG_DELETE_ON_CLOSE))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Makes the file read-only when the open creates or overwrites it.
                ///
                /// Mapped to `FILE_ATTRIBUTE_READONLY`, and 0 on other platforms. The handle of the open can still
                /// write to the file.
                public static var attributeReadOnly: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_ATTRIBUTE_READONLY))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Makes the file hidden when the open creates or overwrites it.
                ///
                /// Mapped to `FILE_ATTRIBUTE_HIDDEN`, and 0 on other platforms. Overwriting an existing hidden file
                /// needs it, as ``Creation`` describes.
                public static var attributeHidden: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_ATTRIBUTE_HIDDEN))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Makes the file a system file when the open creates or overwrites it.
                ///
                /// Mapped to `FILE_ATTRIBUTE_SYSTEM`, and 0 on other platforms. Overwriting an existing system file
                /// needs it, as ``Creation`` describes.
                public static var attributeSystem: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_ATTRIBUTE_SYSTEM))
                    #else
                    .init(rawValue: 0)
                    #endif
                }

                /// Marks the file as temporary when the open creates or overwrites it.
                ///
                /// Mapped to `FILE_ATTRIBUTE_TEMPORARY`, and 0 on other platforms.
                public static var attributeTemporary: PlatformOpenFlags {
                    #if canImport(WinSDK)
                    .init(rawValue: DWORD(FILE_ATTRIBUTE_TEMPORARY))
                    #else
                    .init(rawValue: 0)
                    #endif
                }
            }

        }


        /// What other opens of the item can do while the handle is open on Windows.
        ///
        /// It is the `dwShareMode` argument of `CreateFileW`. Every member is 0 on other platforms, where the share
        /// mode has no effect. Because the members are 0 there, `contains(_:)` is always `true` for them.
        ///
        /// - Seealso: [CreateFileW function][createfilew]
        ///
        /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
        public struct WindowsShareMode: OptionSet, Sendable, Hashable {

            #if canImport(WinSDK)
            /// The type of the native share mode on the current platform.
            public typealias RawValue = DWORD
            #else
            /// The type of the native share mode on the current platform.
            public typealias RawValue = CInt
            #endif

            /// The native share mode.
            public var rawValue: RawValue
            /// Creates a share mode from native flags.
            ///
            /// - Parameter rawValue: The native share mode.
            public init(rawValue: RawValue) {
                self.rawValue = rawValue
            }

            /// Lets other opens read the file.
            ///
            /// Mapped to `FILE_SHARE_READ`, and 0 on other platforms.
            public static var read: WindowsShareMode {
                #if canImport(WinSDK)
                .init(rawValue: DWORD(FILE_SHARE_READ))
                #else
                .init(rawValue: 0)
                #endif
            }

            /// Lets other opens write to the file.
            ///
            /// Mapped to `FILE_SHARE_WRITE`, and 0 on other platforms.
            public static var write: WindowsShareMode {
                #if canImport(WinSDK)
                .init(rawValue: DWORD(FILE_SHARE_WRITE))
                #else
                .init(rawValue: 0)
                #endif
            }

            /// Lets other opens delete or rename the file.
            ///
            /// Mapped to `FILE_SHARE_DELETE`, and 0 on other platforms.
            public static var delete: WindowsShareMode {
                #if canImport(WinSDK)
                .init(rawValue: DWORD(FILE_SHARE_DELETE))
                #else
                .init(rawValue: 0)
                #endif
            }

        }


        /// The access of the open.
        ///
        /// The default is ``PlatformAccess/readOnly``.
        public var access: PlatformAccess
        /// Whether the open creates a file, and whether it truncates an existing one.
        ///
        /// By default it does neither.
        public var creation: Creation
        /// The other native flags of the open.
        ///
        /// The default is none.
        public var flags: PlatformOpenFlags
        /// Whether programs that the process starts are kept from getting the handle.
        ///
        /// On POSIX platforms, `true` adds `O_CLOEXEC`. The handle is then closed when the process runs a new program.
        /// With `false`, the new program gets the handle.
        ///
        /// On Windows, `true` makes the handle not inheritable. With `false`, child processes created to inherit
        /// handles get it.
        ///
        /// The default is `true`.
        public var closeOnExec: Bool
        /// The share mode of the open on Windows.
        ///
        /// The default lets other opens read, write, delete and rename the item. It has no effect on other platforms.
        public var windowsShareMode: WindowsShareMode

        /// Creates options for opening a file handle.
        ///
        /// - Parameters:
        ///   - access: The access of the open. The default is read access.
        ///   - creation: Whether the open creates a file, and whether it truncates an existing one. By default it
        ///     does neither.
        ///   - flags: The other native flags. The default is none.
        ///   - closeOnExec: Whether programs that the process starts are kept from getting the handle. The default
        ///     is `true`.
        ///   - windowsShareMode: The share mode on Windows. By default other opens can read, write, delete and rename
        ///     the item.
        public init(
            access: PlatformAccess = .readOnly,
            creation: Creation = .never(),
            flags: PlatformOpenFlags = [],
            closeOnExec: Bool = true,
            windowsShareMode: WindowsShareMode = [.read, .write, .delete]
        ) {
            self.access = access
            self.creation = creation
            self.flags = flags
            self.closeOnExec = closeOnExec
            self.windowsShareMode = windowsShareMode
        }

        #if canImport(WinSDK)

        /// The `dwDesiredAccess` argument of `CreateFileW`.
        ///
        /// It is the raw value of ``access``.
        public var desiredAccess: DWORD {
            access.rawValue
        }

        /// The `dwCreationDisposition` argument of `CreateFileW`, from ``creation``.
        ///
        /// For `never(truncate: true)` it is `TRUNCATE_EXISTING`. `CreateFileW` accepts it only when
        /// ``desiredAccess`` has the `GENERIC_WRITE` bit itself. Other access that can write, such as
        /// ``WindowsAccessMask/mappedGenericWrite`` or `MAXIMUM_ALLOWED`, doesn't count. ``desiredAccess`` doesn't
        /// add the bit. Of the presets of ``PlatformAccess``, only ``PlatformAccess/writeOnly`` and
        /// ``PlatformAccess/readWrite`` have it.
        ///
        /// - Seealso: [CreateFileW function][createfilew]
        ///
        /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
        public var creationDisposition: DWORD {
            creation.win32Disposition
        }

        /// The `dwFlagsAndAttributes` argument of `CreateFileW`.
        ///
        /// It is ``flags``, with `FILE_ATTRIBUTE_NORMAL` added when ``flags`` has no attribute.
        public var flagsAndAttributes: DWORD {
            // The attributes are the low 16 bits of the argument. The higher bits hold the `FILE_FLAG_*` flags and the
            // security quality of service, even where their values match those of attributes such as
            // `FILE_ATTRIBUTE_VIRTUAL`.
            let attributeBits = 0xFFFF as DWORD
            return if flags.rawValue & attributeBits == 0 {
                flags.rawValue | DWORD(bitPattern: FILE_ATTRIBUTE_NORMAL)
            } else {
                flags.rawValue
            }
        }

        /// The `lpSecurityAttributes` argument of `CreateFileW`.
        ///
        /// It has no security descriptor. The handle is inheritable when ``closeOnExec`` is `false`.
        public var securityAttributes: SECURITY_ATTRIBUTES {
            var attrs = SECURITY_ATTRIBUTES()
            attrs.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
            attrs.bInheritHandle = WindowsBool(!closeOnExec)
            attrs.lpSecurityDescriptor = nil
            return attrs
        }

        /// The access that the handle is expected to have.
        ///
        /// It is ``desiredAccess`` with each generic right replaced by the rights it maps to for files, plus the
        /// rights that `CreateFileW` adds. It adds `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE` to every open, and
        /// `DELETE` when ``flags`` has ``PlatformOpenFlags/Windows/deleteOnClose``. Other bits, such as
        /// `MAXIMUM_ALLOWED`, stay as they are.
        package var estimatedMappedWindowsAccess: WindowsAccessMask {
            var fileGenericMapping = GENERIC_MAPPING(
                GenericRead: FILE_GENERIC_READ,
                GenericWrite: FILE_GENERIC_WRITE,
                GenericExecute: FILE_GENERIC_EXECUTE,
                GenericAll: FILE_ALL_ACCESS
            )
            var mappedAccess = desiredAccess
            MapGenericMask(&mappedAccess, &fileGenericMapping)
            var access = WindowsAccessMask(rawValue: mappedAccess).union([.readAttributes, .synchronize])
            if flags.contains(.windows.deleteOnClose) {
                access.insert(.delete)
            }
            return access
        }

        #else

        /// The flags argument of `open` and `openat`.
        ///
        /// It combines ``access``, ``creation`` and ``flags``, plus `O_CLOEXEC` when ``closeOnExec`` is `true`.
        public var openFlags: Int32 {
            var openFlags = access.rawValue | creation.posixFlags | flags.rawValue
            if closeOnExec {
                openFlags |= O_CLOEXEC
            }
            return openFlags
        }

        #endif

    }

}
