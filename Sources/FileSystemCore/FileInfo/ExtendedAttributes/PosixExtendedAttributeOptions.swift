import PlatformCLib



#if canImport(Darwin)

/// Options for Darwin extended attribute calls.
///
/// The raw value goes to the system unchanged. Available only on Apple platforms.
///
/// - Warning: This type doesn't check whether the options are valid for a particular call. Pass only options that
///   the call accepts, such as ``create`` and ``replace`` for setting attributes or ``showCompression`` for reading
///   and listing them.
///
/// - Seealso: [getxattr(2)][darwin-getxattr]
/// - Seealso: [setxattr(2)][darwin-setxattr]
/// - Seealso: [listxattr(2)][darwin-listxattr]
/// - Seealso: [removexattr(2)][darwin-removexattr]
///
/// [darwin-getxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getxattr.2.html
/// [darwin-setxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/setxattr.2.html
/// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
/// [darwin-removexattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/removexattr.2.html
public struct DarwinXattrOptions: OptionSet, Sendable, Hashable {

    /// The native options bitmask.
    public let rawValue: CInt

    /// Creates options from a native bitmask.
    ///
    /// - Parameter rawValue: The native options bitmask. It isn't checked.
    public init(rawValue: CInt) {
        self.rawValue = rawValue
    }

    /// Fails with `EEXIST` if the attribute already exists.
    ///
    /// Mapped to `XATTR_CREATE`. Valid for set calls.
    public static var create: Self { .init(rawValue: XATTR_CREATE) }

    /// Fails with `ENOATTR` if the attribute doesn't exist.
    ///
    /// Mapped to `XATTR_REPLACE`. Valid for set calls.
    public static var replace: Self { .init(rawValue: XATTR_REPLACE) }

    /// Exposes HFS+ and APFS compression extended attributes.
    ///
    /// Mapped to `XATTR_SHOWCOMPRESSION`. Valid for get and list calls.
    public static var showCompression: Self { .init(rawValue: XATTR_SHOWCOMPRESSION) }

    /// Bypasses authorization checking.
    ///
    /// Mapped to `XATTR_NOSECURITY`.
    public static var noSecurity: Self { .init(rawValue: XATTR_NOSECURITY) }

    /// Bypasses the default extended attribute file.
    ///
    /// Mapped to `XATTR_NODEFAULT`.
    public static var noDefault: Self { .init(rawValue: XATTR_NODEFAULT) }

}

#endif



#if os(Linux) || os(Android)

/// Flags for setting an extended attribute on Linux and Android.
///
/// The raw value goes to the system unchanged. Available only on Linux and Android.
///
/// - Seealso: [setxattr(2)][linux-setxattr]
///
/// [linux-setxattr]: https://man7.org/linux/man-pages/man2/setxattr.2.html
public struct LinuxXattrSetFlags: OptionSet, Sendable, Hashable {

    /// The native flags bitmask.
    public let rawValue: CInt

    /// Creates flags from a native bitmask.
    ///
    /// - Parameter rawValue: The native flags bitmask. It isn't checked.
    public init(rawValue: CInt) {
        self.rawValue = rawValue
    }

    /// Fails with `EEXIST` if the attribute already exists.
    ///
    /// Mapped to `XATTR_CREATE`.
    public static var create: Self { .init(rawValue: CInt(XATTR_CREATE)) }

    /// Fails with `ENODATA` if the attribute doesn't exist.
    ///
    /// Mapped to `XATTR_REPLACE`.
    public static var replace: Self { .init(rawValue: CInt(XATTR_REPLACE)) }

}

#endif



#if os(FreeBSD)

/// Namespace of a FreeBSD extended attribute.
///
/// Available only on FreeBSD. This platform hasn't been built or tested yet.
///
/// - Seealso: [extattr(2)][freebsd-extattr]
///
/// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
public struct FreeBSDExtattrNamespace: RawRepresentable, Sendable, Hashable {

    /// The native namespace identifier.
    public let rawValue: CInt

    /// Creates a namespace from a native identifier.
    ///
    /// - Parameter rawValue: The native namespace identifier. It isn't checked.
    public init(rawValue: CInt) {
        self.rawValue = rawValue
    }

    /// The user extended attribute namespace (`EXTATTR_NAMESPACE_USER`).
    public static var user: Self { .init(rawValue: EXTATTR_NAMESPACE_USER) }

    /// The system extended attribute namespace (`EXTATTR_NAMESPACE_SYSTEM`).
    public static var system: Self { .init(rawValue: EXTATTR_NAMESPACE_SYSTEM) }

}

#endif
