import SystemPackage



/// The result of a recursive copy, as its error strategy gets it
///
/// When the copy has ended, it passes this result to
/// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/reportResult(_:)``.
/// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndReturn`` and
/// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)`` return it from the
/// copy.
///
/// - Seealso: [Error Handling](<doc:RecursiveCopy#Error-Handling>)
/// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
/// - Seealso: [Cancellation](<doc:RecursiveCopy#Cancellation>)
public struct RecursiveCopyResult: Sendable, Equatable, Hashable {

    /// The source path of the copy
    public let srcRootPath: FilePath
    /// The destination path of the copy
    public let dstRootPath: FilePath
    /// The errors that the error strategy collected, in the order they happened, or `nil` when there are none
    public let itemErrors: NonEmptyItemErrorList?
    /// Whether the copy was cancelled
    ///
    /// The result of a cancelled copy still holds the errors collected before the cancellation.
    ///
    /// - Seealso: [Cancellation](<doc:RecursiveCopy#Cancellation>)
    public let operationCancelled: Bool

    /// Makes an ``ItemErrorReport`` of ``itemErrors``, or returns `nil` when there are none
    public func makeItemErrorReport() -> ItemErrorReport? {
        itemErrors.map { .init(srcRootPath: srcRootPath, dstRootPath: dstRootPath, errors: $0) }
    }

    /// Throws what ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow`` throws
    ///
    /// It throws a ``PlatformError`` when the copy was cancelled or has errors, and returns otherwise. The error has
    /// the operation ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``. Its kind is
    /// ``PlatformErrorKind/cancelled`` for a cancelled copy, and ``PlatformErrorKind/unknown`` otherwise. Its
    /// underlying error is the ``ItemErrorReport`` of the errors, or a [`CancellationError`] when a cancelled copy has
    /// none.
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public func throwOnErrorOrCancelled() throws(PlatformError) {
        if operationCancelled {
            throw .init(
                error: makeItemErrorReport() ?? CancellationError(), 
                kind: .cancelled, 
                operation: .recursiveCopy(srcRootPath: srcRootPath, dstRootPath: dstRootPath)
            )
        }
        guard let errorReport = makeItemErrorReport() else { return }
        try errorReport.throwAsPlatformError()
    }

    package init(
        srcRootPath: FilePath,
        dstRootPath: FilePath,
        itemErrors: NonEmptyItemErrorList?,
        operationCancelled: Bool
    ) {
        self.srcRootPath = srcRootPath
        self.dstRootPath = dstRootPath
        self.itemErrors = itemErrors
        self.operationCancelled = operationCancelled
    }

}



extension RecursiveCopyResult {

    /// An error of one item in a recursive copy
    ///
    /// It names the item and the step that failed. An item can appear in more than one error, for example when
    /// several of its steps fail.
    public struct SingleItemError: Sendable, Equatable, Hashable {
        /// The path of the item, relative to the source and destination paths of the copy
        ///
        /// It is empty for the root item, which is the item at those paths.
        public let itemRelativePath: FilePath
        /// The error code from the system, or `nil` when the copy found the problem itself
        public let systemCode: SystemErrorCode?
        /// What went wrong
        public let kind: PlatformErrorKind
        /// The step that failed
        public let operation: ItemOperation
        /// Creates an error of one item
        ///
        /// Without a `kind`, the error gets the kind that `code` maps to, or ``PlatformErrorKind/unknown`` without a
        /// `code` either. `itemRelativePath` must be a relative path, and `code` must not be `.success`.
        public init(itemRelativePath: FilePath, operation: ItemOperation, code: SystemErrorCode? = nil, kind: PlatformErrorKind? = nil) {
            precondition(code != .success, "code should not be .success for an error")
            precondition(itemRelativePath.isRelative, "itemRelativePath should be relative") 
            self.itemRelativePath = itemRelativePath
            self.systemCode = code
            self.kind = kind ?? code?.defaultMappedErrorKind ?? .unknown
            self.operation = operation
        }
    }


    /// A step of copying an item, as a ``SingleItemError`` names it
    ///
    /// - Seealso: [Error Handling](<doc:RecursiveCopy#Error-Handling>)
    public struct ItemOperation: Sendable, Equatable, Hashable {

        fileprivate enum Case: Sendable, Equatable, Hashable, CaseIterable {
            case getSrcMetadata
            case copyContents
            case copyMetadata
            case copyTimes
            case copyPermissions
            case copyOwnership
            case copyAttributes
            case copyExtendedAttributes
            case copyDarwinACL
            case copyAlternateDataStreams
            case releaseResources
        }

        fileprivate let `case`: Case

        fileprivate init(_ case: Case) {
            self.case = `case`
        }

        /// Reading the metadata of the source item
        ///
        /// When it fails, the item is left out. For a directory, everything in it is left out as well.
        public static var getSrcMetadata: Self { .init(.getSrcMetadata) }

        /// Copying the item itself
        ///
        /// When it fails, a file or symbolic link is left out, and a directory may be missing or incomplete.
        ///
        /// A directory inside the source is also reported with this step and ``PlatformErrorKind/invalidInput`` when it
        /// is the destination of the copy, or when its destination is the source of the copy. It is left out with
        /// everything in it.
        ///
        /// - Seealso: [Copying a Directory into Itself](<doc:RecursiveCopy#Copying-a-Directory-into-Itself>)
        public static var copyContents: Self { .init(.copyContents) }

        /// Copying all the metadata of the item
        ///
        /// It fails when an error keeps the copy from even trying to write the metadata of the item. The failure is
        /// reported once for the item, instead of once for each selected kind of metadata. The item is still copied.
        ///
        /// For now, only Apple platforms report it. They report it only for a symbolic link, when the copy cannot open
        /// the new link to write its metadata.
        public static var copyMetadata: Self { .init(.copyMetadata) }
        /// Copying the access, modification and creation times of the item
        public static var copyTimes: Self { .init(.copyTimes) }
        /// Copying the permissions of the item (its mode bits, or its DACL on Windows)
        public static var copyPermissions: Self { .init(.copyPermissions) }
        /// Copying the owner and group of the item
        public static var copyOwnership: Self { .init(.copyOwnership) }
        /// Copying the file attributes of the item (its file flags on Apple platforms, its inode flags on Linux and
        /// Android)
        public static var copyAttributes: Self { .init(.copyAttributes) }
        /// Copying the extended attributes of the item
        public static var copyExtendedAttributes: Self { .init(.copyExtendedAttributes) }
        /// Copying the ACL of the item on Apple platforms
        public static var copyDarwinACL: Self { .init(.copyDarwinACL) }
        /// Copying a named data stream (alternate data stream) of the item on Windows
        public static var copyAlternateDataStreams: Self { .init(.copyAlternateDataStreams) }

        /// Cleaning up after an item that is copied, such as closing it or removing its temporary name
        ///
        /// The item is in place when this fails. A temporary name that cannot be removed stays next to it.
        ///
        /// On some file systems, such as NFS, a failed write of a file is reported only when the file is closed. On
        /// them, this failure can mean that the contents of a copied file are incomplete.
        public static var releaseResources: Self { .init(.releaseResources) }

    }


    /// A set of steps of copying an item
    ///
    /// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/abortOnError(ignoringErrorsOf:)``,
    /// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)`` and
    /// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)`` ignore the
    /// failures of the steps in this set.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    public struct ItemOperationSet: OptionSet, Sendable, Hashable {

        /// The raw bit mask of the set
        public let rawValue: Int64

        /// Creates a set from a raw bit mask
        public init(rawValue: Int64) { self.rawValue = rawValue }

        /// Creates a set that holds one step
        public init(_ operation: ItemOperation) {
            self = switch operation.case {
                case .getSrcMetadata:           .getSrcMetadata
                case .copyContents:             .copyContents
                case .copyMetadata:             .copyMetadata
                case .copyTimes:                .copyTimes
                case .copyPermissions:          .copyPermissions
                case .copyOwnership:            .copyOwnership
                case .copyAttributes:           .copyAttributes
                case .copyExtendedAttributes:   .copyExtendedAttributes
                case .copyDarwinACL:            .copyDarwinACL
                case .copyAlternateDataStreams: .copyAlternateDataStreams
                case .releaseResources:         .releaseResources
            }
        }

        /// Whether the set holds the given step
        public func contains(_ operation: ItemOperation) -> Bool {
            self.contains(Self(operation))
        }

        /// The set that holds ``ItemOperation/getSrcMetadata``
        public static let getSrcMetadata: Self = .init(rawValue: 1 << 0)
        /// The set that holds ``ItemOperation/copyContents``
        public static let copyContents: Self = .init(rawValue: 1 << 1)
        /// The set that holds ``ItemOperation/copyMetadata``
        public static let copyMetadata: Self = .init(rawValue: 1 << 2)
        /// The set that holds ``ItemOperation/copyTimes``
        public static let copyTimes: Self = .init(rawValue: 1 << 3)
        /// The set that holds ``ItemOperation/copyPermissions``
        public static let copyPermissions: Self = .init(rawValue: 1 << 4)
        /// The set that holds ``ItemOperation/copyOwnership``
        public static let copyOwnership: Self = .init(rawValue: 1 << 5)
        /// The set that holds ``ItemOperation/copyAttributes``
        public static let copyAttributes: Self = .init(rawValue: 1 << 6)
        /// The set that holds ``ItemOperation/copyExtendedAttributes``
        public static let copyExtendedAttributes: Self = .init(rawValue: 1 << 7)
        /// The set that holds ``ItemOperation/copyDarwinACL``
        public static let copyDarwinACL: Self = .init(rawValue: 1 << 8)
        /// The set that holds ``ItemOperation/copyAlternateDataStreams``
        public static let copyAlternateDataStreams: Self = .init(rawValue: 1 << 9)
        /// The set that holds ``ItemOperation/releaseResources``
        public static let releaseResources: Self = .init(rawValue: 1 << 10)

        /// The steps that copy the metadata of an item
        ///
        /// It holds ``ItemOperation/copyTimes``, ``ItemOperation/copyPermissions``, ``ItemOperation/copyOwnership``,
        /// ``ItemOperation/copyAttributes``, ``ItemOperation/copyExtendedAttributes``, ``ItemOperation/copyDarwinACL``
        /// and ``ItemOperation/copyMetadata``. A failure of one of these steps alone does not keep the item from being
        /// copied.
        ///
        /// It does not hold ``ItemOperation/copyAlternateDataStreams``, because named streams are contents, not
        /// metadata.
        ///
        /// - Seealso: [Error Handling](<doc:RecursiveCopy#Error-Handling>)
        public static var metadata: Self { [
            .copyTimes, .copyPermissions, .copyOwnership, .copyAttributes, .copyExtendedAttributes, .copyDarwinACL,
            .copyMetadata
        ] }

    }


    /// The errors of a recursive copy, as one `Error`
    ///
    /// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow`` and
    /// ``FileOperationOptions/RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)`` throw a
    /// ``PlatformError`` whose underlying error is this report.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    public struct ItemErrorReport: Sendable, Equatable, Hashable, Error {

        /// The source path of the copy
        public let srcRootPath: FilePath
        /// The destination path of the copy
        public let dstRootPath: FilePath
        /// The errors of the copy, in the order they happened
        public let errors: NonEmptyItemErrorList

        /// Creates a report of the errors of a copy
        public init(srcRootPath: FilePath, dstRootPath: FilePath, errors: NonEmptyItemErrorList) {
            self.srcRootPath = srcRootPath
            self.dstRootPath = dstRootPath
            self.errors = errors
        }

        /// Throws a ``PlatformError`` whose underlying error is this report
        ///
        /// The error has the kind ``PlatformErrorKind/unknown`` and the operation
        /// ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``.
        public consuming func throwAsPlatformError() throws(PlatformError) -> Never {
            throw .init(error: self, kind: .unknown, operation: .recursiveCopy(srcRootPath: srcRootPath, dstRootPath: dstRootPath))
        }

    }


    /// A list of the errors of a recursive copy that always holds at least one error
    public struct NonEmptyItemErrorList: Sendable, MutableCollection, RandomAccessCollection, Equatable, Hashable, ExpressibleByArrayLiteral {

        private var errors: [SingleItemError]

        public var startIndex: Int { errors.startIndex }
        public var endIndex: Int { errors.endIndex }

        public var isEmpty: Bool {
            precondition(errors.isEmpty == false, "ErrorList unexpectedly contains no errors")
            return false
        }

        public var first: SingleItemError {
            get { errors.first! }
            set { errors[errors.startIndex] = newValue }
        }

        public var last: SingleItemError {
            get { errors.last! }
            set { errors[errors.endIndex - 1] = newValue }
        }

        public subscript(position: Int) -> SingleItemError {
            get { errors[position] }
            set { errors[position] = newValue }
        }

        public init<S: Sequence>(_ errors: S) where S.Element == SingleItemError {
            self.errors = Array(errors)
            precondition(self.errors.isEmpty == false, "ErrorList must contain at least one error")
        }

        public init(arrayLiteral elements: SingleItemError...) {
            self.errors = elements
            precondition(self.errors.isEmpty == false, "ErrorList must contain at least one error")
        }

        public mutating func append(_ error: SingleItemError) {
            errors.append(error)
        }

        public mutating func append<S: Sequence>(contentsOf newErrors: S) where S.Element == Element {
            errors.append(contentsOf: newErrors)
        }

    }

}



extension RecursiveCopyResult.ItemOperation: CustomStringConvertible {

    public var description: String {
        switch self.case {
            case .getSrcMetadata:           "getSrcMetadata"
            case .copyContents:             "copyContents"
            case .copyMetadata:             "copyMetadata"
            case .copyTimes:                "copyTimes"
            case .copyPermissions:          "copyPermissions"
            case .copyOwnership:            "copyOwnership"
            case .copyAttributes:           "copyAttributes"
            case .copyExtendedAttributes:   "copyExtendedAttributes"
            case .copyDarwinACL:            "copyDarwinACL"
            case .copyAlternateDataStreams: "copyAlternateDataStreams"
            case .releaseResources:         "releaseResources"
        }
    }

}


extension RecursiveCopyResult.ItemOperationSet: CustomStringConvertible {

    public var description: String {
        let names = RecursiveCopyResult.ItemOperation.Case.allCases
            .map { RecursiveCopyResult.ItemOperation($0) }
            .filter { self.contains($0) }
            .map(\.description)
            .joined(separator: ", ")
        return "0x\(String(rawValue, radix: 16)) [\(names)]"
    }

}


extension RecursiveCopyResult.NonEmptyItemErrorList: CustomStringConvertible {
    public var description: String { errors.description }
}
