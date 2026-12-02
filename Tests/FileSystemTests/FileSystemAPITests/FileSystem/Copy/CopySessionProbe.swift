import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



// Helpers for the suites that drive `CopyItemHandler` one `copyStep()` at a time.
extension FileSystemAPITests.CopyTests {

    typealias CopyErrorStrategy = FileOperationOptions.RecursiveCopyErrorStrategyProtocol


    /// The shape of a handler's state between two steps, without the contexts themselves.
    enum SessionState: Equatable {
        case ready
        case copying(hasDirectory: Bool, hasItem: Bool)
        case ended(cancelled: Bool)
    }


    static func sessionState<S: CopyErrorStrategy>(
        of handler: borrowing CopyItemHandler<S>
    ) -> SessionState? {
        switch handler.state {
            case .none: nil
            case .ready: .ready
            case .ended(let cancelled): .ended(cancelled: cancelled)
            case .copying(let context):
                .copying(hasDirectory: context.dirContext != nil, hasItem: context.itemContext != nil)
        }
    }


    #if os(Linux) || os(Android)
    /// The mechanism the file copy in progress is using, or nil while no file is in progress.
    static func contentMechanism<S: CopyErrorStrategy>(
        of handler: borrowing CopyItemHandler<S>
    ) -> CopyItemHandler<S>.CopyItemContentContext.ContentCopyMechanism? {
        switch handler.state {
            case .copying(let context):
                switch context.itemContext {
                    case .some(let itemContext): return itemContext.contentContext.mechanism
                    case .none: return nil
                }
            default: return nil
        }
    }
    #endif


    /// Steps `handler` until `condition` holds and returns the number of steps taken; fails the
    /// test if the copy completes or `defaultStepLimit` steps pass first.
    @discardableResult
    static func step<S: CopyErrorStrategy>(
        _ handler: inout CopyItemHandler<S>,
        until condition: (borrowing CopyItemHandler<S>) throws -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Int {
        var steps = 0
        while try !condition(handler) {
            try #require(
                steps < defaultStepLimit,
                "The copy did not reach the expected state within \(defaultStepLimit) steps",
                sourceLocation: sourceLocation
            )
            let result = handler.copyStep()
            steps += 1
            try #require(
                result == .paused,
                "The copy completed before reaching the expected state",
                sourceLocation: sourceLocation
            )
        }
        return steps
    }


    /// Steps `handler` to completion and returns the number of steps taken, counting the one
    /// that completed the copy. A copy that has not completed within `stepLimit` steps fails the
    /// test.
    @discardableResult
    static func stepToCompletion<S: CopyErrorStrategy>(
        _ handler: inout CopyItemHandler<S>,
        stepLimit: Int = defaultStepLimit,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Int {
        var steps = 1
        while handler.copyStep() == .paused {
            steps += 1
            try #require(
                steps <= stepLimit,
                "The copy did not complete within \(stepLimit) steps",
                sourceLocation: sourceLocation
            )
        }
        return steps
    }


    static let defaultStepLimit = 10_000

}
