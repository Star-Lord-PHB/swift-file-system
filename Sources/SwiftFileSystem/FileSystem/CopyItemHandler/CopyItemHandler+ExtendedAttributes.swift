import FileSystemCore
import SystemPackage
import PlatformCLib



#if canImport(WinSDK)
extension CopyItemHandler {

    /// Reads the extended attributes of the source item behind `handle` that are to be copied, returning an empty list
    /// when ``MetadataCopyOptions/extendedAttributes`` is not selected, the item has none, or the source file system
    /// has none. A failure to read them is reported, and the item is copied without them.
    mutating func readWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> WindowsRawExtendedAttributeList {
        if options.metadataCopyOptions.contains(.extendedAttributes) {
            do {
                return try handle.extendedAttributes()
            } catch {
                if error.kind != .unsupported {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            }
        }
        return .init()
    }


    /// Writes the extended attributes of `srcMetadata`, skipped silently when the destination file system has none.
    mutating func writeWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle,
        srcMetadata: borrowing SrcMetadata
    ) throws(RecursiveCopyAbortError) {
        guard !srcMetadata.extendedAttributes.isEmpty else { return }
        do {
            try handle.setExtendedAttributes(srcMetadata.extendedAttributes)
        } catch {
            if error.kind != .unsupported {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
            }
        }
    }

}
#endif



#if canImport(Darwin)
extension CopyItemHandler {

    mutating func copyDarwinExtendedAttrs(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) {
        guard options.metadataCopyOptions.contains(.extendedAttributes) else { return }
        do throws(LowLevelError) {
            try execThrowingCFunction {
                fcopyfile(srcHandle.unsafeRawHandle, dstHandle.unsafeRawHandle, nil, UInt32(COPYFILE_XATTR))
            }
        } catch {
            try errorCollector.handleError(error, operation: .copyExtendedAttributes)
        }
    }

}
#endif
