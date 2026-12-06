import SystemPackage



extension FileOperationOptions {

    /// How a copy treats a source that is a symbolic link
    ///
    /// It applies only to the source of the copy. A link inside a copied directory is always copied as a link.
    ///
    /// - Seealso: [Symbolic Links](<doc:RecursiveCopy#Symbolic-Links>)
    public enum CopyItemSymlinkOption: Sendable, Equatable, Hashable {
        /// Copies the link as a link
        case copyLink
        /// Copies the item that the link leads to, following any further links on the way
        ///
        /// On Windows, it also follows a source that is a junction or a mount point.
        case copyTarget
    }


    /// What an operation does when an item is already at its destination
    ///
    /// A copy applies it to its destination path and to each item inside a copied directory. A copy does not merge
    /// into an existing directory that is the source of the copy.
    ///
    /// - Seealso: [Existing Destination Items](<doc:RecursiveCopy#Existing-Destination-Items>)
    /// - Seealso: [Copying a Directory into Itself](<doc:RecursiveCopy#Copying-a-Directory-into-Itself>)
    public enum CopyTargetExistOption: Sendable, Equatable, Hashable {
        /// Keeps the existing item and fails with ``PlatformErrorKind/alreadyExists``
        ///
        /// A copy reports this with ``RecursiveCopyResult/ItemOperation/copyContents``. A directory then does not
        /// merge into the existing one, so nothing below it is copied.
        case error
        /// Replaces the existing item
        ///
        /// A copy merges a directory into an existing directory instead. A move replaces an existing directory only
        /// when it is empty. A directory and an item of another kind never replace each other.
        case overwrite
        /// Keeps the existing item without an error
        ///
        /// A copy still merges a directory into an existing directory.
        case skip
    }


    /// The metadata that a copy takes from each source item
    ///
    /// Metadata that the platform or the volume does not support is left out, and this is not reported. A failure to
    /// write selected metadata is reported, and the item is still copied unless the error strategy aborts.
    ///
    /// - Seealso: [Metadata](<doc:RecursiveCopy#Metadata>)
    public struct MetadataCopyOptions: OptionSet, Sendable, Hashable {
        /// The raw bit mask of the options
        public let rawValue: Int32
        /// Creates options from a raw bit mask
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        /// Whether to copy the permissions of the source item
        ///
        /// On POSIX platforms, these are the mode bits. On Windows, this is the DACL (see
        /// ``FileOperationOptions/CopyItemOptions/windowsPreserveExactDacl``). On Windows, an existing directory that
        /// the copy merges into keeps its own DACL.
        ///
        /// On POSIX platforms, the copy keeps the set-user-ID and set-group-ID bits of its source only when it also
        /// gets the source's owner and group. That takes ``ownership`` as well. Otherwise the copy leaves out the
        /// set-ID bits of the source, and does not report it. The sticky bit goes with this option alone.
        ///
        /// When the system refuses a special bit, the copy leaves that bit out, writes the other bits, and reports
        /// ``RecursiveCopyResult/ItemOperation/copyPermissions``.
        ///
        /// - Attention: With the default ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow``
        ///   strategy, such a report makes the copy throw once it has finished. This can happen in ordinary use. For
        ///   example, a copy with the default options may merge a directory into an existing set-group-ID directory
        ///   whose group the process is not in. If their read, write and execute bits differ, this is reported. To
        ///   ignore such reports, give ``RecursiveCopyResult/ItemOperationSet/copyPermissions`` to
        ///   ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)``.
        ///
        /// - Seealso: [POSIX Permissions and Ownership](<doc:RecursiveCopy#POSIX-Permissions-and-Ownership>)
        /// - Seealso: [Windows DACL and Ownership](<doc:RecursiveCopy#Windows-DACL-and-Ownership>)
        public static let permissions: MetadataCopyOptions = .init(rawValue: 1 << 0)
        /// Whether to copy the access time of the source file
        private static let accessTime: MetadataCopyOptions = .init(rawValue: 1 << 1)
        /// Whether to copy the modification time of the source file
        private static let modificationTime: MetadataCopyOptions = .init(rawValue: 1 << 2)
        /// Whether to copy the creation time of the source file
        private static let creationTime: MetadataCopyOptions = .init(rawValue: 1 << 3)
        /// Whether to copy the file attributes of the source item
        ///
        /// On Apple platforms, these are the file flags. On Linux and Android, they are the inode flags. On Windows,
        /// they are the file attributes (such as read-only and hidden). Each platform copies only a fixed set of them.
        /// The others keep the values that the destination gives them.
        ///
        /// - Seealso: [File Flags and Attributes](<doc:RecursiveCopy#File-Flags-and-Attributes>)
        public static let attributes: MetadataCopyOptions = .init(rawValue: 1 << 4)
        /// Whether to copy the extended attributes of the source item
        ///
        /// The copy gets the extended attributes of its source on Apple platforms and Windows. On Linux and Android, no
        /// extended attributes are copied, even with this option.
        ///
        /// On Apple platforms, an existing directory that the copy merges into with
        /// ``FileOperationOptions/CopyTargetExistOption/overwrite`` loses the extended attributes that its source does
        /// not have.
        ///
        /// - Seealso: [Extended Attributes](<doc:RecursiveCopy#Extended-Attributes>)
        public static let extendedAttributes: MetadataCopyOptions = .init(rawValue: 1 << 5)
        /// Whether to copy the owner and group of the source item
        ///
        /// The copy writes only the owner and group that differ from those of the item, then reads them back. A
        /// failure, or an owner or group that reads back different from the source's, is reported with
        /// ``RecursiveCopyResult/ItemOperation/copyOwnership``. Unless the error strategy aborts there, the item is
        /// still copied.
        ///
        /// Giving an item another owner usually takes a privilege, and the copy never enables one. On POSIX platforms,
        /// a process that is not root can only set a group it is a member of. On Windows, any group can be set. An
        /// owner other than your own user (or Administrators, for an elevated process) takes `SeRestorePrivilege`
        /// enabled.
        ///
        /// With ``FileOperationOptions/CopyTargetExistOption/overwrite``, an existing directory that the copy merges
        /// into gets the owner and group of its source on POSIX platforms. On Windows, it keeps its own.
        ///
        /// - Seealso: [POSIX Permissions and Ownership](<doc:RecursiveCopy#POSIX-Permissions-and-Ownership>)
        /// - Seealso: [Windows DACL and Ownership](<doc:RecursiveCopy#Windows-DACL-and-Ownership>)
        public static let ownership: MetadataCopyOptions = .init(rawValue: 1 << 6)

        /// Whether to copy the access control list (ACL) of the source item on Apple platforms
        ///
        /// - Attention: The ACL is copied only when ``permissions`` is selected as well.
        ///
        /// - Seealso: [Darwin ACL](<doc:RecursiveCopy#Darwin-ACL>)
        public static let darwinACL: MetadataCopyOptions = .init(rawValue: 1 << 7)

        /// Whether to copy the access, modification and creation times of the source item
        ///
        /// Each item gets the times that its source had before the copy read it. The three times cannot be selected one
        /// by one.
        ///
        /// - Attention: Linux and Android cannot set a creation time, so the copy keeps its own there. On Apple
        ///   platforms, the copy of a source created after its last modification gets the modification time as its
        ///   creation time. An existing directory there keeps its own creation time when that is earlier than the
        ///   source's.
        ///
        /// - Seealso: [Timestamps](<doc:RecursiveCopy#Timestamps>)
        public static var timestamps: MetadataCopyOptions { [.accessTime, .modificationTime, .creationTime] }
        /// Every option (``default`` plus ``ownership``)
        ///
        /// - Attention: A process gets a ``RecursiveCopyResult/ItemOperation/copyOwnership`` report for each item whose
        ///   owner or group it may not set. For example, a process that is not root gets one for each item of another
        ///   user. With the default error strategy, the copy then throws once it has finished. To ignore these reports,
        ///   give ``RecursiveCopyResult/ItemOperationSet/copyOwnership`` to
        ///   ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)``.
        public static var all: MetadataCopyOptions { 
            [.permissions, .timestamps, .attributes, .extendedAttributes, .ownership, .darwinACL] 
        }
        /// The options used when none are given: ``permissions``, ``timestamps``, ``attributes``,
        /// ``extendedAttributes`` and ``darwinACL``
        ///
        /// It selects everything except ``ownership``.
        public static var `default`: MetadataCopyOptions { 
            [.permissions, .timestamps, .attributes, .extendedAttributes, .darwinACL] 
        }
    }


    /// Options for copying a file, a symbolic link or a directory
    ///
    /// - Seealso: <doc:RecursiveCopy>
    public struct CopyItemOptions: Sendable, Equatable, Hashable {

        /// What the copy does when an item is already at its destination
        ///
        /// The default, ``FileOperationOptions/CopyTargetExistOption/overwrite``, replaces an existing file or link
        /// with a copied file or link, and merges a directory into an existing directory.
        ///
        /// - Seealso: [Existing Destination Items](<doc:RecursiveCopy#Existing-Destination-Items>)
        public var existingTarget: CopyTargetExistOption
        /// How the copy treats its source when the source is a symbolic link
        ///
        /// It applies only to the source itself. A link inside a copied directory is always copied as a link. The
        /// default, ``FileOperationOptions/CopyItemSymlinkOption/copyLink``, copies a source link as a link.
        ///
        /// - Seealso: [Symbolic Links](<doc:RecursiveCopy#Symbolic-Links>)
        public var symlinkOption: CopyItemSymlinkOption

        /// The metadata that each copied item takes from its source
        ///
        /// The default, ``MetadataCopyOptions/default``, selects everything except ``MetadataCopyOptions/ownership``.
        ///
        /// - Seealso: [Metadata](<doc:RecursiveCopy#Metadata>)
        public var metadataCopyOptions: MetadataCopyOptions

        /// Whether to set back the access time of each source item that the copy reads
        ///
        /// It is off by default. Reading a file, a directory or a symbolic link can move its access time. With this
        /// option, the copy sets it back once it is done with the item, also when the copy is cancelled or fails. It
        /// first checks, where it can, that the item is still the one it read, and that its access time has moved. This
        /// is best effort. A time that cannot be set back is left as it is, and no error is reported.
        ///
        /// - Attention: On Linux, Android and Windows, setting the access time back also updates the change time of the
        ///   item.
        ///
        /// - Seealso: [Source Access Time](<doc:RecursiveCopy#Source-Access-Time>)
        public var preserveSrcAccessTime: Bool

        /// Whether a copy gets exactly the DACL of its source on Windows
        ///
        /// With `false`, the default, a protected source DACL is copied as it is. From any other source DACL, the copy
        /// gets the explicit entries, followed by the entries it inherits at the destination. The entries that the
        /// source inherited from its own parent are left out.
        ///
        /// With `true`, the copy gets the source DACL exactly, with its inherited entries and its protection. Nothing
        /// then comes from the destination directory.
        ///
        /// - Warning: Items on FAT and exFAT volumes read as having a NULL DACL, which gives everyone full access. With
        ///   `true`, a copy from such a volume to NTFS gets that NULL DACL.
        ///
        /// - Note: This option applies only on Windows, and only when ``metadataCopyOptions`` contains
        ///   ``MetadataCopyOptions/permissions``.
        ///
        /// - Seealso: [Windows DACL and Ownership](<doc:RecursiveCopy#Windows-DACL-and-Ownership>)
        public var windowsPreserveExactDacl: Bool

        /// Whether to copy the named data streams (alternate data streams) of files, directories and symbolic links on
        /// Windows
        ///
        /// For example, a file downloaded from the internet often has a `Zone.Identifier` stream. This option is on by
        /// default. Named streams are contents, not metadata, so they do not depend on
        /// ``metadataCopyOptions``. A stream that cannot be copied is left out, and reported with
        /// ``RecursiveCopyResult/ItemOperation/copyAlternateDataStreams``. The item is still copied unless the error
        /// strategy aborts.
        ///
        /// - Note: This option applies only on Windows.
        ///
        /// - Seealso: [Windows Alternate Data Streams](<doc:RecursiveCopy#Windows-Alternate-Data-Streams>)
        public var windowsCopyAlternateDataStreams: Bool

        package var hasMetadataToCopy: Bool {
            #if canImport(Darwin) || canImport(WinSDK)
            return !metadataCopyOptions.subtracting(.darwinACL).isEmpty
            #else
            return !metadataCopyOptions.subtracting([.darwinACL, .extendedAttributes]).isEmpty
            #endif
        }

        /// Creates options for copying a file, a symbolic link or a directory
        /// - Parameters:
        ///   - existingTarget: What the copy does when an item is already at its destination
        ///   - symlinkOption: How the copy treats its source when the source is a symbolic link
        ///   - metadataCopyOptions: The metadata that each copied item takes from its source
        ///   - preserveSrcAccessTime: Whether to set back the access time of each source item that the copy reads
        ///   - windowsPreserveExactDacl: Whether a copy gets exactly the DACL of its source on Windows
        ///   - windowsCopyAlternateDataStreams: Whether to copy the named data streams of files, directories and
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


    /// A strategy that decides how a recursive copy handles the errors of its items and how it reports them
    ///
    /// For each failure, the copy calls ``handleError(_:)``, which decides whether the error is collected and
    /// whether the copy stops. When the copy has ended, it calls ``reportResult(_:)`` once. The copy returns what that
    /// returns, and throws what that throws. So ``Returned`` and ``ThrowedError`` are also the types of the copy.
    ///
    /// The protocol does not require `Sendable`. The built-in strategies are `Sendable`.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    public protocol RecursiveCopyErrorStrategyProtocol {
        /// The type the copy returns when the strategy reports its result
        associatedtype Returned
        /// The type of error the copy throws when the strategy reports its result
        ///
        /// It can be `Never`.
        associatedtype ThrowedError: Error
        /// Decides whether to collect an error of an item and whether to abort the copy
        ///
        /// The copy calls it once for each failure, one at a time, in the order the failures happen. A cancellation is
        /// not a failure, and is not passed to it.
        ///
        /// When `collectError` is `true`, the error goes into the result that ``reportResult(_:)`` gets. When `abort`
        /// is `true`, the copy stops and keeps what it has already copied. Some failures at the root, such as a source
        /// that does not exist, stop the copy whatever this returns.
        ///
        /// - Seealso: [Error Handling](<doc:RecursiveCopy#Error-Handling>)
        func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool)
        /// Turns the result of the copy into what the copy returns or throws
        ///
        /// The copy calls it once, when it has ended. This includes a copy that was stopped or cancelled, and an
        /// asynchronous copy whose task was cancelled before it started. The result holds the collected errors in the
        /// order they happened, and whether the copy was cancelled.
        ///
        /// To throw what ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow`` throws, call
        /// ``RecursiveCopyResult/throwOnErrorOrCancelled()``.
        func reportResult(_ result: RecursiveCopyResult) throws(ThrowedError) -> Returned
    }


    /// The strategy behind ``RecursiveCopyErrorStrategyProtocol/abortOnError`` and
    /// ``RecursiveCopyErrorStrategyProtocol/abortOnError(ignoringErrorsOf:)``
    public struct RecursiveCopyAbortOnErrorStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        /// The steps whose failures the strategy ignores
        ///
        /// Such a failure does not go into the result, and the strategy does not stop the copy at it.
        public var operationsWithIgnoredErrors: RecursiveCopyResult.ItemOperationSet
        init(ignoringErrorsOf operations: RecursiveCopyResult.ItemOperationSet = []) {
            self.operationsWithIgnoredErrors = operations
        }
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            guard !operationsWithIgnoredErrors.contains(error.operation) else {
                return (collectError: false, abort: false)
            }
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


    /// The strategy behind ``RecursiveCopyErrorStrategyProtocol/collectAndThrow`` and
    /// ``RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)``
    public struct RecursiveCopyCollectAndThrowStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        /// The steps whose failures the strategy ignores
        ///
        /// Such a failure does not go into the result, so the copy does not throw for it.
        public var operationsWithIgnoredErrors: RecursiveCopyResult.ItemOperationSet
        init(ignoringErrorsOf operations: RecursiveCopyResult.ItemOperationSet = []) {
            self.operationsWithIgnoredErrors = operations
        }
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            guard !operationsWithIgnoredErrors.contains(error.operation) else {
                return (collectError: false, abort: false)
            }
            return (collectError: true, abort: false)
        }
        public func reportResult(_ result: RecursiveCopyResult) throws(PlatformError) -> Void {
            try result.throwOnErrorOrCancelled()
        }
    }


    /// The strategy behind ``RecursiveCopyErrorStrategyProtocol/collectAndReturn`` and
    /// ``RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)``
    public struct RecursiveCopyCollectAndReturnStrategy: Sendable, RecursiveCopyErrorStrategyProtocol {
        /// The steps whose failures the strategy ignores
        ///
        /// Such a failure does not go into the result.
        public var operationsWithIgnoredErrors: RecursiveCopyResult.ItemOperationSet
        init(ignoringErrorsOf operations: RecursiveCopyResult.ItemOperationSet = []) {
            self.operationsWithIgnoredErrors = operations
        }
        public func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
            guard !operationsWithIgnoredErrors.contains(error.operation) else {
                return (collectError: false, abort: false)
            }
            return (collectError: true, abort: false)
        }
        public func reportResult(_ result: RecursiveCopyResult) throws(Never) -> RecursiveCopyResult {
            return result
        }
    }


    /// The strategy behind ``RecursiveCopyErrorStrategyProtocol/ignoreAll``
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
    /// A strategy that stops the copy at the first failure and throws it
    ///
    /// The thrown ``PlatformError`` has the ``PlatformError/kind`` and ``PlatformError/systemCode`` of the failure. Its
    /// operation is ``PlatformError/Operation/copy(srcPath:dstPath:)``, with the source and destination paths of the
    /// failed item. It does not say which step failed.
    ///
    /// When the task of an asynchronous copy is cancelled, it throws a ``PlatformError`` with the kind
    /// ``PlatformErrorKind/cancelled`` and the operation
    /// ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``. Its underlying error is a
    /// [`CancellationError`].
    ///
    /// - Seealso: ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/abortOnError(ignoringErrorsOf:)``
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var abortOnError: FileOperationOptions.RecursiveCopyAbortOnErrorStrategy { .init() }

    /// A strategy that ignores the failures of the given steps, and stops the copy at the first other failure and
    /// throws it
    /// - Parameter operations: The steps whose failures the strategy ignores. Such a failure does not go into the
    ///   result, and the strategy does not stop the copy at it.
    ///
    /// The thrown ``PlatformError`` has the ``PlatformError/kind`` and ``PlatformError/systemCode`` of the first
    /// failure that is not ignored. Its operation is ``PlatformError/Operation/copy(srcPath:dstPath:)``, with the
    /// source and destination paths of the failed item. It does not say which step failed.
    ///
    /// When the task of an asynchronous copy is cancelled, it throws a ``PlatformError`` with the kind
    /// ``PlatformErrorKind/cancelled`` and the operation
    /// ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``. Its underlying error is a
    /// [`CancellationError`].
    ///
    /// - Attention: Ignoring ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` or
    ///   ``RecursiveCopyResult/ItemOperation/copyContents`` hides items that are not copied. A failure that leaves out
    ///   the root item, such as a source that does not exist, stops the copy whatever the strategy decides. When
    ///   `operations` holds the step of that failure, the copy returns normally, although nothing was copied.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static func abortOnError(
        ignoringErrorsOf operations: RecursiveCopyResult.ItemOperationSet
    ) -> FileOperationOptions.RecursiveCopyAbortOnErrorStrategy {
        return .init(ignoringErrorsOf: operations)
    }
}


extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyCollectAndThrowStrategy {
    /// A strategy that copies everything it can, and throws once at the end if anything failed
    ///
    /// The thrown ``PlatformError`` has the operation
    /// ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``. Its kind and underlying error depend on
    /// whether the copy was cancelled. The ``RecursiveCopyResult/ItemErrorReport`` holds every collected error.
    ///
    /// | Cancelled | Errors collected | Kind | Underlying error |
    /// | --- | --- | --- | --- |
    /// | No | Some | ``PlatformErrorKind/unknown`` | ``RecursiveCopyResult/ItemErrorReport`` |
    /// | Yes | Some | ``PlatformErrorKind/cancelled`` | ``RecursiveCopyResult/ItemErrorReport`` |
    /// | Yes | None | ``PlatformErrorKind/cancelled`` | [`CancellationError`] |
    ///
    /// - Important: The copy also throws when every item is in place but some metadata could not be written. To
    ///   ignore such failures, use
    ///   ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)`` with
    ///   ``RecursiveCopyResult/ItemOperationSet/metadata``.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var collectAndThrow: FileOperationOptions.RecursiveCopyCollectAndThrowStrategy { .init() }

    /// A strategy that ignores the failures of the given steps, copies everything it can, and throws once at the end
    /// if any other step failed
    /// - Parameter operations: The steps whose failures the strategy ignores. Such a failure does not go into the
    ///   result, so the copy does not throw for it.
    ///
    /// The thrown ``PlatformError`` has the operation
    /// ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``. Its kind and underlying error depend on
    /// whether the copy was cancelled. The ``RecursiveCopyResult/ItemErrorReport`` holds every collected error.
    ///
    /// | Cancelled | Errors collected | Kind | Underlying error |
    /// | --- | --- | --- | --- |
    /// | No | Some | ``PlatformErrorKind/unknown`` | ``RecursiveCopyResult/ItemErrorReport`` |
    /// | Yes | Some | ``PlatformErrorKind/cancelled`` | ``RecursiveCopyResult/ItemErrorReport`` |
    /// | Yes | None | ``PlatformErrorKind/cancelled`` | [`CancellationError`] |
    ///
    /// For example, with ``RecursiveCopyResult/ItemOperationSet/metadata``, the copy does not throw when every item
    /// is in place but some metadata could not be written.
    ///
    /// - Attention: Ignoring ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` or
    ///   ``RecursiveCopyResult/ItemOperation/copyContents`` hides items that are not copied. A failure that leaves out
    ///   the root item, such as a source that does not exist, stops the copy whatever the strategy decides. When
    ///   `operations` holds the step of that failure, the copy returns normally, although nothing was copied.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static func collectAndThrow(
        ignoringErrorsOf operations: RecursiveCopyResult.ItemOperationSet
    ) -> FileOperationOptions.RecursiveCopyCollectAndThrowStrategy {
        return .init(ignoringErrorsOf: operations)
    }
}


extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyCollectAndReturnStrategy {
    /// A strategy that copies everything it can, and returns every failure in a ``RecursiveCopyResult``
    ///
    /// It never throws, also when the copy is cancelled. Check ``RecursiveCopyResult/itemErrors`` and
    /// ``RecursiveCopyResult/operationCancelled`` of the result.
    ///
    /// - Seealso: ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)``
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    public static var collectAndReturn: FileOperationOptions.RecursiveCopyCollectAndReturnStrategy { .init() }

    /// A strategy that ignores the failures of the given steps, copies everything it can, and returns the other
    /// failures in a ``RecursiveCopyResult``
    /// - Parameter operations: The steps whose failures the strategy ignores. Such a failure does not go into the
    ///   result.
    ///
    /// It never throws, also when the copy is cancelled. Check ``RecursiveCopyResult/itemErrors`` and
    /// ``RecursiveCopyResult/operationCancelled`` of the result. The ignored failures are left out, so a result
    /// without errors does not mean that every step succeeded.
    ///
    /// - Attention: Ignoring ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` or
    ///   ``RecursiveCopyResult/ItemOperation/copyContents`` hides items that are not copied. A failure that leaves out
    ///   the root item, such as a source that does not exist, stops the copy whatever the strategy decides. When
    ///   `operations` holds the step of that failure, the result has no errors, although nothing was copied.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    public static func collectAndReturn(
        ignoringErrorsOf operations: RecursiveCopyResult.ItemOperationSet
    ) -> FileOperationOptions.RecursiveCopyCollectAndReturnStrategy {
        return .init(ignoringErrorsOf: operations)
    }
}


extension FileOperationOptions.RecursiveCopyErrorStrategyProtocol where Self == FileOperationOptions.RecursiveCopyIgnoreAllStrategy {
    /// A strategy that copies everything it can, and ignores every failure
    ///
    /// It returns normally even when the copy stopped early, for example because the source does not exist. A normal
    /// return therefore says nothing about what was copied.
    ///
    /// It throws only when the task of an asynchronous copy is cancelled. The ``PlatformError`` then has the kind
    /// ``PlatformErrorKind/cancelled``, and its underlying error is a [`CancellationError`].
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var ignoreAll: FileOperationOptions.RecursiveCopyIgnoreAllStrategy { .init() }
}
