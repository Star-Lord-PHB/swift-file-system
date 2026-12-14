#if canImport(WinSDK)

import SystemPackage
import Testing
import PlatformCLib



extension FileSystemTestSupport {

    /// Gives the item at `path` a reparse point whose tag, 0x1234, no filter is registered for. A tag that is not
    /// Microsoft's carries a GUID, and a directory must be empty.
    ///
    /// Opening the item without `FILE_OPEN_REPARSE_POINT` then fails with `ERROR_CANT_ACCESS_FILE`. The workspace's
    /// own removal through Foundation may not delete it, so callers delete it with `DeleteFileW` or
    /// `RemoveDirectoryW`.
    static func setUnhandledReparseTag(on path: FilePath, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let handle = path.withPlatformString {
            CreateFileW(
                $0,
                DWORD(GENERIC_WRITE),
                0,
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        let openError = GetLastError()
        let item = try #require(
            handle == INVALID_HANDLE_VALUE ? nil : handle,
            "CreateFileW failed with error \(openError)",
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(item) }
        // The tag, the length of the data after the GUID, a reserved field, the GUID, then the data.
        var reparseData = [UInt8]()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { reparseData.append(contentsOf: $0) }
        }
        append(UInt32(0x1234))
        append(UInt16(4))
        append(UInt16(0))
        reparseData.append(contentsOf: (0 ..< 16).map { UInt8($0 + 1) })
        append(UInt32(0x5EED))
        var bytesReturned = DWORD(0)
        let succeeded = reparseData.withUnsafeMutableBytes {
            DeviceIoControl(item, DWORD(FSCTL_SET_REPARSE_POINT), $0.baseAddress, DWORD($0.count), nil, 0, &bytesReturned, nil)
        }
        let error = GetLastError()
        try #require(succeeded, "FSCTL_SET_REPARSE_POINT failed with error \(error)", sourceLocation: sourceLocation)
    }

}

#endif
