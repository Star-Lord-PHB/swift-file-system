import PlatformCLib


extension PlatformFileAttributes {

    /// The file attributes (`FILE_ATTRIBUTE_*`) on Windows.
    ///
    /// On any other platform, it never holds an attribute.
    public struct Windows: PlatformSpecificFlagsProtocol {

        public typealias RawValue = PlatformInteropTypes.FileAttribute

        public let unsafeRawValue: RawValue?

        @inlinable
        public init(unsafeRawValue: RawValue?) {
            #if canImport(WinSDK)
            self.unsafeRawValue = unsafeRawValue
            #else
            self.unsafeRawValue = nil
            #endif
        }

        #if canImport(WinSDK)

        /// `FILE_ATTRIBUTE_READONLY`
        @inlinable public static var isReadOnly: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_READONLY)) }
        /// `FILE_ATTRIBUTE_HIDDEN`
        @inlinable public static var isHidden: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_HIDDEN)) }
        /// `FILE_ATTRIBUTE_SYSTEM`
        @inlinable public static var isSystem: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_SYSTEM)) }
        /// `FILE_ATTRIBUTE_DIRECTORY`
        @inlinable public static var isDirectory: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_DIRECTORY)) }
        /// `FILE_ATTRIBUTE_ARCHIVE`
        ///
        /// The item needs to be archived. The file system sets it when a file changes, and backup tools clear it.
        ///
        /// - Attention: This attribute means the opposite of ``PlatformFileAttributes/BSD/isArchived`` on Darwin and the BSD
        ///   platforms.
        @inlinable public static var isArchive: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_ARCHIVE)) }
        /// `FILE_ATTRIBUTE_DEVICE`
        @inlinable public static var isDevice: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_DEVICE)) }
        /// `FILE_ATTRIBUTE_NORMAL`
        @inlinable public static var isNormal: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_NORMAL)) }
        /// `FILE_ATTRIBUTE_TEMPORARY`
        @inlinable public static var isTemporary: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_TEMPORARY)) }
        /// `FILE_ATTRIBUTE_SPARSE_FILE`
        @inlinable public static var isSparseFile: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_SPARSE_FILE)) }
        /// `FILE_ATTRIBUTE_REPARSE_POINT`
        @inlinable public static var isReparsePoint: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_REPARSE_POINT)) }
        /// `FILE_ATTRIBUTE_COMPRESSED`
        @inlinable public static var isCompressed: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_COMPRESSED)) }
        /// `FILE_ATTRIBUTE_OFFLINE`
        @inlinable public static var isOffline: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_OFFLINE)) }
        /// `FILE_ATTRIBUTE_NOT_CONTENT_INDEXED`
        @inlinable public static var isNotContentIndexed: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_NOT_CONTENT_INDEXED)) }
        /// `FILE_ATTRIBUTE_ENCRYPTED`
        @inlinable public static var isEncrypted: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_ENCRYPTED)) }
        /// `FILE_ATTRIBUTE_INTEGRITY_STREAM`
        @inlinable public static var isIntegrityStream: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_INTEGRITY_STREAM)) }
        /// `FILE_ATTRIBUTE_VIRTUAL`
        @inlinable public static var isVirtual: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_VIRTUAL)) }
        /// `FILE_ATTRIBUTE_NO_SCRUB_DATA`
        @inlinable public static var isNoScrubData: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_NO_SCRUB_DATA)) }
        /// `FILE_ATTRIBUTE_PINNED`
        @inlinable public static var isPinned: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_PINNED)) }
        /// `FILE_ATTRIBUTE_UNPINNED`
        @inlinable public static var isUnpinned: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_UNPINNED)) }
        /// `FILE_ATTRIBUTE_RECALL_ON_OPEN`
        @inlinable public static var recallOnOpen: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_RECALL_ON_OPEN)) }
        /// `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`
        @inlinable public static var recallOnDataAccess: Self { .init(unsafeRawValue: .init(FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS)) }

        #else

        /// `FILE_ATTRIBUTE_READONLY`
        @inlinable public static var isReadOnly: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_HIDDEN`
        @inlinable public static var isHidden: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_SYSTEM`
        @inlinable public static var isSystem: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_DIRECTORY`
        @inlinable public static var isDirectory: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_ARCHIVE`
        ///
        /// The item needs to be archived. The file system sets it when a file changes, and backup tools clear it.
        ///
        /// - Attention: This attribute means the opposite of ``PlatformFileAttributes/BSD/isArchived`` on Darwin and the BSD
        ///   platforms.
        @inlinable public static var isArchive: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_DEVICE`
        @inlinable public static var isDevice: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_NORMAL`
        @inlinable public static var isNormal: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_TEMPORARY`
        @inlinable public static var isTemporary: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_SPARSE_FILE`
        @inlinable public static var isSparseFile: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_REPARSE_POINT`
        @inlinable public static var isReparsePoint: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_COMPRESSED`
        @inlinable public static var isCompressed: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_OFFLINE`
        @inlinable public static var isOffline: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_NOT_CONTENT_INDEXED`
        @inlinable public static var isNotContentIndexed: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_ENCRYPTED`
        @inlinable public static var isEncrypted: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_INTEGRITY_STREAM`
        @inlinable public static var isIntegrityStream: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_VIRTUAL`
        @inlinable public static var isVirtual: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_NO_SCRUB_DATA`
        @inlinable public static var isNoScrubData: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_PINNED`
        @inlinable public static var isPinned: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_UNPINNED`
        @inlinable public static var isUnpinned: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_RECALL_ON_OPEN`
        @inlinable public static var recallOnOpen: Self { .init(unsafeRawValue: nil) }
        /// `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`
        @inlinable public static var recallOnDataAccess: Self { .init(unsafeRawValue: nil) }

        #endif

    }

}



extension PlatformFileAttributes {

    /// Creates attributes from the file attributes (`FILE_ATTRIBUTE_*`) on Windows.
    #if !canImport(WinSDK)
    @available(*, unavailable, message: "Only available on Windows")
    #endif
    @inlinable
    public static func windows(_ attributes: Windows) -> Self {
        .init(unsafeRawValue: attributes.unsafeRawValue ?? 0)
    }

    /// The file attributes (`FILE_ATTRIBUTE_*`) on Windows, or `nil` on any other platform.
    ///
    /// Setting it replaces all the attributes. On any other platform, setting it has no effect. Setting it to `nil` has
    /// no effect on any platform.
    @inlinable
    public var windows: Windows? {
        get {
            #if canImport(WinSDK)
            .init(unsafeRawValue: rawValue)
            #else
            nil
            #endif
        }
        set {
            #if canImport(WinSDK)
            if let newRawValue = newValue?.unsafeRawValue {
                self = .init(unsafeRawValue: newRawValue)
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
    @usableFromInline static let _all: Self = .windows([
        .isReadOnly, .isHidden, .isSystem, .isDirectory, .isArchive, .isDevice, .isNormal, .isTemporary,
        .isSparseFile, .isReparsePoint, .isCompressed, .isOffline, .isNotContentIndexed, .isEncrypted,
        .isIntegrityStream, .isVirtual, .isNoScrubData, .isPinned, .isUnpinned, .recallOnOpen, .recallOnDataAccess
    ])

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
