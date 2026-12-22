import PlatformCLib
import CFileSystem


extension PlatformFileAttributes {

    /// The file attributes that `statx` reports (`STATX_ATTR_*`) on Linux platforms.
    ///
    /// On any other platform, it never holds an attribute.
    public struct Linux: PlatformSpecificFlagsProtocol {

        #if os(Linux) || os(Android)

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        /// The native `statx` attributes value.
        public let rawValue: RawValue

        /// Creates attributes from a native value.
        @inlinable
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// `STATX_ATTR_COMPRESSED`
        public static var isCompressed: Self { .init(rawValue: .init(STATX_ATTR_COMPRESSED)) }
        /// `STATX_ATTR_IMMUTABLE`
        public static var isImmutable: Self { .init(rawValue: .init(STATX_ATTR_IMMUTABLE)) }
        /// `STATX_ATTR_APPEND`
        public static var isAppendOnly: Self { .init(rawValue: .init(STATX_ATTR_APPEND)) }
        /// `STATX_ATTR_NODUMP`
        public static var noDump: Self { .init(rawValue: .init(STATX_ATTR_NODUMP)) }
        /// `STATX_ATTR_ENCRYPTED`
        public static var isEncrypted: Self { .init(rawValue: .init(STATX_ATTR_ENCRYPTED)) }
        /// `STATX_ATTR_AUTOMOUNT`
        public static var isAutoMount: Self { .init(rawValue: .init(STATX_ATTR_AUTOMOUNT)) }
        /// `STATX_ATTR_MOUNT_ROOT`
        public static var isMountRoot: Self { .init(rawValue: .init(STATX_ATTR_MOUNT_ROOT)) }
        /// `STATX_ATTR_VERITY`
        public static var isVerityProtected: Self { .init(rawValue: .init(STATX_ATTR_VERITY)) }
        /// `STATX_ATTR_WRITE_ATOMIC`
        public static var isWriteAtomic: Self { .init(rawValue: .init(STATX_ATTR_WRITE_ATOMIC)) }
        /// `STATX_ATTR_DAX`
        public static var isDAX: Self { .init(rawValue: .init(STATX_ATTR_DAX)) }

        #else

        /// Creates an empty set of attributes.
        @inlinable
        public init() {}

        /// `STATX_ATTR_COMPRESSED`
        public static var isCompressed: Self { .init() }
        /// `STATX_ATTR_IMMUTABLE`
        public static var isImmutable: Self { .init() }
        /// `STATX_ATTR_APPEND`
        public static var isAppendOnly: Self { .init() }
        /// `STATX_ATTR_NODUMP`
        public static var noDump: Self { .init() }
        /// `STATX_ATTR_ENCRYPTED`
        public static var isEncrypted: Self { .init() }
        /// `STATX_ATTR_AUTOMOUNT`
        public static var isAutoMount: Self { .init() }
        /// `STATX_ATTR_MOUNT_ROOT`
        public static var isMountRoot: Self { .init() }
        /// `STATX_ATTR_VERITY`
        public static var isVerityProtected: Self { .init() }
        /// `STATX_ATTR_WRITE_ATOMIC`
        public static var isWriteAtomic: Self { .init() }
        /// `STATX_ATTR_DAX`
        public static var isDAX: Self { .init() }

        #endif

    }

}

#if os(Linux) || os(Android)
extension PlatformFileAttributes.Linux: NativePlatformSpecificFlagsProtocol {}
#else
extension PlatformFileAttributes.Linux: UnavailablePlatformSpecificFlagsProtocol {}
#endif



extension PlatformFileAttributes {

    /// Creates attributes from the file attributes that `statx` reports (`STATX_ATTR_*`) on Linux platforms.
    #if !(os(Linux) || os(Android))
    @available(*, unavailable, message: "Only available on Linux platforms")
    #endif
    @inlinable
    public static func linux(_ attributes: Linux) -> Self {
        #if os(Linux) || os(Android)
        .init(unsafeRawValue: attributes.rawValue)
        #else
        fatalError()
        #endif
    }

    /// The file attributes that `statx` reports (`STATX_ATTR_*`) on Linux platforms, or `nil` on any other platform.
    ///
    /// Setting it replaces all the attributes. On any other platform, setting it has no effect. Setting it to `nil` has
    /// no effect on any platform.
    @inlinable
    public var linux: Linux? {
        get {
            #if os(Linux) || os(Android)
            .init(rawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if os(Linux) || os(Android)
            if let newValue {
                self = .init(unsafeRawValue: newValue.rawValue)
            }
            #endif
        }
    }

}



#if os(Linux) || os(Android)

extension PlatformFileAttributes {

    @usableFromInline
    static var _allWithNameAsArray: [(PlatformFileAttributes, StaticString)]? {
        [
            (.linux(.isCompressed), "isCompressed"), (.linux(.isImmutable), "isImmutable"),
            (.linux(.isAppendOnly), "isAppendOnly"), (.linux(.noDump), "noDump"),
            (.linux(.isEncrypted), "isEncrypted"), (.linux(.isAutoMount), "isAutoMount"),
            (.linux(.isMountRoot), "isMountRoot"), (.linux(.isVerityProtected), "isVerityProtected"),
            (.linux(.isWriteAtomic), "isWriteAtomic"), (.linux(.isDAX), "isDAX")
        ]
    }
    static var _all: Self {
        .linux([
            .isCompressed, .isImmutable, .isAppendOnly, .noDump, .isEncrypted, .isAutoMount, .isMountRoot,
            .isVerityProtected, .isWriteAtomic, .isDAX
        ])
    }

}



extension PlatformFileAttributes {

    @inlinable
    var _isImmutable: Bool? {
        get { contains(.linux(.isImmutable)) }
        set {
            switch newValue {
                case true: insert(.linux(.isImmutable))
                case false: remove(.linux(.isImmutable))
                case .none: break
            }
        }
    }

    @inlinable
    var _isCompressed: Bool? {
        contains(.linux(.isCompressed))
    }

    @inlinable
    var _isAppendOnly: Bool? {
        get { contains(.linux(.isAppendOnly)) }
        set {
            switch newValue {
                case true: insert(.linux(.isAppendOnly))
                case false: remove(.linux(.isAppendOnly))
                case .none: break
            }
        }
    }

    @inlinable
    var _isEncrypted: Bool? {
        contains(.linux(.isEncrypted))
    }

}

#endif
