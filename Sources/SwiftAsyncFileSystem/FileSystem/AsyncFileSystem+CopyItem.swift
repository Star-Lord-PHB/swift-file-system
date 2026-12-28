import SystemPackage
import SwiftFileSystem
import class FileSystemCore.CancellationToken



extension AsyncFileSystem {

    @concurrent
    public func copyItem<ErrorStrategy: RecursiveCopyErrorStrategyProtocol>(
        at srcPath: FilePath,
        to dstPath: FilePath,
        followSrcRootSymlink: Bool = false,
        options: CopyItemOptions = .init(),
        errorStrategy: ErrorStrategy = .collectAndThrow,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction = { _ in .copy }
    ) async throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned {

        do {

            if Task.isCancelled {
                return try errorStrategy.reportResult(.init(
                    srcRootPath: srcPath, 
                    dstRootPath: dstPath, 
                    itemErrors: nil, 
                    operationCancelled: true
                ))
            }

            let cancellationToken = CancellationToken()

            return try await withTaskCancellationHandler {

                var handler = CopyItemHandler(
                    srcRootPath: srcPath,
                    dstRootPath: dstPath,
                    followSrcRootSymlink: followSrcRootSymlink,
                    options: options,
                    cancellationToken: cancellationToken,
                    errorStrategy: errorStrategy
                )

                while true {
                    let stepResult = await executor.run {
                        let deadline = MonotonicInstant.now() + Self.defaultMultiStepExecTimeSlice
                        var result: CopyItemHandler<ErrorStrategy>.StepResult
                        repeat {
                            result = handler.copyStep(onItem: onItem)
                        } while result == .paused && MonotonicInstant.now() < deadline
                        return result
                    }
                    if stepResult == .completed {
                        return try handler.reportResult()
                    }
                }

            } onCancel: {
                cancellationToken.cancel()
            }

        } catch let error as ErrorStrategy.ThrowedError {
            throw error
        } catch {
            preconditionFailure("Unexpected error type: \(error)")
        }

    }

}
