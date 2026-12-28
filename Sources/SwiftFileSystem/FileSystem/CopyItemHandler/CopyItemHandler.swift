import FileSystemCore
import SystemPackage



/// Performs one recursive copy operation.
///
/// The handler owns the source and destination roots, so every item taking part in the copy is identified by a
/// single path relative to those roots. That relative path is also exactly what the error report uses, which is
/// why the copy layer speaks in relative paths and only the leaf helpers (metadata writes, handle opening,
/// ``InternalFS`` calls) take absolute ones. ``srcAbsolutePath(of:)`` and ``dstAbsolutePath(of:)`` are the only
/// places where the two are composed.
///
/// An instance performs a single copy; it is not reusable.
package struct CopyItemHandler<ErrorStrategy: RecursiveCopyErrorStrategyProtocol>: ~Copyable {

    /// The source root as given by the caller. Only used to describe the operation in the error report; the copy
    /// itself resolves against ``srcCopyRootPath``, which differs when ``followSrcRootSymlink`` is `true`.
    package let srcRootPath: FilePath
    package let dstRootPath: FilePath

    /// The source root the copy actually reads from: ``srcRootPath``, or its resolved target when
    /// ``followSrcRootSymlink`` is `true`. Assigned once by the first ``copyStep()``.
    private var srcCopyRootPath: FilePath

    /// Whether the copy resolves ``srcRootPath`` before reading it, so that a source root that is a link (or on Windows
    /// a junction or a mount point) is copied as the item it leads to. Items inside the tree are never followed.
    package let followSrcRootSymlink: Bool

    package let options: CopyItemOptions

    package let cancellationToken: CancellationToken

    var errorCollector: RecursiveCopyErrorCollector

    private var _currentUser: PlatformIdentity? = nil

    #if canImport(WinSDK)
    private var _srcVolumeStoresAcls: Bool? = nil
    #endif

    var state: State? = .ready

    var fileContentCopyBuffer: ByteBuffer?

    package var errorStrategy: ErrorStrategy { errorCollector.strategy }

    /// Returns true if the copy operation was truly cancelled (i.e. the cancellation request 
    /// was actually responded)
    package var operationCancelled: Bool {
        switch self.state {
            case .ended(cancelled: true): true
            default: false
        }
    }


    package init(
        srcRootPath: FilePath,
        dstRootPath: FilePath,
        followSrcRootSymlink: Bool = false,
        options: CopyItemOptions = .init(),
        cancellationToken: CancellationToken = .init(),
        errorStrategy: ErrorStrategy = .collectAndThrow
    ) {
        self.srcRootPath = srcRootPath
        self.dstRootPath = dstRootPath
        self.srcCopyRootPath = srcRootPath
        self.followSrcRootSymlink = followSrcRootSymlink
        self.options = options
        self.cancellationToken = cancellationToken
        self.errorCollector = .init(srcRootPath: srcRootPath, dstRootPath: dstRootPath, strategy: errorStrategy)
    }


    /// Intentionally empty: other modules (`SwiftAsyncFileSystem`) must destroy a handler through this deinit.
    ///
    /// Without a deinit, the optimizer (DeinitDevirtualizer) of the module that destroys the handler splits the
    /// destroy into the destroys of its fields, which call the type metadata accessors of the internal nested
    /// types. Those accessors are hidden symbols, so the link fails once the targets are prelinked with `ld -r`
    /// (release builds with Swift Build or Xcode on Darwin) or end up in separate images. The compiler fix
    /// (swiftlang/swift#92711) is missing from the toolchains in use, so keep the deinit regardless.
    deinit {}


    /// The absolute source path of the item at `relativePath`.
    func srcAbsolutePath(of relativePath: FilePath) -> FilePath {
        assert(relativePath.isRelative, "relativePath must be relative")
        return srcCopyRootPath.appending(relativePath.components)
    }


    /// The absolute destination path of the item at `relativePath`.
    func dstAbsolutePath(of relativePath: FilePath) -> FilePath {
        assert(relativePath.isRelative, "relativePath must be relative")
        return dstRootPath.appending(relativePath.components)
    }


    mutating func getAndCacheCurrentUser() throws(LowLevelError) -> PlatformIdentity {
        if let user = _currentUser {
            return user
        }
        let user = try InternalPlatformAPI.currentIdentity()
        _currentUser = user
        return user
    }


    #if canImport(WinSDK)
    /// Whether the volume of the source stores security descriptors, checked once on the source root: the copy enters
    /// no junction or mount point, so every source item is on that volume. When it cannot be told, it is assumed to
    /// store them.
    mutating func windowsSrcVolumeStoresAcls() -> Bool {
        if let storesAcls = _srcVolumeStoresAcls {
            return storesAcls
        }
        let storesAcls = if let handle = try? UnsafeSystemHandle.open(
            at: srcAbsolutePath(of: .init()),
            openOptions: .init(
                access: .windows(.readAttributes),
                flags: [.symlinkItself, .windows.backupSemantics]
            )
        ) {
            Self.windowsVolumeStoresAcls(forHandle: handle)
        } else {
            true
        }
        _srcVolumeStoresAcls = storesAcls
        return storesAcls
    }
    #endif


    static func copyItem(
        at srcPath: FilePath,
        to dstPath: FilePath,
        followSrcRootSymlink: Bool,
        options: CopyItemOptions,
        errorStrategy: ErrorStrategy,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction = { _ in .copy }
    ) throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned {
        var handler = Self(
            srcRootPath: srcPath,
            dstRootPath: dstPath,
            followSrcRootSymlink: followSrcRootSymlink,
            options: options,
            errorStrategy: errorStrategy
        )
        return try handler.perform(onItem: onItem)
    }


    mutating func checkCancellationRequest() throws(RecursiveCopyAbortError) {
        if cancellationToken.isCancelled {
            try errorCollector.abort(cancelled: true)
        }
    }

}



/// The reason a copy stopped before it was finished.
///
/// Not nested in ``CopyItemHandler`` on purpose: the optimizer of Swift 6.3 crashes on a generic function that throws an
/// error nested in a generic type (in `FunctionSignatureOpts`, fixed in 6.4), which fails every release build.
enum RecursiveCopyAbortError: Error {
    case errorAborted
    case cancelled
}



extension CopyItemHandler {

    package mutating func perform(
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction = { _ in .copy }
    ) throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned {
        while copyStep(onItem: onItem) == .paused {}
        return try reportResult()
    }


    package mutating func copyStep(
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction = { _ in .copy }
    ) -> StepResult {

        defer {
            switch self.state?.case {
                case .copying, .ended: 
                    break
                case let s: 
                    preconditionFailure("Invalid state after copy step: \(String(describing: s))")
            }
        }

        do throws(RecursiveCopyAbortError) {
            return try _copyStep(onItem: onItem)
        } catch {
            abortCleanup(error)
        }

        return .completed

    }


    package func reportResult() throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned {

        switch self.state {
            case .ended: break
            default: preconditionFailure("Cannot report result before copy is completed or cancelled")
        }

        return try errorStrategy.reportResult(.init(
            srcRootPath: srcRootPath, 
            dstRootPath: dstRootPath, 
            itemErrors: errorCollector.errors.value, 
            operationCancelled: operationCancelled
        ))

    }


    fileprivate mutating func abortCleanup(_ abortError: RecursiveCopyAbortError) {
        switch self.state.take() {
            case .copying(let context):
                precondition(context.isEmpty, "Copy context not cleaned up")
            default:
                break
        }
        self.state = switch abortError {
            case .errorAborted: .ended(cancelled: false)
            case .cancelled: .ended(cancelled: true)
        }
    }


    fileprivate mutating func _copyStep(
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction
    ) throws(RecursiveCopyAbortError) -> StepResult {

        switch self.state.take() {

            case .ready:
                self.state = .copying()
                try checkCancellationRequest()
                if followSrcRootSymlink {
                    do {
                        srcCopyRootPath = try InternalFS.realpath(of: srcRootPath)
                    } catch {
                        try errorCollector.handleErrorAndAbort(error, operation: .getSrcMetadata)
                    }
                }
                // Only the kind of the root: each copy reads the root again as it reads an item of its kind in a tree,
                // through the handle it opens of it, or by name where it reads it by name
                guard let rootBasicInfo = try readSrcBasicInfo(forItemAt: resolveItemName(.copyRoot, relativeTo: .src(nil))) else {
                    try errorCollector.abort()
                }

                switch onItem(.init(relativePath: .init(root: nil), type: rootBasicInfo.type)) {
                    case .copy:
                        break
                    case .skip:
                        self.state = .ended()
                        return .completed
                    case .abort:
                        try errorCollector.abort()
                }

                var context = CopyContext()

                switch rootBasicInfo.type {
                    case .regular:
                        try startCopyFile(itemName: .copyRoot, context: &context)
                    case .directory:
                        try startCopyDirectoryRecursive(context: &context)
                    case .symlink:
                        try copySymlink(itemName: .copyRoot, context: &context)
                    default: 
                        try errorCollector.handleErrorAndAbort(.init(kind: .unsupported), operation: .copyContents)
                }

                guard !context.isEmpty else {
                    self.state = .ended()
                    return .completed
                }

                self.state = .copying(context)

                return .paused

            case .copying(var context):
                self.state = .copying()
                try _copyContextStep(&context, onItem: onItem)
                if context.isEmpty {
                    self.state = .ended()
                    return .completed
                } else {
                    self.state = .copying(context)
                    return .paused
                }

            case .ended(let cancelled):
                self.state = .ended(cancelled: cancelled)
                return .completed
            
            case .none: 
                preconditionFailure("Unreachable")

        }

    }


    fileprivate mutating func _copyContextStep(
        _ context: inout CopyContext,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction
    ) throws(RecursiveCopyAbortError) {
        if context.dirContext != nil {
            try copyDirectoryRecursiveStep(context: &context, onItem: onItem)
        } else if context.itemContext != nil {
            try copyItemStep(context: &context)
        } else {
            preconditionFailure("Copy context is empty")
        }
    }

}



extension CopyItemHandler {

    package enum StepResult {
        case paused, completed
    }


    struct CopyContext: ~Copyable {
        var dirContext: CopyDirContext?
        var itemContext: CopyItemContext?
        var isEmpty: Bool { dirContext == nil && itemContext == nil }
        var dirStackTopSrcDirHandle: UnsafeUnownedSystemHandle? {
            switch dirContext {
                case .some(let dirContext): dirContext.stackTopSrcDirHandle
                case .none: nil
            }
        }
        var dirStackTopDstDirHandle: UnsafeUnownedSystemHandle? {
            switch dirContext {
                case .some(let dirContext): dirContext.stackTopDstDirHandle
                case .none: nil
            }
        }
        var currentDirRelativePath: FilePath {
            switch dirContext {
                case .some(let dirContext): dirContext.currentDirRelativePath
                case .none: .init(root: nil)
            }
        }
        /// ``CopyDirContext/requireNotSrcRootDir(_:)`` of the directory copy in progress, passing outside one.
        func requireNotSrcRootDir(_ identifier: CheckedFileIdentifier?) throws(LowLevelError) {
            switch dirContext {
                case .some(let dirContext): try dirContext.requireNotSrcRootDir(identifier)
                case .none: break
            }
        }
        /// ``CopyDirContext/requireNotDstRootDir(_:)`` of the directory copy in progress, passing outside one, as for
        /// the source root, read before the context is made.
        func requireNotDstRootDir(_ identifier: CheckedFileIdentifier?) throws(LowLevelError) {
            switch dirContext {
                case .some(let dirContext): try dirContext.requireNotDstRootDir(identifier)
                case .none: break
            }
        }
        #if canImport(WinSDK)
        var dirStackTopHasPermissionsInheritanceFinalized: Bool {
            switch dirContext {
                case .some(let dirContext): dirContext.stackTopHasPermissionsInheritanceFinalized
                case .none: true
            }
        }
        var dirStackTopFinalPermissions: WindowsRawSecurityDescriptor.View? {
            switch dirContext {
                case .some(let dirContext): dirContext.stackTopFinalPermissions
                case .none: nil
            }
        }
        #endif
    }


    enum State: ~Copyable {
        case ready
        case copying(CopyContext = .init())
        case ended(cancelled: Bool = false)

        var `case`: Case {
            switch self {
                case .ready: .ready
                case .copying: .copying
                case .ended: .ended
            }
        }

        enum Case: Equatable {
            case ready, copying, ended
        }

    }


    struct RecursiveCopyErrorCollector {

        /// The report is only materialized once there is something to put in it, since
        /// ``RecursiveCopyResult/NonEmptyItemErrorList`` cannot represent an empty error list.
        enum LazyErrors {
            case none
            case some(RecursiveCopyResult.NonEmptyItemErrorList)
            var value: RecursiveCopyResult.NonEmptyItemErrorList? {
                switch self {
                    case .none: return nil
                    case .some(let errors): return errors
                }
            }
        }

        let srcRootPath: FilePath
        let dstRootPath: FilePath
        let strategy: ErrorStrategy

        var currentItemRelativePath: FilePath = .init(root: nil) {
            didSet { assert(currentItemRelativePath.isRelative, "currentItemRelativePath must be relative") }
        }
        private(set) var errors: LazyErrors = .none
        private(set) var aborted: Bool = false
        

        init(srcRootPath: FilePath, dstRootPath: FilePath, strategy: ErrorStrategy) {
            self.srcRootPath = srcRootPath
            self.dstRootPath = dstRootPath
            self.strategy = strategy
        }


        private mutating func collect(_ error: RecursiveCopyResult.SingleItemError) {
            switch errors {
                case .none:
                    errors = .some([error])
                case .some(var existing):
                    existing.append(error)
                    errors = .some(existing)
            }
        }


        mutating func handleError(
            _ error: LowLevelError, 
            operation: RecursiveCopyResult.ItemOperation
        ) throws(RecursiveCopyAbortError) {
            assert(aborted == false, "Should not handle further error after aborted")
            let error = RecursiveCopyResult.SingleItemError(
                itemRelativePath: currentItemRelativePath, operation: operation, code: error.systemCode, kind: error.kind
            )
            let (collect, abort) = strategy.handleError(error)
            if collect {
                self.collect(error)
            }
            if abort {
                aborted = true
                throw .errorAborted
            }
        }


        mutating func handleErrorAndAbort(
            _ error: LowLevelError,
            operation: RecursiveCopyResult.ItemOperation
        ) throws(RecursiveCopyAbortError) -> Never {
            assert(aborted == false, "Should not handle further error after aborted")
            defer { aborted = true }
            try handleError(error, operation: operation)
            throw .errorAborted
        }


        /// Aborts without registering a new item error: for use where the error has already been
        /// reported through ``handleError(_:operation:)`` but the copy cannot continue regardless of
        /// what the strategy decided, where the copy is to end with nothing to report, or when
        /// cancellation is requested (`cancelled: true`).
        mutating func abort(cancelled: Bool = false) throws(RecursiveCopyAbortError) -> Never {
            assert(aborted == false, "Should not abort after aborted")
            aborted = true
            throw cancelled ? .cancelled : .errorAborted
        }


        mutating func execute<R: ~Copyable>(
            operation: @autoclosure () -> RecursiveCopyResult.ItemOperation, 
            _ task: () throws -> R
        ) throws(RecursiveCopyAbortError) -> R? {
            do {
                return try task()
            } catch let error as LowLevelError {
                try handleError(error, operation: operation())
                return nil
            } catch let error as RecursiveCopyAbortError {
                throw error
            } catch {
                preconditionFailure(
                    "Unexpected error type \(Swift.type(of: error)) thrown from copy operation \(operation()) for item at \(currentItemRelativePath): \(error)"
                )
            }
        }


        mutating func executeAndAbortOnError<R: ~Copyable>(
            operation: @autoclosure () -> RecursiveCopyResult.ItemOperation,
            _ task: () throws -> R
        ) throws(RecursiveCopyAbortError) -> R {
            do {
                return try task()
            } catch let error as LowLevelError {
                try handleErrorAndAbort(error, operation: operation())
            } catch let error as RecursiveCopyAbortError {
                throw error
            } catch {
                preconditionFailure(
                    "Unexpected error type \(Swift.type(of: error)) thrown from copy operation \(operation()) for item at \(currentItemRelativePath): \(error)"
                )
            }
        }

    }

}
