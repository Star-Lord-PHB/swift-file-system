import PlatformCLib


extension PlatformFileAttributes {

    /// The file flags (`UF_*` and `SF_*`) that Darwin, FreeBSD and OpenBSD share.
    ///
    /// On any other platform, it never holds a flag.
    public struct BSD: PlatformSpecificFlagsProtocol {

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        public let unsafeRawValue: RawValue?

        @inlinable
        public init(unsafeRawValue: RawValue?) {
            #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
            self.unsafeRawValue = unsafeRawValue
            #else
            self.unsafeRawValue = nil
            #endif
        }

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: .init(SF_APPEND)) }

        #else

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: nil) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: nil) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: nil) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: nil) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: nil) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: nil) }

        #endif

    }

    /// The file flags (`UF_*` and `SF_*`) on Darwin platforms.
    ///
    /// On any other platform, it never holds a flag.
    public struct Darwin: PlatformSpecificFlagsProtocol {

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        public let unsafeRawValue: RawValue?

        @inlinable
        public init(unsafeRawValue: RawValue?) {
            #if canImport(Darwin)
            self.unsafeRawValue = unsafeRawValue
            #else
            self.unsafeRawValue = nil
            #endif
        }

        #if canImport(Darwin)

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// On a FAT or SMB volume, it is reported for a file whose DOS archive bit is clear.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: .init(SF_APPEND)) }

        /// `UF_HIDDEN`
        @inlinable public static var isHidden: Self { .init(unsafeRawValue: .init(UF_HIDDEN)) }
        /// `UF_OPAQUE`
        @inlinable public static var isOpaque: Self { .init(unsafeRawValue: .init(UF_OPAQUE)) }
        /// `SF_NOUNLINK`
        @inlinable public static var systemNoUnlink: Self { .init(unsafeRawValue: .init(SF_NOUNLINK)) }

        /// `UF_COMPRESSED`
        @inlinable public static var isCompressed: Self { .init(unsafeRawValue: .init(UF_COMPRESSED)) }
        /// `UF_TRACKED`
        @inlinable public static var isTracked: Self { .init(unsafeRawValue: .init(UF_TRACKED)) }
        /// `UF_DATAVAULT`
        @inlinable public static var isDataVault: Self { .init(unsafeRawValue: .init(UF_DATAVAULT)) }
        /// `SF_RESTRICTED`
        @inlinable public static var isRestricted: Self { .init(unsafeRawValue: .init(SF_RESTRICTED)) }
        /// `SF_FIRMLINK`
        @inlinable public static var isFirmLink: Self { .init(unsafeRawValue: .init(SF_FIRMLINK)) }
        /// `SF_DATALESS`
        @inlinable public static var isDataLess: Self { .init(unsafeRawValue: .init(SF_DATALESS)) }

        #else

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: nil) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: nil) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: nil) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// On a FAT or SMB volume, it is reported for a file whose DOS archive bit is clear.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: nil) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: nil) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: nil) }

        /// `UF_HIDDEN`
        @inlinable public static var isHidden: Self { .init(unsafeRawValue: nil) }
        /// `UF_OPAQUE`
        @inlinable public static var isOpaque: Self { .init(unsafeRawValue: nil) }
        /// `SF_NOUNLINK`
        @inlinable public static var systemNoUnlink: Self { .init(unsafeRawValue: nil) }

        /// `UF_COMPRESSED`
        @inlinable public static var isCompressed: Self { .init(unsafeRawValue: nil) }
        /// `UF_TRACKED`
        @inlinable public static var isTracked: Self { .init(unsafeRawValue: nil) }
        /// `UF_DATAVAULT`
        @inlinable public static var isDataVault: Self { .init(unsafeRawValue: nil) }
        /// `SF_RESTRICTED`
        @inlinable public static var isRestricted: Self { .init(unsafeRawValue: nil) }
        /// `SF_FIRMLINK`
        @inlinable public static var isFirmLink: Self { .init(unsafeRawValue: nil) }
        /// `SF_DATALESS`
        @inlinable public static var isDataLess: Self { .init(unsafeRawValue: nil) }

        #endif

    }

    /// The file flags (`UF_*` and `SF_*`) on FreeBSD.
    ///
    /// On any other platform, it never holds a flag.
    public struct FreeBSD: PlatformSpecificFlagsProtocol {

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        public let unsafeRawValue: RawValue?

        @inlinable
        public init(unsafeRawValue: RawValue?) {
            #if os(FreeBSD)
            self.unsafeRawValue = unsafeRawValue
            #else
            self.unsafeRawValue = nil
            #endif
        }

        #if os(FreeBSD)

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// FreeBSD has deprecated it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: .init(SF_APPEND)) }

        /// `UF_HIDDEN`
        @inlinable public static var isHidden: Self { .init(unsafeRawValue: .init(UF_HIDDEN)) }
        /// `UF_OPAQUE`
        @inlinable public static var isOpaque: Self { .init(unsafeRawValue: .init(UF_OPAQUE)) }
        /// `SF_NOUNLINK`
        @inlinable public static var systemNoUnlink: Self { .init(unsafeRawValue: .init(SF_NOUNLINK)) }

        /// `UF_NOUNLINK`
        @inlinable public static var userNoUnlink: Self { .init(unsafeRawValue: .init(UF_NOUNLINK)) }
        /// `UF_OFFLINE`
        @inlinable public static var isOffline: Self { .init(unsafeRawValue: .init(UF_OFFLINE)) }
        /// `UF_READONLY`
        @inlinable public static var isReadOnly: Self { .init(unsafeRawValue: .init(UF_READONLY)) }
        /// `UF_REPARSE`
        @inlinable public static var isReparse: Self { .init(unsafeRawValue: .init(UF_REPARSE)) }
        /// `UF_SPARSE`
        @inlinable public static var isSparse: Self { .init(unsafeRawValue: .init(UF_SPARSE)) }
        /// `UF_SYSTEM`
        @inlinable public static var isSystem: Self { .init(unsafeRawValue: .init(UF_SYSTEM)) }
        /// `SF_SNAPSHOT`
        @inlinable public static var isSnapshot: Self { .init(unsafeRawValue: .init(SF_SNAPSHOT)) }

        #else

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: nil) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: nil) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: nil) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// FreeBSD has deprecated it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: nil) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: nil) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: nil) }

        /// `UF_HIDDEN`
        @inlinable public static var isHidden: Self { .init(unsafeRawValue: nil) }
        /// `UF_OPAQUE`
        @inlinable public static var isOpaque: Self { .init(unsafeRawValue: nil) }
        /// `SF_NOUNLINK`
        @inlinable public static var systemNoUnlink: Self { .init(unsafeRawValue: nil) }

        /// `UF_NOUNLINK`
        @inlinable public static var userNoUnlink: Self { .init(unsafeRawValue: nil) }
        /// `UF_OFFLINE`
        @inlinable public static var isOffline: Self { .init(unsafeRawValue: nil) }
        /// `UF_READONLY`
        @inlinable public static var isReadOnly: Self { .init(unsafeRawValue: nil) }
        /// `UF_REPARSE`
        @inlinable public static var isReparse: Self { .init(unsafeRawValue: nil) }
        /// `UF_SPARSE`
        @inlinable public static var isSparse: Self { .init(unsafeRawValue: nil) }
        /// `UF_SYSTEM`
        @inlinable public static var isSystem: Self { .init(unsafeRawValue: nil) }
        /// `SF_SNAPSHOT`
        @inlinable public static var isSnapshot: Self { .init(unsafeRawValue: nil) }

        #endif

    }

    /// The file flags (`UF_*` and `SF_*`) on OpenBSD.
    ///
    /// On any other platform, it never holds a flag.
    public struct OpenBSD: PlatformSpecificFlagsProtocol {

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        public let unsafeRawValue: RawValue?

        @inlinable
        public init(unsafeRawValue: RawValue?) {
            #if os(OpenBSD)
            self.unsafeRawValue = unsafeRawValue
            #else
            self.unsafeRawValue = nil
            #endif
        }

        #if os(OpenBSD)

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: .init(UF_NODUMP)) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: .init(UF_IMMUTABLE)) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: .init(UF_APPEND)) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: .init(SF_ARCHIVED)) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: .init(SF_IMMUTABLE)) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: .init(SF_APPEND)) }

        #else

        /// `UF_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: nil) }
        /// `UF_IMMUTABLE`
        @inlinable public static var isUserImmutable: Self { .init(unsafeRawValue: nil) }
        /// `UF_APPEND`
        @inlinable public static var isUserAppendOnly: Self { .init(unsafeRawValue: nil) }
        /// `SF_ARCHIVED`
        ///
        /// The item has been archived. Only the super-user can change it.
        ///
        /// - Attention: This flag means the opposite of ``PlatformFileAttributes/Windows/isArchive``.
        @inlinable public static var isArchived: Self { .init(unsafeRawValue: nil) }
        /// `SF_IMMUTABLE`
        @inlinable public static var isSystemImmutable: Self { .init(unsafeRawValue: nil) }
        /// `SF_APPEND`
        @inlinable public static var isSystemAppendOnly: Self { .init(unsafeRawValue: nil) }

        #endif

    }

}



extension PlatformFileAttributes {

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) that Darwin, FreeBSD and OpenBSD share.
    #if !(canImport(Darwin) || os(FreeBSD) || os(OpenBSD))
    @available(*, unavailable, message: "Only available on Darwin and BSD platforms")
    #endif
    @inlinable
    public static func bsd(_ flags: BSD) -> Self {
        .init(unsafeRawValue: flags.unsafeRawValue ?? 0)
    }

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) on Darwin platforms.
    #if !canImport(Darwin)
    @available(*, unavailable, message: "Only available on Darwin platforms")
    #endif
    @inlinable
    public static func darwin(_ flags: Darwin) -> Self {
        .init(unsafeRawValue: flags.unsafeRawValue ?? 0)
    }

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) on FreeBSD.
    #if !os(FreeBSD)
    @available(*, unavailable, message: "Only available on FreeBSD")
    #endif
    @inlinable
    public static func freebsd(_ flags: FreeBSD) -> Self {
        .init(unsafeRawValue: flags.unsafeRawValue ?? 0)
    }

    /// Creates attributes from the file flags (`UF_*` and `SF_*`) on OpenBSD.
    #if !os(OpenBSD)
    @available(*, unavailable, message: "Only available on OpenBSD")
    #endif
    @inlinable
    public static func openbsd(_ flags: OpenBSD) -> Self {
        .init(unsafeRawValue: flags.unsafeRawValue ?? 0)
    }

    /// The file flags (`UF_*` and `SF_*`) that Darwin, FreeBSD and OpenBSD share, or `nil` on any other platform.
    ///
    /// Its native value also has the flags that ``BSD`` does not name.
    ///
    /// It can't be set. To change the flags in code for every platform, use ``darwin``, ``freebsd`` and ``openbsd``.
    @inlinable
    public var bsd: BSD? {
        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        .init(unsafeRawValue: rawValue)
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
            .init(unsafeRawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if canImport(Darwin)
            if let newRawValue = newValue?.unsafeRawValue {
                self = .init(unsafeRawValue: newRawValue)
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
            .init(unsafeRawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if os(FreeBSD)
            if let newRawValue = newValue?.unsafeRawValue {
                self = .init(unsafeRawValue: newRawValue)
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
            .init(unsafeRawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if os(OpenBSD)
            if let newRawValue = newValue?.unsafeRawValue {
                self = .init(unsafeRawValue: newRawValue)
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

    #if canImport(Darwin)
    @usableFromInline static let _all: Self = .darwin([
        .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly,
        .isHidden, .isOpaque, .systemNoUnlink, .isCompressed, .isTracked, .isDataVault, .isRestricted, .isFirmLink,
        .isDataLess
    ])
    #elseif os(FreeBSD)
    @usableFromInline static let _all: Self = .freebsd([
        .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly,
        .isHidden, .isOpaque, .systemNoUnlink, .userNoUnlink, .isOffline, .isReadOnly, .isReparse, .isSparse,
        .isSystem, .isSnapshot
    ])
    #elseif os(OpenBSD)
    @usableFromInline static let _all: Self = .openbsd([
        .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly
    ])
    #endif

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
