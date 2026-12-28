import SystemPackage
import FileSystemCore


extension FileSystem {

    public func copyItem<ErrorStrategy: RecursiveCopyErrorStrategyProtocol>(
        at srcPath: FilePath,
        to dstPath: FilePath,
        followSrcRootSymlink: Bool = false,
        options: CopyItemOptions = .init(),
        errorStrategy: ErrorStrategy = .collectAndThrow,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction = { _ in .copy }
    ) throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned {
        return try CopyItemHandler.copyItem(
            at: srcPath,
            to: dstPath,
            followSrcRootSymlink: followSrcRootSymlink,
            options: options,
            errorStrategy: errorStrategy,
            onItem: onItem
        )
    }

}
