import PlatformCLib


extension PlatformFileAttributes {

    /// The file attributes (`FILE_ATTRIBUTE_*`) on Windows.
    ///
    /// On any other platform, it never holds an attribute.
    public struct Windows: PlatformSpecificFlagsProtocol {

        #if canImport(WinSDK)

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        /// The native `FILE_ATTRIBUTE_*` value.
        public let rawValue: RawValue

        /// Creates attributes from a native value.
        @inlinable
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// `FILE_ATTRIBUTE_READONLY`
        public static var isReadOnly: Self { .init(rawValue: .init(FILE_ATTRIBUTE_READONLY)) }
        /// `FILE_ATTRIBUTE_HIDDEN`
        public static var isHidden: Self { .init(rawValue: .init(FILE_ATTRIBUTE_HIDDEN)) }
        /// `FILE_ATTRIBUTE_SYSTEM`
        public static var isSystem: Self { .init(rawValue: .init(FILE_ATTRIBUTE_SYSTEM)) }
        /// `FILE_ATTRIBUTE_DIRECTORY`
        public static var isDirectory: Self { .init(rawValue: .init(FILE_ATTRIBUTE_DIRECTORY)) }
        /// `FILE_ATTRIBUTE_ARCHIVE`
        ///
        /// The item needs to be archived. The file system sets it when a file changes, and backup tools clear it.
        ///
        /// - Attention: This attribute means the opposite of ``PlatformFileAttributes/BSD/isArchived`` on Darwin and the BSD
        ///   platforms.
        public static var isArchive: Self { .init(rawValue: .init(FILE_ATTRIBUTE_ARCHIVE)) }
        /// `FILE_ATTRIBUTE_DEVICE`
        public static var isDevice: Self { .init(rawValue: .init(FILE_ATTRIBUTE_DEVICE)) }
        /// `FILE_ATTRIBUTE_NORMAL`
        public static var isNormal: Self { .init(rawValue: .init(FILE_ATTRIBUTE_NORMAL)) }
        /// `FILE_ATTRIBUTE_TEMPORARY`
        public static var isTemporary: Self { .init(rawValue: .init(FILE_ATTRIBUTE_TEMPORARY)) }
        /// `FILE_ATTRIBUTE_SPARSE_FILE`
        public static var isSparseFile: Self { .init(rawValue: .init(FILE_ATTRIBUTE_SPARSE_FILE)) }
        /// `FILE_ATTRIBUTE_REPARSE_POINT`
        public static var isReparsePoint: Self { .init(rawValue: .init(FILE_ATTRIBUTE_REPARSE_POINT)) }
        /// `FILE_ATTRIBUTE_COMPRESSED`
        public static var isCompressed: Self { .init(rawValue: .init(FILE_ATTRIBUTE_COMPRESSED)) }
        /// `FILE_ATTRIBUTE_OFFLINE`
        public static var isOffline: Self { .init(rawValue: .init(FILE_ATTRIBUTE_OFFLINE)) }
        /// `FILE_ATTRIBUTE_NOT_CONTENT_INDEXED`
        public static var isNotContentIndexed: Self { .init(rawValue: .init(FILE_ATTRIBUTE_NOT_CONTENT_INDEXED)) }
        /// `FILE_ATTRIBUTE_ENCRYPTED`
        public static var isEncrypted: Self { .init(rawValue: .init(FILE_ATTRIBUTE_ENCRYPTED)) }
        /// `FILE_ATTRIBUTE_INTEGRITY_STREAM`
        public static var isIntegrityStream: Self { .init(rawValue: .init(FILE_ATTRIBUTE_INTEGRITY_STREAM)) }
        /// `FILE_ATTRIBUTE_VIRTUAL`
        public static var isVirtual: Self { .init(rawValue: .init(FILE_ATTRIBUTE_VIRTUAL)) }
        /// `FILE_ATTRIBUTE_NO_SCRUB_DATA`
        public static var isNoScrubData: Self { .init(rawValue: .init(FILE_ATTRIBUTE_NO_SCRUB_DATA)) }
        /// `FILE_ATTRIBUTE_PINNED`
        public static var isPinned: Self { .init(rawValue: .init(FILE_ATTRIBUTE_PINNED)) }
        /// `FILE_ATTRIBUTE_UNPINNED`
        public static var isUnpinned: Self { .init(rawValue: .init(FILE_ATTRIBUTE_UNPINNED)) }
        /// `FILE_ATTRIBUTE_RECALL_ON_OPEN`
        public static var recallOnOpen: Self { .init(rawValue: .init(FILE_ATTRIBUTE_RECALL_ON_OPEN)) }
        /// `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`
        public static var recallOnDataAccess: Self { .init(rawValue: .init(FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS)) }

        #else

        /// Creates an empty set of attributes.
        @inlinable
        public init() {}

        /// `FILE_ATTRIBUTE_READONLY`
        public static var isReadOnly: Self { .init() }
        /// `FILE_ATTRIBUTE_HIDDEN`
        public static var isHidden: Self { .init() }
        /// `FILE_ATTRIBUTE_SYSTEM`
        public static var isSystem: Self { .init() }
        /// `FILE_ATTRIBUTE_DIRECTORY`
        public static var isDirectory: Self { .init() }
        /// `FILE_ATTRIBUTE_ARCHIVE`
        ///
        /// The item needs to be archived. The file system sets it when a file changes, and backup tools clear it.
        ///
        /// - Attention: This attribute means the opposite of ``PlatformFileAttributes/BSD/isArchived`` on Darwin and the BSD
        ///   platforms.
        public static var isArchive: Self { .init() }
        /// `FILE_ATTRIBUTE_DEVICE`
        public static var isDevice: Self { .init() }
        /// `FILE_ATTRIBUTE_NORMAL`
        public static var isNormal: Self { .init() }
        /// `FILE_ATTRIBUTE_TEMPORARY`
        public static var isTemporary: Self { .init() }
        /// `FILE_ATTRIBUTE_SPARSE_FILE`
        public static var isSparseFile: Self { .init() }
        /// `FILE_ATTRIBUTE_REPARSE_POINT`
        public static var isReparsePoint: Self { .init() }
        /// `FILE_ATTRIBUTE_COMPRESSED`
        public static var isCompressed: Self { .init() }
        /// `FILE_ATTRIBUTE_OFFLINE`
        public static var isOffline: Self { .init() }
        /// `FILE_ATTRIBUTE_NOT_CONTENT_INDEXED`
        public static var isNotContentIndexed: Self { .init() }
        /// `FILE_ATTRIBUTE_ENCRYPTED`
        public static var isEncrypted: Self { .init() }
        /// `FILE_ATTRIBUTE_INTEGRITY_STREAM`
        public static var isIntegrityStream: Self { .init() }
        /// `FILE_ATTRIBUTE_VIRTUAL`
        public static var isVirtual: Self { .init() }
        /// `FILE_ATTRIBUTE_NO_SCRUB_DATA`
        public static var isNoScrubData: Self { .init() }
        /// `FILE_ATTRIBUTE_PINNED`
        public static var isPinned: Self { .init() }
        /// `FILE_ATTRIBUTE_UNPINNED`
        public static var isUnpinned: Self { .init() }
        /// `FILE_ATTRIBUTE_RECALL_ON_OPEN`
        public static var recallOnOpen: Self { .init() }
        /// `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`
        public static var recallOnDataAccess: Self { .init() }

        #endif

    }

}

#if canImport(WinSDK)
extension PlatformFileAttributes.Windows: NativePlatformSpecificFlagsProtocol {}
#else
extension PlatformFileAttributes.Windows: UnavailablePlatformSpecificFlagsProtocol {}
#endif



extension PlatformFileAttributes {

    /// Creates attributes from the file attributes (`FILE_ATTRIBUTE_*`) on Windows.
    #if !canImport(WinSDK)
    @available(*, unavailable, message: "Only available on Windows")
    #endif
    @inlinable
    public static func windows(_ attributes: Windows) -> Self {
        #if canImport(WinSDK)
        .init(unsafeRawValue: attributes.rawValue)
        #else
        fatalError()
        #endif
    }

    /// The file attributes (`FILE_ATTRIBUTE_*`) on Windows, or `nil` on any other platform.
    ///
    /// Setting it replaces all the attributes. On any other platform, setting it has no effect. Setting it to `nil` has
    /// no effect on any platform.
    @inlinable
    public var windows: Windows? {
        get {
            #if canImport(WinSDK)
            .init(rawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if canImport(WinSDK)
            if let newValue {
                self = .init(unsafeRawValue: newValue.rawValue)
            }
            #endif
        }
    }

}



#if canImport(WinSDK)

extension PlatformFileAttributes {

    // Win32 uses FILE_ATTRIBUTE_NORMAL to represent an otherwise empty attribute
    // set, while a zero FILE_BASIC_INFO value means that attributes are unchanged.
    package var normalized: Self {
        guard !isEmpty else { return .windows(.isNormal) }
        var normalized = self
        if normalized != .windows(.isNormal) {
            normalized.remove(.windows(.isNormal))
        }
        return normalized
    }


    @usableFromInline
    static var _allWithNameAsArray: [(PlatformFileAttributes, StaticString)]? {
        [
            (.windows(.isReadOnly), "isReadOnly"), (.windows(.isHidden), "isHidden"),
            (.windows(.isSystem), "isSystem"), (.windows(.isDirectory), "isDirectory"),
            (.windows(.isArchive), "isArchive"), (.windows(.isDevice), "isDevice"),
            (.windows(.isNormal), "isNormal"), (.windows(.isTemporary), "isTemporary"),
            (.windows(.isSparseFile), "isSparseFile"), (.windows(.isReparsePoint), "isReparsePoint"),
            (.windows(.isCompressed), "isCompressed"), (.windows(.isOffline), "isOffline"),
            (.windows(.isNotContentIndexed), "isNotContentIndexed"), (.windows(.isEncrypted), "isEncrypted"),
            (.windows(.isIntegrityStream), "isIntegrityStream"), (.windows(.isVirtual), "isVirtual"),
            (.windows(.isNoScrubData), "isNoScrubData"), (.windows(.isPinned), "isPinned"),
            (.windows(.isUnpinned), "isUnpinned"), (.windows(.recallOnOpen), "recallOnOpen"),
            (.windows(.recallOnDataAccess), "recallOnDataAccess")
        ]
    }
    static var _all: Self {
        .windows([
            .isReadOnly, .isHidden, .isSystem, .isDirectory, .isArchive, .isDevice, .isNormal, .isTemporary,
            .isSparseFile, .isReparsePoint, .isCompressed, .isOffline, .isNotContentIndexed, .isEncrypted,
            .isIntegrityStream, .isVirtual, .isNoScrubData, .isPinned, .isUnpinned, .recallOnOpen, .recallOnDataAccess
        ])
    }

}



extension PlatformFileAttributes {

    @inlinable
    var _isReadOnly: Bool? {
        get { contains(.windows(.isReadOnly)) }
        set {
            switch newValue {
                case true: insert(.windows(.isReadOnly))
                case false: remove(.windows(.isReadOnly))
                case .none: break
            }
        }
    }

    @inlinable
    var _isHidden: Bool? {
        get { contains(.windows(.isHidden)) }
        set {
            switch newValue {
                case true: insert(.windows(.isHidden))
                case false: remove(.windows(.isHidden))
                case .none: break
            }
        }
    }

    @inlinable
    var _isCompressed: Bool? {
        contains(.windows(.isCompressed))
    }

    @inlinable
    var _isEncrypted: Bool? {
        contains(.windows(.isEncrypted))
    }

}

#endif
