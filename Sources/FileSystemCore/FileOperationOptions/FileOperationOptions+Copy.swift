import SystemPackage



extension FileOperationOptions {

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
        ///
        /// On POSIX platforms, the set-user-ID and set-group-ID bits of the source run its programs as its owner and
        /// group, so the copy only gets them when it gets that owner and group as well: with ``ownership`` selected
        /// too, and only once the owner and group written to the copy read back as those of the source. Otherwise
        /// they are left out, which is not reported. The sticky bit goes with the permissions.
        ///
        /// A directory may have set-ID bits of its own, which do not come from its source: the set-group-ID a new
        /// directory inherits from its parent, and those of an existing directory copied into. They are kept unless
        /// the set-ID bits of the source replace them.
        ///
        /// A special bit the system does not let the process set is left out, the other bits being written, and is
        /// reported with ``RecursiveCopyResult/ItemOperation/copyPermissions``: a set-group-ID for a group the process
        /// is not in, or a sticky bit on a file of the BSDs. So is an existing directory losing one of its own set-ID
        /// bits; a new directory losing the one it inherits is not reported. Where the permissions cannot be written at
        /// all, which is reported as well, a new item keeps those it was created with, and an existing directory those
        /// it has.
        ///
        /// - Attention: With the default ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow``
        ///   strategy, a copy that cannot set some special bit throws once it has finished: for example ``all`` copying
        ///   a set-group-ID item whose group the process is not in, or ``default`` copying into an existing
        ///   set-group-ID directory whose group the process is not in, with other permissions than its source. With
        ///   ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/abortOnError``, such a file is not copied.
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
        /// keeps the others. On Apple platforms it replaces the whole set: the existing directory loses the extended
        /// attributes its source does not have.
        public static let extendedAttributes: MetadataCopyOptions = .init(rawValue: 1 << 5)
        /// Whether to copy the ownership (user and group) of the source file
        ///
        /// Only what differs is written, and the owner and group written are read back. On POSIX platforms, an existing
        /// directory copied into gets the owner and group of its source as well; on Windows it keeps its own, as it
        /// keeps its own DACL.
        ///
        /// Giving an item another owner usually takes privileges, and on POSIX platforms so does a group the process is
        /// not in. On Windows any group can be written, but an owner other than the user of the process, or a group it
        /// may assign as owner (Administrators for an elevated process), takes `SeRestorePrivilege` enabled, which the
        /// copy does not do itself. Writing either takes `WRITE_OWNER`, which the copy asks for when it creates an item:
        /// an inheritable OWNER RIGHTS entry of the destination directory that does not grant it takes it away from the
        /// new item, and a volume may refuse it (a mounted VHD, to a non-administrator), so such an item may not take
        /// even its group. A failure, or an owner or group read back that is not the source's (a volume
        /// ignoring owners does not fail), is reported with ``RecursiveCopyResult/ItemOperation/copyOwnership``, once
        /// for each item; unless the error strategy aborts there, the item itself is still copied. A Windows volume
        /// without security descriptors (FAT) has no owner or group to copy from or to, and is not reported.
        ///
        /// On Windows, the group goes with this option alone, not with ``permissions``. The entries of the DACL for
        /// OWNER RIGHTS apply to the new owner as they did to the old one: when the DACL cannot be written along with
        /// the owner, the owner is not written.
        ///
        /// With ``permissions`` selected as well, on POSIX platforms the copy keeps the set-user-ID and set-group-ID
        /// bits of its source only when it gets the owner and group of the source (see ``permissions``), and a new file
        /// or directory stays closed to its group and to others until its owner and group are written.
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
        ///
        /// - Attention: A process gets a ``RecursiveCopyResult/ItemOperation/copyOwnership`` error for each item whose
        ///   owner or group it may not set, such as the items of another user for a process that is not root, or on
        ///   Windows the items of another user, of SYSTEM or of TrustedInstaller for a process without
        ///   `SeRestorePrivilege` enabled.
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

        /// Whether to restore the access time of each source item the copy reads to its value from before the copy
        ///
        /// Reading a file, a directory or a symbolic link can move its access time. With this option, the copy sets it
        /// back once it is done with the item, also when the copy is cancelled or fails. Before setting it back, the
        /// copy checks, where it can, that the item is still the one it read and that its access time has moved. This
        /// is best effort: a time that cannot be set back, for example on an item the process may not change, is left
        /// as it is, and no error is reported.
        ///
        /// - Attention:
        ///   On Linux and Windows, setting the access time back also updates the change time of the item.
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
        ///   - preserveSrcAccessTime: Whether to restore the access time of each source item the copy reads to its
        ///     value from before the copy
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
