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
    /// To throw what ``RecursiveCopyErrorStrategyProtocol/collectAndThrow`` throws, call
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



extension RecursiveCopyErrorStrategyProtocol where Self == RecursiveCopyAbortOnErrorStrategy {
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
    /// - Seealso: ``RecursiveCopyErrorStrategyProtocol/abortOnError(ignoringErrorsOf:)``
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var abortOnError: RecursiveCopyAbortOnErrorStrategy { .init() }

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
    ) -> RecursiveCopyAbortOnErrorStrategy {
        return .init(ignoringErrorsOf: operations)
    }
}


extension RecursiveCopyErrorStrategyProtocol where Self == RecursiveCopyCollectAndThrowStrategy {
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
    ///   ``RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)`` with
    ///   ``RecursiveCopyResult/ItemOperationSet/metadata``.
    ///
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    ///
    /// [`CancellationError`]: https://developer.apple.com/documentation/swift/cancellationerror
    public static var collectAndThrow: RecursiveCopyCollectAndThrowStrategy { .init() }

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
    ) -> RecursiveCopyCollectAndThrowStrategy {
        return .init(ignoringErrorsOf: operations)
    }
}


extension RecursiveCopyErrorStrategyProtocol where Self == RecursiveCopyCollectAndReturnStrategy {
    /// A strategy that copies everything it can, and returns every failure in a ``RecursiveCopyResult``
    ///
    /// It never throws, also when the copy is cancelled. Check ``RecursiveCopyResult/itemErrors`` and
    /// ``RecursiveCopyResult/operationCancelled`` of the result.
    ///
    /// - Seealso: ``RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)``
    /// - Seealso: [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    public static var collectAndReturn: RecursiveCopyCollectAndReturnStrategy { .init() }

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
    ) -> RecursiveCopyCollectAndReturnStrategy {
        return .init(ignoringErrorsOf: operations)
    }
}


extension RecursiveCopyErrorStrategyProtocol where Self == RecursiveCopyIgnoreAllStrategy {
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
    public static var ignoreAll: RecursiveCopyIgnoreAllStrategy { .init() }
}
