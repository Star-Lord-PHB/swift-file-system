import SystemPackage



/// Platform-specific error type representing a failure of an operation.
public struct PlatformError: Error, CustomStringConvertible {

    /// Type representing the underlying cause of the error
    public enum Cause: Sendable {
        /// The error is caused by a ``LowLevelError``.
        case lowLevel(LowLevelError)
        /// The error is caused by some other error
        case otherError(error: any Error, kind: PlatformErrorKind)
    }


    /// The underlying cause of the error.
    public let cause: Cause
    /// The operation that failed and caused this error.
    public let operation: Operation

    /// The system error code associated with this error, if any.
    public var systemCode: SystemErrorCode? {
        switch cause {
            case .lowLevel(let lowLevelError): lowLevelError.systemCode
            case .otherError: nil
        }
    }
    /// The cross-platform semantic kind of this error.
    public var kind: PlatformErrorKind {
        switch cause {
            case .lowLevel(let lowLevelError): lowLevelError.kind
            case .otherError(_, let kind): kind
        }
    }
    /// The underlying error that caused this error.
    public var underlyingError: any Error {
        switch cause {
            case .lowLevel(let lowLevelError): lowLevelError
            case .otherError(let error, _): error
        }
    }


    /// Creates a new instance from a cause and an operation.
    /// - Parameters:
    ///   - cause: The underlying cause of the error.
    ///   - operation: The operation that failed and caused this error.
    package init(cause: Cause, operation: Operation) {
        self.cause = cause
        self.operation = operation
    }


    /// Creates a new ``LowLevelError``-caused error from a system error code, a semantic kind, 
    /// and an operation.
    /// - Parameters:
    ///   - systemCode: The system error code associated with this error.
    ///   - kind: The cross-platform semantic kind of this error.
    ///   - operation: The operation that failed and caused this error.
    /// 
    /// If none of the `systemCode` or `kind` are provided, the result will be an ``unknown(operation:)`` error.
    ///
    /// If the `systemCode` is provided while the `kind` is not, the `kind` will be inferred from
    /// the provided `systemCode`.
    /// 
    /// If the `systemCode` is the succes code, the result will be `nil`.
    public init?(systemCode: SystemErrorCode?, kind: PlatformErrorKind? = nil, operation: Operation) {
        guard systemCode != .success else { return nil }
        self.cause = .lowLevel(.init(systemCode: systemCode, kind: kind)!)
        self.operation = operation
    }


    /// Creates a new ``LowLevelError``-caused error from a low-level error, a semantic kind, and an operation.
    /// - Parameters:
    ///   - lowLevelError: The ``LowLevelError`` that caused this error.
    ///   - kind: The cross-platform semantic kind of this error, will override the kind of the lowLevelError.
    ///   - operation: The operation that failed and caused this error.
    public init(lowLevelError: LowLevelError, kind: PlatformErrorKind? = nil, operation: Operation) {
        self.cause = .lowLevel(.init(systemCode: lowLevelError.systemCode, kind: kind ?? lowLevelError.kind)!)
        self.operation = operation
    }


    /// Creates a new instance from an arbitrary error, a semantic kind, and an operation.
    /// - Parameters:
    ///   - error: The underlying error that caused this error.
    ///   - kind: The cross-platform semantic kind of this error.
    ///   - operation: The operation that failed and caused this error.
    /// 
    /// - Note: With this initializer, even if the provided causing error is a ``LowLevelError``, the
    ///         resulting instance will have a cause of ``Cause/otherError(error:kind:)``.
    public init(error: any Error, kind: PlatformErrorKind, operation: Operation) {
        self.cause = .otherError(error: error, kind: kind)
        self.operation = operation
    }


    public var description: String {
        var description = "PlatformError(\(kind), operation: \(operation)"
        switch cause {
            case .lowLevel(let lowLevelError) where lowLevelError.systemCode != nil:
                let systemCode = lowLevelError.systemCode!
                description += ", systemCode: \(systemCode.rawValue) (\(systemCode.description))"
            case .otherError(let error, _):
                description += ", underlyingError: \(error)"
            default: break
        }
        description += ")"
        return description
    }


    package func overridingKind(_ kind: PlatformErrorKind) -> Self {
        return switch cause {
            case .lowLevel(let lowLevelError):
                .init(lowLevelError: lowLevelError, kind: kind, operation: operation)
            case .otherError(let error, _):
                .init(error: error, kind: kind, operation: operation)
        }
    }

}



extension PlatformError {

    /// Create an instance representing an unknown error.
    /// - Parameter operation: The operation that failed and caused this error.
    public static func unknown(operation: Operation) -> Self {
        .init(lowLevelError: .unknown, operation: operation)
    }


    /// Create an instance representing a cancellation error.
    /// - Parameter operation: The operation that failed and caused this error.
    /// 
    /// The underlying cause of this error will be a `CancellationError`.
    public static func taskCancelled(operation: Operation) -> Self {
        .init(error: CancellationError(), kind: .cancelled, operation: operation)
    }


    /// Creates a new ``LowLevelError``-caused error from a native error code, a semantic kind, and 
    /// an operation.
    /// - Parameters:
    ///   - rawSystemCode: The native error code.
    ///   - kind: The semantic kind of the error.
    ///   - operation: The operation that failed and caused this error.
    /// 
    /// If none of the `rawSystemCode` or `kind` are provided, the result will be an ``unknown(operation:)`` error.
    ///
    /// If the `rawSystemCode` is provided while the `kind` is not, the `kind` will be inferred from
    /// the provided `rawSystemCode`.
    /// 
    /// If the `rawSystemCode` is the succes code, the result will be `nil`.
    public init?(rawSystemCode: PlatformInteropTypes.ErrorCode?, kind: PlatformErrorKind? = nil, operation: Operation) {
        self.init(systemCode: rawSystemCode.map { .init(rawValue: $0) }, kind: kind, operation: operation)
    }

    
    /// Creates a ``PlatformError`` from the last reported error code of the current thread, or `nil` 
    /// if no error was reported.
    /// - Parameter operation: The operation that failed and caused this error.
    public static func fromLastError(operation: @autoclosure () -> Operation) -> Self? {
        .init(systemCode: .fromLastError(), kind: nil, operation: operation())
    }

    
    /// Asserts that there was an error reported in the current thread and throws a ``PlatformError``
    /// - Parameters: 
    ///   - fallbackToUnknownError: If `true`, throw an ``unknown(operation:)`` error if no error was reported.
    ///                             If `false`, crash the process if no error was reported.
    ///   - operation: The operation that failed and caused this error.
    public static func assertError(fallbackToUnknownError: Bool = false, operation: @autoclosure () -> Operation) throws(Self) -> Never {
        if let error = fromLastError(operation: operation()) {
            throw error
        }
        if fallbackToUnknownError {
            throw .unknown(operation: operation())
        }
        fatalError("Expect to catch an error, but none was thrown")
    }


    /// Checks the last reported error code of the current thread, and throws a ``PlatformError`` if 
    /// an error was reported.
    /// - Parameter operation: The operation that failed and caused this error.
    public static func check(operation: @autoclosure () -> Operation) throws(Self) {
        if let error = fromLastError(operation: operation()) {
            throw error
        }
    }

}



extension PlatformError {

    /// Pattern matcher for matching ``PlatformError`` values in `catch` clauses and `switch` statements.
    public struct Matcher: Sendable {

        private enum Storage: Sendable {
            case systemCode(SystemErrorCode)
            case kind(PlatformErrorKind)
            case maybe(PlatformErrorKind)
        }

        private let storage: Storage

        private init(_ storage: Storage) {
            self.storage = storage
        }

        /// Matches an error whose ``PlatformError/systemCode`` equals `code`.
        public static func systemCode(_ code: SystemErrorCode) -> Self {
            .init(.systemCode(code))
        }

        /// Matches an error whose ``PlatformError/kind`` equals `kind`.
        public static func kind(_ kind: PlatformErrorKind) -> Self {
            .init(.kind(kind))
        }

        /// Matches an error whose ``PlatformError/kind`` satisfies ``PlatformErrorKind/maybe(_:)``
        /// for `kind`.
        public static func maybe(_ kind: PlatformErrorKind) -> Self {
            .init(.maybe(kind))
        }

        fileprivate func matches(_ error: PlatformError) -> Bool {
            switch storage {
                case let .systemCode(code): error.systemCode == code
                case let .kind(kind): error.kind == kind
                case let .maybe(kind): error.kind.maybe(kind)
            }
        }

    }


    /// Matches a ``PlatformError`` against a ``Matcher`` pattern.
    public static func ~= (pattern: Matcher, value: Self) -> Bool {
        pattern.matches(value)
    }


    /// Matches a ``PlatformError`` whose ``kind`` equals `pattern`.
    public static func ~= (pattern: PlatformErrorKind, value: Self) -> Bool {
        pattern == value.kind
    }

}

