import FileSystemCore



/// A platform-native extended attribute name.
///
/// Stores the attribute name in the current platform's native representation so equality, hashing,
/// and dictionary lookups match the underlying file system's identity rules:
/// - **Apple platforms**: flat byte sequence. ``user(_:)`` and ``raw(_:)`` produce identical names.
/// - **Linux and Android**: full byte sequence including the namespace prefix. ``user(_:)`` prepends
///   `"user."`, so `.user("tag") == .raw("user.tag")`.
/// - **FreeBSD**: pairs a `FreeBSDExtattrNamespace` with the attribute name bytes. ``user(_:)``
///   uses `FreeBSDExtattrNamespace.user`, and `raw(_:in:)` accepts an explicit namespace. FreeBSD
///   hasn't been built or tested yet.
/// - **Windows**: flat byte sequence preserving original spelling; equality and hashing are ASCII
///   case-insensitive to match NTFS extended attribute normalization.
/// - **OpenBSD**: stores the name bytes as a placeholder; extended attribute operations fail with
///   ``PlatformErrorKind/unsupported``. OpenBSD hasn't been built or tested yet.
public struct PlatformExtendedAttributeName: Sendable {

    private let _rawBytes: ContiguousArray<UInt8>

    #if os(FreeBSD)
    /// The FreeBSD extended attribute namespace.
    ///
    /// Available only on FreeBSD. This platform hasn't been built or tested yet.
    public let freebsdNamespace: FreeBSDExtattrNamespace
    #endif

    #if os(Linux) || os(Android)
    // "user." in UTF-8 bytes.
    private static var linuxUserPrefix: [UInt8] {
        [0x75, 0x73, 0x65, 0x72, 0x2E]
    }
    #endif


    #if os(FreeBSD)
    package init(rawBytes: ContiguousArray<UInt8>, freebsdNamespace: FreeBSDExtattrNamespace) {
        self._rawBytes = rawBytes
        self.freebsdNamespace = freebsdNamespace
    }

    package init(rawBytes span: RawSpan, freebsdNamespace: FreeBSDExtattrNamespace) {
        self._rawBytes = span.withUnsafeBytes { ContiguousArray($0) }
        self.freebsdNamespace = freebsdNamespace
    }
    #else
    package init(rawBytes: ContiguousArray<UInt8>) {
        self._rawBytes = rawBytes
    }

    package init(rawBytes span: RawSpan) {
        self._rawBytes = span.withUnsafeBytes { ContiguousArray($0) }
    }
    #endif


    /// Creates a cross-platform user extended attribute name.
    /// - Parameter name: The user attribute name without any platform-specific namespace prefix.
    ///
    /// On Linux and Android, `"user."` is prepended automatically. On FreeBSD, the name is placed in
    /// `EXTATTR_NAMESPACE_USER`. On Apple platforms and Windows, `name` is used directly.
    public static func user(_ name: String) -> Self {
        #if os(Linux) || os(Android)
        var bytes = ContiguousArray<UInt8>()
        bytes.reserveCapacity(linuxUserPrefix.count + name.utf8.count)
        bytes.append(contentsOf: linuxUserPrefix)
        bytes.append(contentsOf: name.utf8)
        return Self(rawBytes: bytes)
        #elseif os(FreeBSD)
        return Self(rawBytes: ContiguousArray(name.utf8), freebsdNamespace: .user)
        #else
        return Self(rawBytes: ContiguousArray(name.utf8))
        #endif
    }


    #if os(FreeBSD)
    /// Unavailable on FreeBSD because every extended attribute requires an explicit namespace.
    /// - Parameter name: The raw attribute name.
    ///
    /// - Seealso: ``raw(_:in:)``
    @available(*, unavailable, message: "FreeBSD extended attributes require an explicit namespace; use raw(_:in:) instead.")
    public static func raw(_ name: String) -> Self {
        fatalError("Unavailable on FreeBSD")
    }

    /// Creates an extended attribute name in an explicit FreeBSD namespace.
    /// - Parameters:
    ///   - name: The raw attribute name within `namespace`.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///
    /// Available only on FreeBSD. This platform hasn't been built or tested yet.
    public static func raw(_ name: String, in namespace: FreeBSDExtattrNamespace) -> Self {
        Self(rawBytes: ContiguousArray(name.utf8), freebsdNamespace: namespace)
    }
    #else
    /// Creates an extended attribute name from a platform-native raw name without adding or
    /// stripping any namespace prefix.
    /// - Parameter name: The raw platform attribute name, such as `"com.apple.quarantine"` on
    ///   Apple platforms or `"security.selinux"` on Linux.
    ///
    /// On FreeBSD, this overload is unavailable because every extended attribute requires an
    /// explicit namespace; use `raw(_:in:)` there instead.
    public static func raw(_ name: String) -> Self {
        Self(rawBytes: ContiguousArray(name.utf8))
    }
    #endif


    /// The platform-native attribute name as raw bytes, excluding any terminating NUL byte.
    public var rawBytes: RawSpan {
        @_lifetime(borrow self)
        get {
            _rawBytes.span.bytes
        }
    }

    /// The platform-native attribute name decoded as UTF-8.
    ///
    /// On Linux and Android, this includes the namespace prefix (such as `"user.tag"`). On FreeBSD,
    /// this is the attribute name within `freebsdNamespace`. Invalid UTF-8 sequences are replaced
    /// with the Unicode replacement character (`U+FFFD`), while the underlying raw bytes remain
    /// intact for system calls.
    public var rawName: String {
        String(decoding: _rawBytes, as: UTF8.self)
    }

    /// The user attribute name without any platform namespace prefix, or `nil` if this name does
    /// not belong to the user namespace.
    ///
    /// - On Linux and Android, returns the suffix after `"user."`, or `nil` for other namespaces.
    /// - On FreeBSD, returns ``rawName`` when `freebsdNamespace` is `FreeBSDExtattrNamespace.user`,
    ///   or `nil` otherwise.
    /// - On Apple platforms, Windows, and OpenBSD, returns ``rawName``.
    public var userName: String? {
        #if os(Linux) || os(Android)
        guard _rawBytes.starts(with: Self.linuxUserPrefix) else { return nil }
        return String(decoding: _rawBytes.dropFirst(Self.linuxUserPrefix.count), as: UTF8.self)
        #elseif os(FreeBSD)
        return freebsdNamespace == .user ? rawName : nil
        #else
        return rawName
        #endif
    }

    #if os(Linux) || os(Android)
    // Whether this name falls in Linux's "user." extended attribute namespace.
    package var isLinuxUserNamespace: Bool {
        _rawBytes.starts(with: Self.linuxUserPrefix)
    }
    #endif


    #if canImport(WinSDK)
    // Normalizes ASCII 'a'...'z' to 'A'...'Z' for Windows NTFS extended attribute name matching.
    private static func asciiUppercased(_ byte: UInt8) -> UInt8 {
        (byte >= 0x61 && byte <= 0x7A) ? (byte - 0x20) : byte
    }

    // Validates that the name obeys Windows FILE_FULL_EA_INFORMATION limits (1 to 255 bytes, no NUL).
    package func validateWindowsName() throws(LowLevelError) {
        guard _rawBytes.count >= 1, _rawBytes.count <= Int(UInt8.max) else {
            throw .init(kind: .invalidInput)
        }
        for byte in _rawBytes where byte == 0 {
            throw .init(kind: .invalidInput)
        }
    }

    // Compares this name against a Windows EA entry name span using ASCII case-insensitive equality.
    package func matchesWindowsName(_ other: RawSpan) -> Bool {
        guard _rawBytes.count == other.byteCount else { return false }
        for index in 0 ..< _rawBytes.count {
            let lhs = Self.asciiUppercased(_rawBytes[index])
            let rhs = Self.asciiUppercased(other.unsafeLoad(fromByteOffset: index, as: UInt8.self))
            if lhs != rhs { return false }
        }
        return true
    }
    #endif

}



extension PlatformExtendedAttributeName: Equatable, Hashable {

    #if canImport(WinSDK)
    public static func == (lhs: PlatformExtendedAttributeName, rhs: PlatformExtendedAttributeName) -> Bool {
        guard lhs._rawBytes.count == rhs._rawBytes.count else { return false }
        for index in 0 ..< lhs._rawBytes.count {
            if asciiUppercased(lhs._rawBytes[index]) != asciiUppercased(rhs._rawBytes[index]) {
                return false
            }
        }
        return true
    }


    public func hash(into hasher: inout Hasher) {
        hasher.combine(_rawBytes.count)
        for byte in _rawBytes {
            hasher.combine(Self.asciiUppercased(byte))
        }
    }
    #endif

}



extension PlatformExtendedAttributeName: CustomStringConvertible {

    public var description: String {
        #if os(FreeBSD)
        switch freebsdNamespace {
            case .user: "user.\(rawName)"
            case .system: "system.\(rawName)"
            default: "namespace(\(freebsdNamespace.rawValue)).\(rawName)"
        }
        #else
        rawName
        #endif
    }

}
