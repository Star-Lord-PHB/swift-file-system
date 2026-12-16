#if canImport(WinSDK)

import FileSystemCore
import SystemPackage
import Testing
import PlatformCLib



extension FileSystemTestSupport {

    /// Gives the item at `path` a reparse point with `tag`, which no filter may be registered for. A tag that is not
    /// Microsoft's, such as the default one, carries a GUID and some data, and Microsoft's carry nothing here. A directory
    /// must be empty.
    ///
    /// Opening the item without `FILE_OPEN_REPARSE_POINT` then fails with `ERROR_CANT_ACCESS_FILE`. The workspace's
    /// own removal through Foundation may not delete it, so callers delete it with `DeleteFileW` or
    /// `RemoveDirectoryW`.
    static func setUnhandledReparseTag(
        _ tag: WindowsReparseTag = .init(rawValue: 0x1234),
        on path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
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
        let isMicrosoftTag = tag.rawValue & 0x8000_0000 != 0
        // The tag, the length of the data after the GUID, a reserved field, the GUID, then the data.
        var reparseData = [UInt8]()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { reparseData.append(contentsOf: $0) }
        }
        append(tag.rawValue)
        append(UInt16(isMicrosoftTag ? 0 : 4))
        append(UInt16(0))
        if !isMicrosoftTag {
            reparseData.append(contentsOf: (0 ..< 16).map { UInt8($0 + 1) })
            append(UInt32(0x5EED))
        }
        var bytesReturned = DWORD(0)
        let succeeded = reparseData.withUnsafeMutableBytes {
            DeviceIoControl(item, DWORD(FSCTL_SET_REPARSE_POINT), $0.baseAddress, DWORD($0.count), nil, 0, &bytesReturned, nil)
        }
        let error = GetLastError()
        try #require(succeeded, "FSCTL_SET_REPARSE_POINT failed with error \(error)", sourceLocation: sourceLocation)
    }


    /// Those of some links and junctions Windows creates for itself that their directory lists as reparse points without a
    /// tag. NTFS can leave the tag of an item out of the index of its directory, but a link or junction a test creates is
    /// listed with its tag, so the test reads these instead. It must not list the contents of one of them without
    /// following it, which can make NTFS put its tag into the index.
    ///
    /// Cancels the test if there are none.
    static func requireLinksListedWithoutTag(sourceLocation: SourceLocation = #_sourceLocation) throws -> [FilePath] {
        let candidates = [
            #"C:\Documents and Settings"#, #"C:\Users\All Users"#, #"C:\Users\Default User"#,
            #"C:\ProgramData\Application Data"#, #"C:\ProgramData\Desktop"#, #"C:\ProgramData\Documents"#,
            #"C:\ProgramData\Start Menu"#, #"C:\ProgramData\Templates"#
        ] as [FilePath]
        let links = try candidates.filter { path in
            var data = WIN32_FIND_DATAW()
            let find = path.withPlatformString { FindFirstFileW($0, &data) }
            let error = GetLastError()
            guard let find, find != INVALID_HANDLE_VALUE else {
                try #require(
                    error == DWORD(ERROR_FILE_NOT_FOUND) || error == DWORD(ERROR_PATH_NOT_FOUND),
                    "FindFirstFileW failed with error \(error) for \(path)",
                    sourceLocation: sourceLocation
                )
                return false
            }
            FindClose(find)
            return data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 && data.dwReserved0 == 0
        }
        guard !links.isEmpty else {
            try Test.cancel(
                "None of the links Windows creates that this test knows is listed without its reparse tag",
                sourceLocation: sourceLocation
            )
        }
        return links
    }

}

#endif
