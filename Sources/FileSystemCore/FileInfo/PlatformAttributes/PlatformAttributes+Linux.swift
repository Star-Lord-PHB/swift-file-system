import PlatformCLib
import CFileSystem


extension PlatformFileAttributes {

    /// The file attributes that `statx` reports (`STATX_ATTR_*`) on Linux platforms.
    ///
    /// On any other platform, it never holds an attribute.
    public struct Linux: PlatformSpecificFlagsProtocol {

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        public let unsafeRawValue: RawValue?

        @inlinable
        public init(unsafeRawValue: RawValue?) {
            #if os(Linux) || os(Android)
            self.unsafeRawValue = unsafeRawValue
            #else
            self.unsafeRawValue = nil
            #endif
        }

        #if os(Linux) || os(Android)

        /// `STATX_ATTR_COMPRESSED`
        @inlinable public static var isCompressed: Self { .init(unsafeRawValue: .init(STATX_ATTR_COMPRESSED)) }
        /// `STATX_ATTR_IMMUTABLE`
        @inlinable public static var isImmutable: Self { .init(unsafeRawValue: .init(STATX_ATTR_IMMUTABLE)) }
        /// `STATX_ATTR_APPEND`
        @inlinable public static var isAppendOnly: Self { .init(unsafeRawValue: .init(STATX_ATTR_APPEND)) }
        /// `STATX_ATTR_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: .init(STATX_ATTR_NODUMP)) }
        /// `STATX_ATTR_ENCRYPTED`
        @inlinable public static var isEncrypted: Self { .init(unsafeRawValue: .init(STATX_ATTR_ENCRYPTED)) }
        /// `STATX_ATTR_AUTOMOUNT`
        @inlinable public static var isAutoMount: Self { .init(unsafeRawValue: .init(STATX_ATTR_AUTOMOUNT)) }
        /// `STATX_ATTR_MOUNT_ROOT`
        @inlinable public static var isMountRoot: Self { .init(unsafeRawValue: .init(STATX_ATTR_MOUNT_ROOT)) }
        /// `STATX_ATTR_VERITY`
        @inlinable public static var isVerityProtected: Self { .init(unsafeRawValue: .init(STATX_ATTR_VERITY)) }
        /// `STATX_ATTR_WRITE_ATOMIC`
        @inlinable public static var isWriteAtomic: Self { .init(unsafeRawValue: .init(STATX_ATTR_WRITE_ATOMIC)) }
        /// `STATX_ATTR_DAX`
        @inlinable public static var isDAX: Self { .init(unsafeRawValue: .init(STATX_ATTR_DAX)) }

        #else

        /// `STATX_ATTR_COMPRESSED`
        @inlinable public static var isCompressed: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_IMMUTABLE`
        @inlinable public static var isImmutable: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_APPEND`
        @inlinable public static var isAppendOnly: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_NODUMP`
        @inlinable public static var noDump: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_ENCRYPTED`
        @inlinable public static var isEncrypted: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_AUTOMOUNT`
        @inlinable public static var isAutoMount: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_MOUNT_ROOT`
        @inlinable public static var isMountRoot: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_VERITY`
        @inlinable public static var isVerityProtected: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_WRITE_ATOMIC`
        @inlinable public static var isWriteAtomic: Self { .init(unsafeRawValue: nil) }
        /// `STATX_ATTR_DAX`
        @inlinable public static var isDAX: Self { .init(unsafeRawValue: nil) }

        #endif

    }

}



extension PlatformFileAttributes {

    /// Creates attributes from the file attributes that `statx` reports (`STATX_ATTR_*`) on Linux platforms.
    #if !(os(Linux) || os(Android))
    @available(*, unavailable, message: "Only available on Linux platforms")
    #endif
    @inlinable
    public static func linux(_ attributes: Linux) -> Self {
        .init(unsafeRawValue: attributes.unsafeRawValue ?? 0)
    }

    /// The file attributes that `statx` reports (`STATX_ATTR_*`) on Linux platforms, or `nil` on any other platform.
    ///
    /// Setting it replaces all the attributes. On any other platform, setting it has no effect. Setting it to `nil` has
    /// no effect on any platform.
    @inlinable
    public var linux: Linux? {
        get {
            #if os(Linux) || os(Android)
            .init(unsafeRawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if os(Linux) || os(Android)
            if let newRawValue = newValue?.unsafeRawValue {
                self = .init(unsafeRawValue: newRawValue)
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
    @usableFromInline static let _all: Self = .linux([
        .isCompressed, .isImmutable, .isAppendOnly, .noDump, .isEncrypted, .isAutoMount, .isMountRoot,
        .isVerityProtected, .isWriteAtomic, .isDAX
    ])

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
