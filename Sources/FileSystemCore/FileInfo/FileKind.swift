import PlatformCLib
import SystemPackage


/// The type of a file.
///
/// It holds the ``generalType`` of the file, such as a directory or a symbolic link, and on Windows also the details of a
/// reparse point, such as ``windowsReparseTag``.
///
/// A value can be compared and matched with a ``GeneralType`` directly, which ignores the details:
///
/// ```swift
/// if kind == .directory { … }
///
/// switch kind {
///     case .regular: …
///     case .symlink: …
///     default: …
/// }
/// ```
///
/// - Attention: Comparing two values of this type, or hashing one, includes the details, so on Windows two files of the
///   same general type can have types that are not equal. For example, a symbolic link created for a directory is not equal
///   to one created for a file, and neither is equal to `FileKind(.symlink)`, which has no details. Use ``generalType`` to
///   compare or group files by their general types only.
public struct FileKind: Sendable, Equatable, Hashable {

    /// The general type of the file, which does not include the details of a reparse point on Windows.
    public let generalType: GeneralType

    /// The reparse tag of the file on Windows, or `nil` if the file is not a reparse point.
    ///
    /// It is 0 if the tag is not known, which can happen when a directory lists a link or a junction without its tag and
    /// the tag cannot be read from the file itself. ``isNameSurrogate`` and ``isJunction`` are then `false`.
    ///
    /// It is always `nil` on other platforms.
    public let windowsReparseTag: WindowsReparseTag?

    /// Whether the file is a symbolic link that was created for a directory on Windows.
    ///
    /// Windows creates separate symbolic links for files and for directories, whatever the target is. It is always
    /// `false` on other platforms, even for a symbolic link to a directory.
    public let isWindowsDirectorySymlink: Bool


    fileprivate init(generalType: GeneralType, windowsReparseTag: WindowsReparseTag?, isWindowsDirectorySymlink: Bool) {
        self.generalType = generalType
        self.windowsReparseTag = windowsReparseTag
        self.isWindowsDirectorySymlink = isWindowsDirectorySymlink
    }


    /// Creates a file kind of the given general type, without any details of a reparse point.
    public init(_ generalType: GeneralType) {
        self.init(generalType: generalType, windowsReparseTag: nil, isWindowsDirectorySymlink: false)
    }

}



extension FileKind {

    /// The general type of a file, such as a regular file, a directory or a symbolic link.
    public struct GeneralType: Sendable, Equatable, Hashable {

        fileprivate enum Case: Sendable, Equatable, Hashable {
            case regular
            case directory
            case symlink
            case socket
            case block
            case character
            case fifo
            case unknown
        }


        fileprivate let `case`: Case

        fileprivate init(_ case: Case) {
            self.case = `case`
        }


        /// A regular file.
        public static let regular: Self = .init(.regular)
        /// A directory.
        public static let directory: Self = .init(.directory)
        /// A symbolic link.
        public static let symlink: Self = .init(.symlink)
        /// A Unix domain socket.
        public static let socket: Self = .init(.socket)
        /// A block device.
        public static let block: Self = .init(.block)
        /// A character device.
        public static let character: Self = .init(.character)
        /// A FIFO, also called a named pipe.
        public static let fifo: Self = .init(.fifo)
        /// An unknown type of file, or one that none of the other constants describes.
        public static let unknown: Self = .init(.unknown)

    }

}



extension FileKind.GeneralType: CustomStringConvertible {

    public var description: String {
        switch self.case {
            case .regular:      "regular file"
            case .directory:    "directory"
            case .symlink:      "symbolic link"
            case .socket:       "socket"
            case .block:        "block device"
            case .character:    "character device"
            case .fifo:         "fifo"
            case .unknown:      "unknown"
        }
    }

}



extension FileKind: CustomStringConvertible {

    /// The description of the ``generalType``.
    public var description: String { generalType.description }

}



extension FileKind {

    /// Whether the general type of `lhs` is `rhs`.
    @inlinable
    public static func == (lhs: Self, rhs: GeneralType) -> Bool { lhs.generalType == rhs }

    /// Whether the general type of `lhs` is not `rhs`.
    @inlinable
    public static func != (lhs: Self, rhs: GeneralType) -> Bool { lhs.generalType != rhs }

    /// Whether the general type of `value` is `pattern`, for matching a file kind in a `switch`.
    @inlinable
    public static func ~= (pattern: GeneralType, value: Self) -> Bool { value.generalType == pattern }

}



extension Optional where Wrapped == FileKind {

    /// Whether `lhs` is not `nil` and its general type is `rhs`.
    @inlinable
    public static func == (lhs: Self, rhs: FileKind.GeneralType) -> Bool { lhs?.generalType == .some(rhs) }

    /// Whether `lhs` is `nil` or its general type is not `rhs`.
    @inlinable
    public static func != (lhs: Self, rhs: FileKind.GeneralType) -> Bool { lhs?.generalType != .some(rhs) }

}



extension FileKind {

    /// Whether the file stands for another named entity, such as the target of a link.
    ///
    /// It is `true` for a symbolic link on every platform. On Windows it is also `true` for any other reparse point whose
    /// tag is a name surrogate, such as a junction or a volume mount point.
    public var isNameSurrogate: Bool {
        generalType == .symlink || windowsReparseTag?.isNameSurrogate == true
    }


    /// Whether the file is a junction or a volume mount point on Windows, which have the same reparse tag.
    ///
    /// It is always `false` on other platforms.
    public var isJunction: Bool {
        windowsReparseTag == .mountPoint
    }

}



#if canImport(WinSDK)
extension FileKind {

    /// Create the file kind from the Windows native file attributes and reparse tag.
    ///
    /// The general type of a reparse point is determined by its tag first:
    /// - ``GeneralType/symlink`` for `IO_REPARSE_TAG_SYMLINK`, a symbolic link
    /// - ``GeneralType/socket`` for `IO_REPARSE_TAG_AF_UNIX`, a Unix domain socket
    /// - ``GeneralType/fifo``, ``GeneralType/character`` and ``GeneralType/block`` for `IO_REPARSE_TAG_LX_FIFO`,
    ///   `IO_REPARSE_TAG_LX_CHR` and `IO_REPARSE_TAG_LX_BLK`, which the Windows Subsystem for Linux (WSL) uses for a FIFO, a
    ///   character device and a block device
    /// - ``GeneralType/unknown`` for any other tag that is a name surrogate, such as that of a junction, a volume mount
    ///   point or a symbolic link of WSL
    ///
    /// Any other reparse point is a ``GeneralType/directory`` or a ``GeneralType/regular`` file according to its attributes,
    /// like a file that is not a reparse point.
    ///
    /// The reparse tag is ignored if the attributes do not have `FILE_ATTRIBUTE_REPARSE_POINT`. If they do and the tag is
    /// 0, the general type is ``GeneralType/unknown``: listing a directory can report 0 for a link or a junction, whose tag
    /// then has to be read from the file itself.
    public init(windowsFileAttributes attributes: DWORD, reparseTag: DWORD) {

        let isDirectory = attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
        let isReparsePoint = attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0
        let tag = isReparsePoint ? WindowsReparseTag(rawValue: reparseTag) : nil

        let generalType = switch tag {
            case .symlink?: .symlink
            case .afUnix?: .socket
            case .lxFifo?: .fifo
            case .lxChr?: .character
            case .lxBlk?: .block
            case let tag? where tag.isNameSurrogate || tag.rawValue == 0: .unknown
            default: isDirectory ? .directory : .regular
        } as GeneralType

        self.init(
            generalType: generalType,
            windowsReparseTag: tag,
            isWindowsDirectorySymlink: generalType == .symlink && isDirectory
        )

    }

}
#endif



#if !canImport(WinSDK)
extension FileKind {

    /// Create the file kind from a POSIX mode value.
    @inlinable
    public init(mode: mode_t) {
        let generalType = switch mode & S_IFMT {
            case S_IFREG: .regular
            case S_IFDIR: .directory
            case S_IFLNK: .symlink
            case S_IFSOCK: .socket
            case S_IFBLK: .block
            case S_IFCHR: .character
            case S_IFIFO: .fifo
            default: .unknown
        } as GeneralType
        self.init(generalType)
    }

}
#endif



/// The tag of a Windows reparse point (`IO_REPARSE_TAG_*`), which tells what kind of reparse point it is.
public struct WindowsReparseTag: RawRepresentable, Sendable, Hashable {

    public let rawValue: UInt32

    @inlinable
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// `IO_REPARSE_TAG_SYMLINK`, a symbolic link
    @inlinable public static var symlink: Self { .init(rawValue: 0xA000_000C) }
    /// `IO_REPARSE_TAG_MOUNT_POINT`, a junction or a volume mount point
    @inlinable public static var mountPoint: Self { .init(rawValue: 0xA000_0003) }
    /// `IO_REPARSE_TAG_APPEXECLINK`, an app execution alias
    @inlinable public static var appExecLink: Self { .init(rawValue: 0x8000_001B) }
    /// `IO_REPARSE_TAG_AF_UNIX`, a Unix domain socket
    @inlinable public static var afUnix: Self { .init(rawValue: 0x8000_0023) }
    /// `IO_REPARSE_TAG_LX_FIFO`, a FIFO of the Windows Subsystem for Linux (WSL)
    @inlinable public static var lxFifo: Self { .init(rawValue: 0x8000_0024) }
    /// `IO_REPARSE_TAG_LX_CHR`, a character device of WSL
    @inlinable public static var lxChr: Self { .init(rawValue: 0x8000_0025) }
    /// `IO_REPARSE_TAG_LX_BLK`, a block device of WSL
    @inlinable public static var lxBlk: Self { .init(rawValue: 0x8000_0026) }
    /// `IO_REPARSE_TAG_LX_SYMLINK`, a symbolic link of WSL, which Windows does not follow
    @inlinable public static var lxSymlink: Self { .init(rawValue: 0xA000_001D) }

    /// Whether a file with this tag stands for another named entity, such as the target of a link. This is the bit of the
    /// tag that `IsReparseTagNameSurrogate` tests.
    @inlinable
    public var isNameSurrogate: Bool { rawValue & 0x2000_0000 != 0 }

}
