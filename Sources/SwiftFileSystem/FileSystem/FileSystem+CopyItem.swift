import SystemPackage
import FileSystemCore


extension FileSystem {

    public func copyItem<ErrorStrategy: RecursiveCopyErrorStrategyProtocol>(
        at srcPath: FilePath,
        to dstPath: FilePath,
        followSrcRootSymlink: Bool = false,
        options: CopyItemOptions = .init(),
        errorStrategy: ErrorStrategy = .collectAndThrow
    ) throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned {
        return try CopyItemHandler.copyItem(
            at: srcPath,
            to: dstPath,
            followSrcRootSymlink: followSrcRootSymlink,
            options: options,
            errorStrategy: errorStrategy
        )
    }

}
