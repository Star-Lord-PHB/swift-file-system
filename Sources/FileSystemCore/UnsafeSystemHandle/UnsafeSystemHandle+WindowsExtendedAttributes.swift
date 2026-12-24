#if canImport(WinSDK)

import PlatformCLib



extension UnsafeSystemHandle {

    /// Queries the size in bytes of the `FILE_FULL_EA_INFORMATION` chain holding every extended attribute of the
    /// item.
    ///
    /// - Returns: The size of the chain in bytes, or `0` when the item has no extended attributes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/unsupported`` when the file system doesn't support
    ///   extended attributes.
    ///
    /// Requires no particular handle access right. Completes synchronously even on handles opened for asynchronous
    /// I/O.
    ///
    /// - Seealso: [NtQueryInformationFile function][nt-query-info]
    /// - Seealso: [FILE_EA_INFORMATION structure][file-ea-info]
    ///
    /// [nt-query-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/ntifs/nf-ntifs-ntqueryinformationfile
    /// [file-ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/ntifs/ns-ntifs-_file_ea_information
    public func extendedAttributesSize() throws(LowLevelError) -> UInt32 {
        var reportedSize = 0 as ULONG
        do {
            try execThrowingCFunction {
                GetFileExtendedAttributesSize(unsafeRawHandle, &reportedSize)
            }
        } catch where error.systemCode == .invalidFunction {
            throw error.overridingKind(.unsupported)
        }
        return UInt32(reportedSize)
    }

    /// Reads every extended attribute of the item into a ``WindowsRawExtendedAttributeList``.
    ///
    /// - Returns: A list owning the `FILE_FULL_EA_INFORMATION` chain, or an empty list when the item has no extended
    ///   attributes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/unsupported`` when the file system doesn't support
    ///   extended attributes.
    ///
    /// The handle requires `FILE_READ_EA`. Internally queries the size and retries if the attributes grow between
    /// calls. Completes synchronously even on handles opened for asynchronous I/O.
    ///
    /// - Seealso: [ZwQueryEaFile routine][zw-query-ea]
    /// - Seealso: [FILE_FULL_EA_INFORMATION structure][ea-info]
    ///
    /// [zw-query-ea]: https://learn.microsoft.com/windows-hardware/drivers/ddi/ntifs/nf-ntifs-zwqueryeafile
    /// [ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_full_ea_information
    public func extendedAttributes() throws(LowLevelError) -> WindowsRawExtendedAttributeList {
        var lastError = LowLevelError(kind: .insufficientBuffer)
        var lastSize = 0 as ULONG

        for _ in 0 ..< 8 {
            let reportedSize = ULONG(try extendedAttributesSize())
            guard reportedSize > 0 else {
                return WindowsRawExtendedAttributeList()
            }
            let doubled = lastSize > 0 ? min(lastSize * 2, 1 << 20) : reportedSize
            let size = max(reportedSize, doubled)
            lastSize = size

            let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
                byteCount: Int(size),
                alignment: MemoryLayout<ULONG>.alignment
            )
            var bytesReturned = 0 as ULONG

            do {
                try execThrowingCFunction {
                    QueryFileExtendedAttributes(unsafeRawHandle, buffer.unsafeRawPtr, size, &bytesReturned)
                }
            } catch where error.systemCode == .moreData
                || error.systemCode == .insufficientBuffer
                || error.systemCode == .badLength {
                lastError = error.overridingKind(.insufficientBuffer)
                continue
            } catch where error.systemCode == .invalidFunction {
                throw error.overridingKind(.unsupported)
            }

            guard bytesReturned > 0 else {
                return WindowsRawExtendedAttributeList()
            }
            return WindowsRawExtendedAttributeList(uncheckedBuffer: consume buffer, byteCount: Int(bytesReturned))
        }

        throw lastError
    }

    /// Writes a `FILE_FULL_EA_INFORMATION` chain to the item.
    ///
    /// - Parameter list: A view of the extended attribute chain to write. An empty view is a no-op.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/unsupported`` when the file system doesn't support
    ///   extended attributes.
    ///
    /// The handle requires `FILE_WRITE_EA`. Each entry replaces the attribute of the same name, an entry with an
    /// empty value deletes it, and other attributes on the item are kept. Names starting with `$Kernel.` are reserved
    /// for kernel mode and silently skipped. Completes synchronously even on handles opened for asynchronous I/O.
    ///
    /// - Seealso: [ZwSetEaFile routine][zw-set-ea]
    /// - Seealso: [FILE_FULL_EA_INFORMATION structure][ea-info]
    ///
    /// [zw-set-ea]: https://learn.microsoft.com/windows-hardware/drivers/ddi/ntifs/nf-ntifs-zwseteafile
    /// [ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_full_ea_information
    public func setExtendedAttributes(
        _ list: WindowsRawExtendedAttributeList.View
    ) throws(LowLevelError) {
        guard !list.isEmpty else { return }
        do {
            try list.withUnsafeRawBytes { buffer throws(LowLevelError) in
                try execThrowingCFunction {
                    SetFileExtendedAttributes(
                        unsafeRawHandle,
                        UnsafeMutableRawPointer(mutating: buffer.baseAddress),
                        ULONG(buffer.count)
                    )
                }
            }
        } catch where error.systemCode == .invalidFunction {
            throw error.overridingKind(.unsupported)
        }
    }

    /// Writes a `FILE_FULL_EA_INFORMATION` chain to the item.
    ///
    /// - Parameter list: The extended attribute chain to write. An empty list is a no-op.
    ///
    /// Forwards to the ``WindowsRawExtendedAttributeList/View`` overload.
    ///
    /// - Seealso: [ZwSetEaFile routine][zw-set-ea]
    /// - Seealso: [FILE_FULL_EA_INFORMATION structure][ea-info]
    ///
    /// [zw-set-ea]: https://learn.microsoft.com/windows-hardware/drivers/ddi/ntifs/nf-ntifs-zwseteafile
    /// [ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_full_ea_information
    public func setExtendedAttributes(
        _ list: borrowing WindowsRawExtendedAttributeList
    ) throws(LowLevelError) {
        try setExtendedAttributes(list.view)
    }

}

#endif
