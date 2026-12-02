import FileSystemCore
import SystemPackage
import PlatformCLib



#if canImport(WinSDK)
extension CopyItemHandler {

    /// Every extended attribute of a file, kept opaque: the `FILE_FULL_EA_INFORMATION` chain `NtQueryEaFile` returns,
    /// which `NtSetEaFile` accepts unchanged.
    struct WindowsOpaqueExtendedAttributeList: ~Copyable {
        /// The chain, `ULONG`-aligned as `NtSetEaFile` requires.
        let buffer: UnsafeOwnedMutableRawAutoPointer
        /// The length of the chain in bytes, never 0.
        let byteCount: Int
    }


    /// Reads every extended attribute of the file behind `handle`, or `nil` when it has none. The handle needs
    /// `FILE_READ_EA`.
    ///
    /// A file system without extended attributes fails with kind `.unsupported`.
    fileprivate static func getWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(LowLevelError) -> WindowsOpaqueExtendedAttributeList? {

        var lastError = LowLevelError.unknown
        var lastSize = 0 as ULONG

        // The attributes may grow between the size query and the read, which then fails for lack of room, and a
        // file system may report a size smaller than the chain needs. Each further round queries the size again
        // and at least doubles the buffer, up to well beyond the NTFS maximum of about 114 KiB.
        for _ in 0 ..< 4 {

            var reportedSize = 0 as ULONG
            do {
                try execThrowingCFunction {
                    GetFileExtendedAttributesSize(handle.unsafeRawHandle, &reportedSize)
                }
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_EAS_NOT_SUPPORTED))
                || error.systemCode == .invalidFunction {
                // File systems without extended attributes report STATUS_EAS_NOT_SUPPORTED, or reject the request
                // altogether with STATUS_INVALID_DEVICE_REQUEST.
                throw error.overridingKind(.unsupported)
            }
            guard reportedSize > 0 else { return nil }
            let size = max(reportedSize, min(lastSize * 2, 1 << 20))
            lastSize = size

            let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
                byteCount: Int(size),
                alignment: MemoryLayout<ULONG>.alignment
            )
            var bytesReturned = 0 as ULONG

            do {
                try execThrowingCFunction {
                    QueryFileExtendedAttributes(handle.unsafeRawHandle, buffer.unsafeRawPtr, size, &bytesReturned)
                }
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_MORE_DATA))
                || error.systemCode == .insufficientBuffer
                || error.systemCode == SystemErrorCode(rawValue: .init(ERROR_BAD_LENGTH)) {
                lastError = error
                continue
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_EAS_NOT_SUPPORTED))
                || error.systemCode == .invalidFunction {
                throw error.overridingKind(.unsupported)
            }

            guard bytesReturned > 0 else { return nil }
            return .init(buffer: buffer, byteCount: Int(bytesReturned))

        }

        throw lastError

    }


    /// Reads the extended attributes of the source item behind `handle` that are to be copied: `nil` when
    /// ``FileOperationOptions/MetadataCopyOptions/extendedAttributes`` is not selected, the item has none, or the
    /// source file system has none. A failure to read them is reported, and the item is copied without them.
    mutating func readWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> WindowsOpaqueExtendedAttributeList? {
        if options.metadataCopyOptions.contains(.extendedAttributes) {
            do {
                return try Self.getWindowsExtendedAttributes(forHandle: handle)
            } catch where error.kind == .unsupported {
                // ignored
            } catch {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
            }
        }
        return nil
    }


    /// Writes the extended attributes in `list` to the file behind `handle`. Each one replaces the attribute of
    /// the same name; the others are kept. The handle needs `FILE_WRITE_EA`.
    ///
    /// Names starting with `$Kernel.` belong to kernel mode and are skipped silently. A file system without
    /// extended attributes fails with kind `.unsupported`.
    fileprivate static func setWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle,
        with list: borrowing WindowsOpaqueExtendedAttributeList
    ) throws(LowLevelError) {
        do {
            try execThrowingCFunction {
                SetFileExtendedAttributes(handle.unsafeRawHandle, list.buffer.unsafeRawPtr, ULONG(list.byteCount))
            }
        } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_EAS_NOT_SUPPORTED))
            || error.systemCode == .invalidFunction {
            throw error.overridingKind(.unsupported)
        }
    }


    /// Writes the extended attributes of `srcMetadata`, skipped silently when the destination file system has none.
    mutating func writeWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle,
        srcMetadata: borrowing SrcMetadata
    ) throws(RecursiveCopyAbortError) {
        switch srcMetadata.extendedAttributes {
            case .some(let extendedAttributes):
                do {
                    try Self.setWindowsExtendedAttributes(forHandle: handle, with: extendedAttributes)
                } catch where error.kind == .unsupported {
                    // ignored
                } catch {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            case .none:
                break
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
