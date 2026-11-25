#if canImport(Darwin)

import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    mutating func copyDarwinACL(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) {
        guard options.metadataCopyOptions.contains([.darwinACL, .permissions]) else { return }
        do throws(LowLevelError) {
            try execThrowingCFunction {
                fcopyfile(srcHandle.unsafeRawHandle, dstHandle.unsafeRawHandle, nil, UInt32(COPYFILE_ACL))
            }
        } catch {
            try errorCollector.handleError(error, operation: .copyDarwinACL)
        }
    }

}

#endif
