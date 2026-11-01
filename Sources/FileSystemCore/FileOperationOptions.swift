import SystemPackage
import PlatformCLib


/// A namespace for options used in file system operations.
public enum FileOperationOptions {

    /// Options for creating a file when opening a handle for writing 
    public enum CreateFile: Sendable {
        /// Never create a file. Open existing and fail if not exist.
        case never
        /// Create a file if it does not exist, and open it if it exists.
        case createIfMissing
        /// Create a file if it does not exist, and fail if it exists.
        case assertMissing
    }


    /// Options for opening a file handle for reading
    public struct OpenForReading: Sendable {

        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool


        public init(noFollow: Bool = false, closeOnExec: Bool = true) {
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }

    }


    /// Options for opening a file handle for streaming style operations
    public struct OpenForStreaming: Sendable {

        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool


        public init(noFollow: Bool = false, closeOnExec: Bool = true) {
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }

    }


    /// Options for opening a file handle to a directory
    public struct OpenForDirectory: Sendable {

        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool


        public init(noFollow: Bool = false, closeOnExec: Bool = true) {
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }

    }


    /// Options for opening a file handle for writing`
    public struct OpenForWriting: Sendable {

        /// Options for file creation
        public var createFile: CreateFile
        /// Whether to truncate the file contents after opening it
        public var truncate: Bool 
        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool

        public init(
            createFile: CreateFile = .never, 
            truncate: Bool = false, 
            noFollow: Bool = false, 
            closeOnExec: Bool = true
        ) {
            self.createFile = createFile
            self.truncate = truncate
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }


        
        /// Option builder for creating a new file for writing
        /// 
        /// - Parameter replaceExisting: If `true`, exising file will be truncated. 
        ///                              If `false`, the open will fail if the file already exists.
        /// - Parameter noFollow: If `true`, the open will fail if the final path component is a symbolic link. 
        ///                       If `false`, the open will follow the symbolic link to its target
        /// - Parameter closeOnExec: Whether the opened file handle should be automatically closed in the forked child process
        public static func newFile(
            replaceExisting: Bool = true, 
            noFollow: Bool = false, 
            closeOnExec: Bool = true
        ) -> OpenForWriting {
            if replaceExisting {
                .init(createFile: .createIfMissing, truncate: true, noFollow: noFollow, closeOnExec: closeOnExec)
            } else {
                .init(createFile: .assertMissing, truncate: false, noFollow: noFollow, closeOnExec: closeOnExec)
            }
        }

        
        /// Option builder for editing an existing file
        /// - Parameters:
        ///   - createIfMissing: If `true`, the file will be created if it does not exist. 
        ///                      If `false`, the open will fail if the file does not exist.
        ///   - truncate: If `true`, the file will be truncated after opening it.
        ///               If `false`, the file will be opened without truncation.
        ///   - noFollow: If `true`, the open will fail if the final path component is a symbolic link.
        ///               If `false`, the open will follow the symbolic link to its target.
        ///   - closeOnExec: Whether the opened file handle should be automatically closed in the forked child process
        public static func editFile(
            createIfMissing: Bool = true, 
            truncate: Bool = false, 
            noFollow: Bool = false, 
            closeOnExec: Bool = true
        ) -> OpenForWriting {
            .init(
                createFile: createIfMissing ? .createIfMissing : .never, 
                truncate: truncate, 
                noFollow: noFollow, 
                closeOnExec: closeOnExec
            )
        }

    }


    /// Options for handling symbolic links during file copy
    public enum CopyItemSymlinkOption: Sendable, Equatable, Hashable {
        /// Copy the symbolic link itself
        case copyLink
        /// Copy the target of the symbolic link
        case copyTarget
    }


    /// Options for handling existing target during file copy
    public enum CopyTargetExistOption: Sendable, Equatable, Hashable {
        /// Fail the copy operation if the target already exists
        case error
        /// Overwrite the existing target if it exists
        case overwrite
        /// Skip the copy operation if the target already exists
        case skip
    }


    /// Options for copying metadata of a file or directory
    ///
    /// Selects which metadata a copy takes over from each source item. The selected metadata is written to the
    /// copy as far as the platform supports it.
    public struct MetadataCopyOptions: OptionSet, Sendable, Hashable {
        /// The raw bit mask of the options
        public let rawValue: Int32
        /// Creates options from a raw bit mask
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        /// Whether to copy the permissions (Posix permissions or Windows DACL) of the source file
        public static let permissions: MetadataCopyOptions = .init(rawValue: 1 << 0)
        /// Whether to copy the access time of the source file
        private static let accessTime: MetadataCopyOptions = .init(rawValue: 1 << 1)
        /// Whether to copy the modification time of the source file
        private static let modificationTime: MetadataCopyOptions = .init(rawValue: 1 << 2)
        /// Whether to copy the creation time of the source file
        private static let creationTime: MetadataCopyOptions = .init(rawValue: 1 << 3)
        /// Whether to copy the file attributes of the source file
        ///
        /// These are the file flags on Apple platforms and the BSDs, the inode flags on Linux and Android, and the
        /// file attributes (such as read-only and hidden) on Windows.
        public static let attributes: MetadataCopyOptions = .init(rawValue: 1 << 4)
        /// Whether to copy the extended attributes of the source file
        ///
        /// On Windows, a directory copied into an existing one replaces the extended attributes of the same name and
        /// keeps the others.
        public static let extendedAttributes: MetadataCopyOptions = .init(rawValue: 1 << 5)
        /// Whether to copy the ownership (user and group) of the source file
        ///
        /// - Note: Ownership is not copied yet, so this option currently has no effect.
        public static let ownership: MetadataCopyOptions = .init(rawValue: 1 << 6)

        /// Whether to copy the Darwin ACL of the source file (only applicable on Apple platforms)
        ///
        /// - Attention: The ACL is copied only when ``permissions`` is selected as well.
        public static let darwinACL: MetadataCopyOptions = .init(rawValue: 1 << 7)

        /// Whether to copy the timestamps (creation, modification, access) of the source file
        ///
        /// - Attention: The creation time cannot be set on Linux and Android, so only the other two are copied
        ///   there.
        public static var timestamps: MetadataCopyOptions { [.accessTime, .modificationTime, .creationTime] }
        /// Every option: ``default`` plus ``ownership``
        public static var all: MetadataCopyOptions { 
            [.permissions, .timestamps, .attributes, .extendedAttributes, .ownership, .darwinACL] 
        }
        /// The options used when none are given: ``permissions``, ``timestamps``, ``attributes``,
        /// ``extendedAttributes`` and ``darwinACL``
        public static var `default`: MetadataCopyOptions { 
            [.permissions, .timestamps, .attributes, .extendedAttributes, .darwinACL] 
        }
    }


    /// Options for copying a file or directory
    public struct CopyItemOptions: Sendable, Equatable, Hashable {

        /// The behavior when the target already exists
        public var existingTarget: CopyTargetExistOption
        /// The behavior for handling the root symbolic links during the copy operation
        /// 
        /// - Note:
        ///   This option applies only to the root symbolic link in an recursive copy operation.
        ///   Links encountered when copying the children of a directory will not be affected
        public var symlinkOption: CopyItemSymlinkOption

        /// The metadata to copy from each source item to its copy
        public var metadataCopyOptions: MetadataCopyOptions

        /// Whether to preserve the access time of the source file when copying 
        /// 
        /// - Attention:
        ///   On Linux, trying to restore the access time of a file cause the change time to be updated.
        public var preserveSrcAccessTime: Bool

        /// Whether to preserve the exact DACL of the source file when copying on Windows
        /// 
        /// If set to `true`, the copied file at the destination will have exactly the same DACL as the source file
        /// without being affected by the inherited ACEs from the parent directory. Inherited ACEs at the source 
        /// file will also be copied.
        /// 
        /// If set to `false`, only the non-inherited ACEs of the source file will be copied to the destination, and 
        /// the destination file will also inherit ACEs from its own parent directory. 
        /// 
        /// - Note: This option is only applicable on Windows, and only when ``metadataCopyOptions`` contains
        ///   ``MetadataCopyOptions/permissions``
        public var windowsPreserveExactDacl: Bool

        /// Whether to copy the alternate data streams (named data streams) of files, directories and symbolic links
        /// on Windows, such as the `Zone.Identifier` stream that marks a file as downloaded
        ///
        /// A symbolic link gets the streams of the link itself, not those of its target. A directory copied into an
        /// existing one replaces the streams of the same name and keeps the others. The streams of an encrypted
        /// directory or symbolic link are not copied, which is reported once: nothing would encrypt them on the
        /// destination.
        ///
        /// A stream that cannot be copied is reported with the operation
        /// ``RecursiveCopyResult/ItemOperation/copyAlternateDataStreams`` and left out; the item itself is still
        /// copied. Destinations whose file system has no named streams get none.
        ///
        /// - Note: This option is only applicable on Windows.
        public var windowsCopyAlternateDataStreams: Bool

        package var hasMetadataToCopy: Bool {
            #if canImport(Darwin) || canImport(WinSDK)
            return !metadataCopyOptions.subtracting(.darwinACL).isEmpty
            #else
            return !metadataCopyOptions.subtracting([.darwinACL, .extendedAttributes]).isEmpty
            #endif
        }

        /// Creates options for copying a file or directory
        /// - Parameters:
        ///   - existingTarget: The behavior when the target already exists
        ///   - symlinkOption: The behavior for handling the root symbolic link
        ///   - metadataCopyOptions: The metadata to copy from each source item to its copy
        ///   - preserveSrcAccessTime: Whether to preserve the access time of the source file when copying
        ///   - windowsPreserveExactDacl: Whether to preserve the exact DACL of the source file when copying on Windows
        ///   - windowsCopyAlternateDataStreams: Whether to copy the alternate data streams of files, directories and
        ///     symbolic links on Windows
        public init(
            existingTarget: CopyTargetExistOption = .overwrite, 
            symlinkOption: CopyItemSymlinkOption = .copyLink, 
            metadataCopyOptions: MetadataCopyOptions = .default,
            preserveSrcAccessTime: Bool = false, 
            windowsPreserveExactDacl: Bool = false,
            windowsCopyAlternateDataStreams: Bool = true
        ) {
            self.existingTarget = existingTarget
            self.symlinkOption = symlinkOption
            self.metadataCopyOptions = metadataCopyOptions
            self.preserveSrcAccessTime = preserveSrcAccessTime
            self.windowsPreserveExactDacl = windowsPreserveExactDacl
            self.windowsCopyAlternateDataStreams = windowsCopyAlternateDataStreams
        }

    }


    /// Options for traversing a directory
    public struct DirectoryTraversalOption: OptionSet, Sendable {
        public let rawValue: Int32
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        /// Whether to include the `.` and `..` entries in the traversal results
        public static let includeDotEntries: DirectoryTraversalOption = .init(rawValue: 1 << 0)
        // TODO: Add more options if needed
    }


    /// Options for seeking within a file
    public enum SeekWhence: CInt {

        /// Seek relative to the beginning of the file
        case beginning
        /// Seek relative to the current position in the file
        case current
        /// Seek relative to the end of the file
        case end

        public var rawValue: CInt {
            #if canImport(WinSDK)
            switch self {
                case .beginning: WinSDK.FILE_BEGIN
                case .current: WinSDK.FILE_CURRENT
                case .end: WinSDK.FILE_END
            }
            #else 
            switch self {
                case .beginning: SEEK_SET
                case .current: SEEK_CUR
                case .end: SEEK_END
            }
            #endif
        }

        public init?(rawValue: CInt) {
            #if canImport(WinSDK)
            switch rawValue {
                case WinSDK.FILE_BEGIN: self = .beginning
                case WinSDK.FILE_CURRENT: self = .current
                case WinSDK.FILE_END: self = .end
                default: return nil
            }
            #else 
            switch rawValue {
                case SEEK_SET: self = .beginning
                case SEEK_CUR: self = .current
                case SEEK_END: self = .end
                default: return nil
            }
            #endif
        }
        
    }
    
    
    /// Generic file access modes
    public struct FileAccessMode: OptionSet, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) {
            self.rawValue = rawValue
        }
        /// Access mode for reading
        public static let read: FileAccessMode = .init(rawValue: 1 << 0)
        /// Access mode for writing
        public static let write: FileAccessMode = .init(rawValue: 1 << 1)
        /// Access mode for executing
        public static let execute: FileAccessMode = .init(rawValue: 1 << 2)
    }


    /// Options of access permissions for accessing metadata from a file handle
    /// 
    /// - Note: This option is currently only useful on Windows
    public struct MetadataHandleAccess: OptionSet, Sendable {
        public let accessMask: WindowsAccessMask
        public var rawValue: WindowsAccessMask.RawValue {
            accessMask.rawValue
        }
        public init(rawValue: WindowsAccessMask.RawValue) {
            self.accessMask = .init(rawValue: rawValue)
        }
        init(accessMask: WindowsAccessMask) {
            self.accessMask = accessMask
        }
        public enum Windows {
            /// Access mode for reading file attributes
            public static var readAttributes: MetadataHandleAccess { .init(accessMask: .readAttributes) }
            /// Access mode for reading file security descriptor
            public static var readControl: MetadataHandleAccess { .init(accessMask: .readControl) }
            /// Access mode for writing file attributes
            public static var writeAttributes: MetadataHandleAccess { .init(accessMask: .writeAttributes) }
            /// Access mode for writing file security descriptor
            public static var writeDAC: MetadataHandleAccess { .init(accessMask: .writeDAC) }
            /// Access mode for writing file owner
            public static var writeOwner: MetadataHandleAccess { .init(accessMask: .writeOwner) }
            /// Access mode for reading and writing SACL
            public static var accessSystemSecurity: MetadataHandleAccess { .init(accessMask: .accessSystemSecurity) }
        }
        /// Option namespace for Windows
        public static var windows: Windows.Type { Windows.self }
    }


    #if canImport(WinSDK)
    /// Members of a Windows security descriptor
    public struct WindowsSecurityInfoMembers: Sendable, OptionSet {
        public let rawValue: DWORD
        public init(rawValue: DWORD) {
            self.rawValue = rawValue
        }
        /// Owner of the file
        public static let owner: Self = .init(rawValue: .init(OWNER_SECURITY_INFORMATION))
        /// Group of the file
        public static let group: Self = .init(rawValue: .init(GROUP_SECURITY_INFORMATION))
        /// DACL of the file
        public static let dacl: Self = .init(rawValue: .init(DACL_SECURITY_INFORMATION))
        /// SACL of the file
        public static let sacl: Self = .init(rawValue: .init(SACL_SECURITY_INFORMATION))
        /// All members of the security descriptor
        public static var all: Self { [.owner, .group, .dacl, .sacl] }
        /// All members of the security descriptor excluding SACL
        public static var allExceptSacl: Self { [.owner, .group, .dacl] }
    }

    /// Options for updating the DACL / SACL of a file on Windows
    public enum WindowsAclUpdateRequest: ~Escapable, Sendable {
        /// Replace the existing DACL / SACL with the provided one
        case replace(WindowsRawAcl.View)
        /// Remove the existing DACL / SACL (i.e.: make it NULL ACL)
        case remove
        /// Do not change the existing DACL / SACL
        case noChange

        /// Replace the existing DACL / SACL with the provided one
        @_lifetime(borrow acl)
        public static func replace(_ acl: borrowing WindowsRawAcl) -> Self {
            .replace(acl.view)
        }

        /// Replace the existing DACL / SACL with the provided one
        @_lifetime(copy acl)
        public static func replace(_ acl: WindowsRawAclStateView) -> Self {
            switch acl {
                case .acl(let view, _):  .replace(view)
                case .absent, .null:     .remove
            }
        }

        package var aclView: WindowsRawAcl.View? {
            @_lifetime(copy self)
            get {
                switch consume self {
                    case .replace(let acl): acl
                    case .remove:           nil
                    case .noChange:         nil
                }
            }
        }
    }
    #else
    /// Options for Poll events to monitored on a noblocking file handle
    public struct PosixPollEventToMonitor: OptionSet, Sendable {

        public let rawValue: Int16

        public init(rawValue: Int16) {
            self.rawValue = rawValue
        }

        /// Monitor for read events
        public static let read: PosixPollEventToMonitor = .init(rawValue: Int16(POLLIN))
        /// Monitor for write events
        public static let write: PosixPollEventToMonitor = .init(rawValue: Int16(POLLOUT))
        /// Monitor for both read and write events
        public static let readWrite: PosixPollEventToMonitor = [.read, .write]

    }
    #endif 

}



extension FileOperationOptions {

    public protocol RecursiveCopyErrorStrategyProtocol {
        associatedtype Returned
        associatedtype ThrowedError: Error
        func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool)
        func reportResult(_ result: RecursiveCopyResult) throws(ThrowedError) -> Returned
    }


    public struct RecursiveCopyAbortOnErrorStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            return (collectError: true, abort: true)
        }
        public func reportResult(_ result: RecursiveCopyResult) throws(PlatformError) -> Void {
            if result.operationCancelled {
                assert(result.itemErrors == nil, "Abort on error strategy should not have an error report when cancelled")
                throw .taskCancelled(operation: .recursiveCopy(srcRootPath: result.srcRootPath, dstRootPath: result.dstRootPath))
            }
            guard let errorReport = result.makeItemErrorReport() else { return } 
            assert(errorReport.errors.count == 1, "Abort on error strategy should only have one error in the report")
            let error = errorReport.errors.first
            throw .init(
                systemCode: error.systemCode, 
                kind: error.kind,
                operation: .copy(
                    srcPath: errorReport.srcRootPath.appending(error.itemRelativePath.components), 
                    dstPath: errorReport.dstRootPath.appending(error.itemRelativePath.components)
                )
            )!
        }
    }


    public struct RecursiveCopyCollectAndThrowStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            return (collectError: true, abort: false)
        }
        public func reportResult(_ result: RecursiveCopyResult) throws(PlatformError) -> Void {
            try result.throwOnErrorOrCancelled()
        }
    }


    public struct RecursiveCopyCollectAndReturnStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            return (collectError: true, abort: false)
        }
        public func reportResult(_ result: RecursiveCopyResult) throws(Never) -> RecursiveCopyResult {
            return result
        }
    }


    public struct RecursiveCopyIgnoreAllStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            return (collectError: false, abort: false)
        }
        public func reportResult(_ result: RecursiveCopyResult) throws(PlatformError) -> Void {
            assert(result.itemErrors == nil, "Ignore all strategy should not have an error report")
            try result.throwOnErrorOrCancelled()
        }
    }

}



extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyAbortOnErrorStrategy {
    /// Strategy that aborts the whole copy process on the first error and throw that error as a 
    /// ``PlatformError``.
    /// 
    /// | Is Cancelled | Has Errors | PlatformError.kind | PlatformError.underlyingError |
    /// | --- | --- | --- | --- |
    /// | true | false | ``PlatformErrorKind/cancelled`` | [`CancellationError`] |
    /// | false | true | ``PlatformErrorKind/unknown`` | ``LowLevelError`` (the error that causes the abort) |
    /// 
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var abortOnError: FileOperationOptions.RecursiveCopyAbortOnErrorStrategy { .init() }
}


extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyCollectAndThrowStrategy {
    /// Strategy that continues the copy process on errors, collects all of them and throws them as a single 
    /// ``PlatformError``.
    /// 
    /// | Is Cancelled | Has Errors | PlatformError.kind | PlatformError.underlyingError |
    /// | --- | --- | --- | --- |
    /// | true | false | ``PlatformErrorKind/cancelled`` | [`CancellationError`] |
    /// | true | true | ``PlatformErrorKind/cancelled`` | ``RecursiveCopyResult/ItemErrorReport`` (with all collected errors) |
    /// | false | true | ``PlatformErrorKind/unknown`` | ``RecursiveCopyResult/ItemErrorReport`` (with all collected errors) |
    /// 
    /// - Note: If the operation is cancelled, the copy process will not continue.
    /// 
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var collectAndThrow: FileOperationOptions.RecursiveCopyCollectAndThrowStrategy { .init() }
}


extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyCollectAndReturnStrategy {
    /// Strategy that continues the copy process on errors, collects all of them and returns them as a 
    /// ``RecursiveCopyResult``.
    /// 
    /// - Note: If the operation is cancelled, the copy process will not continue.
    public static var collectAndReturn: FileOperationOptions.RecursiveCopyCollectAndReturnStrategy { .init() }
}


extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyIgnoreAllStrategy {
    /// Strategy that ignores all errors and continues the copy process.
    /// 
    /// - Note: If the operation is cancelled, the copy process will not continue and throw a ``PlatformError`` 
    ///   with kind ``PlatformErrorKind/cancelled`` and underlying error [`CancellationError`]. This is the
    ///   only case where this strategy will throw an error.
    /// 
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var ignoreAll: FileOperationOptions.RecursiveCopyIgnoreAllStrategy { .init() }
}
