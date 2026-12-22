import PlatformCLib


extension PlatformFileAttributes {

    /// The file flags (`UF_*` and `SF_*`) that Darwin, FreeBSD and OpenBSD share.
    ///
    /// On any other platform, it never holds a flag.
    public struct BSD: PlatformSpecificFlagsProtocol {

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        /// The native file flags value.
        public let rawValue: RawValue

        /// Creates flags from a native value.
        @inlinable
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// `UF_NODUMP`
        public static var noDump: Self { .init(rawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init(rawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init(rawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init(rawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init(rawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init(rawValue: .init(SF_APPEND)) }

        #else

        /// Creates an empty set of flags.
        @inlinable
        public init() {}

        /// `UF_NODUMP`
        public static var noDump: Self { .init() }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init() }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init() }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init() }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init() }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init() }

        #endif

    }

    /// The file flags (`UF_*` and `SF_*`) on Darwin platforms.
    ///
    /// On any other platform, it never holds a flag.
    public struct Darwin: PlatformSpecificFlagsProtocol {

        #if canImport(Darwin)

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        /// The native file flags value.
        public let rawValue: RawValue

        /// Creates flags from a native value.
        @inlinable
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// `UF_NODUMP`
        public static var noDump: Self { .init(rawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init(rawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init(rawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// On a FAT or SMB volume, it is reported for a file whose DOS archive bit is clear.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init(rawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init(rawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init(rawValue: .init(SF_APPEND)) }

        /// `UF_HIDDEN`
        public static var isHidden: Self { .init(rawValue: .init(UF_HIDDEN)) }
        /// `UF_OPAQUE`
        public static var isOpaque: Self { .init(rawValue: .init(UF_OPAQUE)) }
        /// `SF_NOUNLINK`
        public static var systemNoUnlink: Self { .init(rawValue: .init(SF_NOUNLINK)) }

        /// `UF_COMPRESSED`
        public static var isCompressed: Self { .init(rawValue: .init(UF_COMPRESSED)) }
        /// `UF_TRACKED`
        public static var isTracked: Self { .init(rawValue: .init(UF_TRACKED)) }
        /// `UF_DATAVAULT`
        public static var isDataVault: Self { .init(rawValue: .init(UF_DATAVAULT)) }
        /// `SF_RESTRICTED`
        public static var isRestricted: Self { .init(rawValue: .init(SF_RESTRICTED)) }
        /// `SF_FIRMLINK`
        public static var isFirmLink: Self { .init(rawValue: .init(SF_FIRMLINK)) }
        /// `SF_DATALESS`
        public static var isDataLess: Self { .init(rawValue: .init(SF_DATALESS)) }

        #else

        /// Creates an empty set of flags.
        @inlinable
        public init() {}

        /// `UF_NODUMP`
        public static var noDump: Self { .init() }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init() }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init() }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// On a FAT or SMB volume, it is reported for a file whose DOS archive bit is clear.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init() }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init() }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init() }

        /// `UF_HIDDEN`
        public static var isHidden: Self { .init() }
        /// `UF_OPAQUE`
        public static var isOpaque: Self { .init() }
        /// `SF_NOUNLINK`
        public static var systemNoUnlink: Self { .init() }

        /// `UF_COMPRESSED`
        public static var isCompressed: Self { .init() }
        /// `UF_TRACKED`
        public static var isTracked: Self { .init() }
        /// `UF_DATAVAULT`
        public static var isDataVault: Self { .init() }
        /// `SF_RESTRICTED`
        public static var isRestricted: Self { .init() }
        /// `SF_FIRMLINK`
        public static var isFirmLink: Self { .init() }
        /// `SF_DATALESS`
        public static var isDataLess: Self { .init() }

        #endif

    }

    /// The file flags (`UF_*` and `SF_*`) on FreeBSD.
    ///
    /// On any other platform, it never holds a flag.
    public struct FreeBSD: PlatformSpecificFlagsProtocol {

        #if os(FreeBSD)

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        /// The native file flags value.
        public let rawValue: RawValue

        /// Creates flags from a native value.
        @inlinable
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// `UF_NODUMP`
        public static var noDump: Self { .init(rawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init(rawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init(rawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// FreeBSD has deprecated it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init(rawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init(rawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init(rawValue: .init(SF_APPEND)) }

        /// `UF_HIDDEN`
        public static var isHidden: Self { .init(rawValue: .init(UF_HIDDEN)) }
        /// `UF_OPAQUE`
        public static var isOpaque: Self { .init(rawValue: .init(UF_OPAQUE)) }
        /// `SF_NOUNLINK`
        public static var systemNoUnlink: Self { .init(rawValue: .init(SF_NOUNLINK)) }

        /// `UF_NOUNLINK`
        public static var userNoUnlink: Self { .init(rawValue: .init(UF_NOUNLINK)) }
        /// `UF_OFFLINE`
        public static var isOffline: Self { .init(rawValue: .init(UF_OFFLINE)) }
        /// `UF_READONLY`
        public static var isReadOnly: Self { .init(rawValue: .init(UF_READONLY)) }
        /// `UF_REPARSE`
        public static var isReparse: Self { .init(rawValue: .init(UF_REPARSE)) }
        /// `UF_SPARSE`
        public static var isSparse: Self { .init(rawValue: .init(UF_SPARSE)) }
        /// `UF_SYSTEM`
        public static var isSystem: Self { .init(rawValue: .init(UF_SYSTEM)) }
        /// `SF_SNAPSHOT`
        public static var isSnapshot: Self { .init(rawValue: .init(SF_SNAPSHOT)) }

        #else

        /// Creates an empty set of flags.
        @inlinable
        public init() {}

        /// `UF_NODUMP`
        public static var noDump: Self { .init() }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init() }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init() }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// FreeBSD has deprecated it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init() }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init() }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init() }

        /// `UF_HIDDEN`
        public static var isHidden: Self { .init() }
        /// `UF_OPAQUE`
        public static var isOpaque: Self { .init() }
        /// `SF_NOUNLINK`
        public static var systemNoUnlink: Self { .init() }

        /// `UF_NOUNLINK`
        public static var userNoUnlink: Self { .init() }
        /// `UF_OFFLINE`
        public static var isOffline: Self { .init() }
        /// `UF_READONLY`
        public static var isReadOnly: Self { .init() }
        /// `UF_REPARSE`
        public static var isReparse: Self { .init() }
        /// `UF_SPARSE`
        public static var isSparse: Self { .init() }
        /// `UF_SYSTEM`
        public static var isSystem: Self { .init() }
        /// `SF_SNAPSHOT`
        public static var isSnapshot: Self { .init() }

        #endif

    }

    /// The file flags (`UF_*` and `SF_*`) on OpenBSD.
    ///
    /// On any other platform, it never holds a flag.
    public struct OpenBSD: PlatformSpecificFlagsProtocol {

        #if os(OpenBSD)

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        /// The native file flags value.
        public let rawValue: RawValue

        /// Creates flags from a native value.
        @inlinable
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// `UF_NODUMP`
        public static var noDump: Self { .init(rawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init(rawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init(rawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init(rawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init(rawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init(rawValue: .init(SF_APPEND)) }

        #else

        /// Creates an empty set of flags.
        @inlinable
        public init() {}

        /// `UF_NODUMP`
        public static var noDump: Self { .init() }
        /// `UF_IMMUTABLE`
        public static var isUserImmutable: Self { .init() }
        /// `UF_APPEND`
        public static var isUserAppendOnly: Self { .init() }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        public static var isArchived: Self { .init() }
        /// `SF_IMMUTABLE`
        public static var isSystemImmutable: Self { .init() }
        /// `SF_APPEND`
        public static var isSystemAppendOnly: Self { .init() }

        #endif

    }

}

#if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
extension PlatformFileAttributes.BSD: NativePlatformSpecificFlagsProtocol {}
#else
extension PlatformFileAttributes.BSD: UnavailablePlatformSpecificFlagsProtocol {}
#endif

#if canImport(Darwin)
extension PlatformFileAttributes.Darwin: NativePlatformSpecificFlagsProtocol {}
#else
extension PlatformFileAttributes.Darwin: UnavailablePlatformSpecificFlagsProtocol {}
#endif

#if os(FreeBSD)
extension PlatformFileAttributes.FreeBSD: NativePlatformSpecificFlagsProtocol {}
#else
extension PlatformFileAttributes.FreeBSD: UnavailablePlatformSpecificFlagsProtocol {}
#endif

#if os(OpenBSD)
extension PlatformFileAttributes.OpenBSD: NativePlatformSpecificFlagsProtocol {}
#else
extension PlatformFileAttributes.OpenBSD: UnavailablePlatformSpecificFlagsProtocol {}
#endif



extension PlatformFileAttributes {

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) that Darwin, FreeBSD and OpenBSD share.
    #if !(canImport(Darwin) || os(FreeBSD) || os(OpenBSD))
    @available(*, unavailable, message: "Only available on Darwin and BSD platforms")
    #endif
    @inlinable
    public static func bsd(_ flags: BSD) -> Self {
        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        .init(unsafeRawValue: flags.rawValue)
        #else
        fatalError()
        #endif
    }

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) on Darwin platforms.
    #if !canImport(Darwin)
    @available(*, unavailable, message: "Only available on Darwin platforms")
    #endif
    @inlinable
    public static func darwin(_ flags: Darwin) -> Self {
        #if canImport(Darwin)
        .init(unsafeRawValue: flags.rawValue)
        #else
        fatalError()
        #endif
    }

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) on FreeBSD.
    #if !os(FreeBSD)
    @available(*, unavailable, message: "Only available on FreeBSD")
    #endif
    @inlinable
    public static func freebsd(_ flags: FreeBSD) -> Self {
        #if os(FreeBSD)
        .init(unsafeRawValue: flags.rawValue)
        #else
        fatalError()
        #endif
    }

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) on OpenBSD.
    #if !os(OpenBSD)
    @available(*, unavailable, message: "Only available on OpenBSD")
    #endif
    @inlinable
    public static func openbsd(_ flags: OpenBSD) -> Self {
        #if os(OpenBSD)
        .init(unsafeRawValue: flags.rawValue)
        #else
        fatalError()
        #endif
    }

    /// The file flags (`UF_*` and `SF_*`) that Darwin, FreeBSD and OpenBSD share, or `nil` on any other platform.
    ///
    /// Its native value also has the flags that ``BSD`` does not name.
    ///
    /// It can't be set. To change the flags in code for every platform, use ``darwin``, ``freebsd`` and ``openbsd``.
    @inlinable
    public var bsd: BSD? {
        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        .init(rawValue: rawValue)
        #else
        nil
        #endif
    }

    /// The file flags (`UF_*` and `SF_*`) on Darwin platforms, or `nil` on any other platform.
    ///
    /// Setting it replaces all the flags. On any other platform, setting it has no effect. Setting it to `nil` has no
    /// effect on any platform.
    @inlinable
    public var darwin: Darwin? {
        get {
            #if canImport(Darwin)
            .init(rawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if canImport(Darwin)
            if let newValue {
                self = .init(unsafeRawValue: newValue.rawValue)
            }
            #endif
        }
    }

    /// The file flags (`UF_*` and `SF_*`) on FreeBSD, or `nil` on any other platform.
    ///
    /// Setting it replaces all the flags. On any other platform, setting it has no effect. Setting it to `nil` has no
    /// effect on any platform.
    @inlinable
    public var freebsd: FreeBSD? {
        get {
            #if os(FreeBSD)
            .init(rawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if os(FreeBSD)
            if let newValue {
                self = .init(unsafeRawValue: newValue.rawValue)
            }
            #endif
        }
    }

    /// The file flags (`UF_*` and `SF_*`) on OpenBSD, or `nil` on any other platform.
    ///
    /// Setting it replaces all the flags. On any other platform, setting it has no effect. Setting it to `nil` has no
    /// effect on any platform.
    @inlinable
    public var openbsd: OpenBSD? {
        get {
            #if os(OpenBSD)
            .init(rawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if os(OpenBSD)
            if let newValue {
                self = .init(unsafeRawValue: newValue.rawValue)
            }
            #endif
        }
    }

}



#if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

extension PlatformFileAttributes {

    @usableFromInline static var _allWithNameAsArray: [(PlatformFileAttributes, StaticString)]? {
        #if canImport(Darwin)
        [
            (.darwin(.noDump), "noDump"), (.darwin(.isUserImmutable), "isUserImmutable"),
            (.darwin(.isUserAppendOnly), "isUserAppendOnly"), (.darwin(.isArchived), "isArchived"),
            (.darwin(.isSystemImmutable), "isSystemImmutable"), (.darwin(.isSystemAppendOnly), "isSystemAppendOnly"),
            (.darwin(.isHidden), "isHidden"), (.darwin(.isOpaque), "isOpaque"),
            (.darwin(.systemNoUnlink), "systemNoUnlink"), (.darwin(.isCompressed), "isCompressed"),
            (.darwin(.isTracked), "isTracked"), (.darwin(.isDataVault), "isDataVault"),
            (.darwin(.isRestricted), "isRestricted"), (.darwin(.isFirmLink), "isFirmLink"),
            (.darwin(.isDataLess), "isDataLess")
        ]
        #elseif os(FreeBSD)
        [
            (.freebsd(.noDump), "noDump"), (.freebsd(.isUserImmutable), "isUserImmutable"),
            (.freebsd(.isUserAppendOnly), "isUserAppendOnly"), (.freebsd(.isArchived), "isArchived"),
            (.freebsd(.isSystemImmutable), "isSystemImmutable"),
            (.freebsd(.isSystemAppendOnly), "isSystemAppendOnly"), (.freebsd(.isHidden), "isHidden"),
            (.freebsd(.isOpaque), "isOpaque"), (.freebsd(.systemNoUnlink), "systemNoUnlink"),
            (.freebsd(.userNoUnlink), "userNoUnlink"), (.freebsd(.isOffline), "isOffline"),
            (.freebsd(.isReadOnly), "isReadOnly"), (.freebsd(.isReparse), "isReparse"),
            (.freebsd(.isSparse), "isSparse"), (.freebsd(.isSystem), "isSystem"),
            (.freebsd(.isSnapshot), "isSnapshot")
        ]
        #elseif os(OpenBSD)
        [
            (.openbsd(.noDump), "noDump"), (.openbsd(.isUserImmutable), "isUserImmutable"),
            (.openbsd(.isUserAppendOnly), "isUserAppendOnly"), (.openbsd(.isArchived), "isArchived"),
            (.openbsd(.isSystemImmutable), "isSystemImmutable"),
            (.openbsd(.isSystemAppendOnly), "isSystemAppendOnly")
        ]
        #endif
    }

    static var _all: Self {
        #if canImport(Darwin)
        .darwin([
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly,
            .isHidden, .isOpaque, .systemNoUnlink, .isCompressed, .isTracked, .isDataVault, .isRestricted, .isFirmLink,
            .isDataLess
        ])
        #elseif os(FreeBSD)
        .freebsd([
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly,
            .isHidden, .isOpaque, .systemNoUnlink, .userNoUnlink, .isOffline, .isReadOnly, .isReparse, .isSparse,
            .isSystem, .isSnapshot
        ])
        #elseif os(OpenBSD)
        .openbsd([
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly
        ])
        #endif
    }

}



extension PlatformFileAttributes {

    #if os(FreeBSD)
    @inlinable
    var _isReadOnly: Bool? {
        get { contains(.freebsd(.isReadOnly)) }
        set {
            switch newValue {
                case true: insert(.freebsd(.isReadOnly))
                case false: remove(.freebsd(.isReadOnly))
                case .none: break
            }
        }
    }
    #endif

    #if canImport(Darwin)
    @inlinable
    var _isHidden: Bool? {
        get { contains(.darwin(.isHidden)) }
        set {
            switch newValue {
                case true: insert(.darwin(.isHidden))
                case false: remove(.darwin(.isHidden))
                case .none: break
            }
        }
    }
    #elseif os(FreeBSD)
    @inlinable
    var _isHidden: Bool? {
        get { contains(.freebsd(.isHidden)) }
        set {
            switch newValue {
                case true: insert(.freebsd(.isHidden))
                case false: remove(.freebsd(.isHidden))
                case .none: break
            }
        }
    }
    #endif

    @inlinable
    var _isImmutable: Bool? {
        get { contains(.bsd(.isUserImmutable)) || contains(.bsd(.isSystemImmutable)) }
        set {
            switch newValue {
                case true: insert(.bsd(.isUserImmutable))
                case false: subtract(.bsd([.isUserImmutable, .isSystemImmutable]))
                case .none: break
            }
        }
    }

    #if canImport(Darwin)
    @inlinable
    var _isCompressed: Bool? {
        contains(.darwin(.isCompressed))
    }
    #endif

    @inlinable
    var _isAppendOnly: Bool? {
        get { contains(.bsd(.isUserAppendOnly)) || contains(.bsd(.isSystemAppendOnly)) }
        set {
            switch newValue {
                case true: insert(.bsd(.isUserAppendOnly))
                case false: subtract(.bsd([.isUserAppendOnly, .isSystemAppendOnly]))
                case .none: break
            }
        }
    }

}

#endif
