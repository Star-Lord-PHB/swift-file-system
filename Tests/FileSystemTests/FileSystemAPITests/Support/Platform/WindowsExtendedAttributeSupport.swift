#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing



/// Native helpers for NTFS extended attributes that never go through the library: they call
/// `NtSetEaFile` and `NtQueryEaFile` from ntdll through `GetProcAddress`, on a handle opened with
/// backup semantics and `FILE_FLAG_OPEN_REPARSE_POINT`, so on a symbolic link they act on the
/// link's own extended attributes.
///
/// Each extended attribute is a `FILE_FULL_EA_INFORMATION` entry: `NextEntryOffset` (ULONG),
/// `Flags` (UCHAR), `EaNameLength` (UCHAR), `EaValueLength` (USHORT), then the name, a NUL and the
/// value; every entry but the last is padded to a 4-byte boundary.
///
/// NOTE (surveyed on the Windows test machine): NTFS stores names upper-cased; writing an entry
/// replaces the one of the same name and keeps the others, and an entry with an empty value is
/// not stored (an existing one is deleted). An item without extended attributes reports
/// STATUS_NO_EAS_ON_FILE.
extension FileSystemTestSupport {

    /// Cancels the test when the volume at `path` does not support NTFS extended attributes,
    /// using native `NtSetEaFile` directly without going through the library.
    static func requireWindowsExtendedAttributesAvailable(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let setEaFile = try ntdllFunction(
            "NtSetEaFile",
            as: NtSetEaFileFunction.self,
            sourceLocation: sourceLocation
        )
        let probeName = Data("SFS.CAP.PROBE".utf8)
        var setEntry = Data(count: 8)
        setEntry[5] = UInt8(probeName.count)
        withUnsafeBytes(of: UInt16(1).littleEndian) {
            setEntry.replaceSubrange(6 ..< 8, with: $0)
        }
        setEntry += probeName + [0, 0x42]

        let handle = try openWindowsItemForExtendedAttributes(
            at: path,
            access: DWORD(FILE_WRITE_EA),
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(handle) }

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: setEntry.count, alignment: 8)
        defer { buffer.deallocate() }
        setEntry.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: setEntry.count)

        var ioStatus = (UInt64(0), UInt64(0))
        let status = withUnsafeMutableBytes(of: &ioStatus) {
            setEaFile(handle, $0.baseAddress!, buffer, ULONG(setEntry.count))
        }
        if status == 0 {
            try writeWindowsExtendedAttributes(["SFS.CAP.PROBE": Data()], at: path, sourceLocation: sourceLocation)
            return
        }
        let code = UInt32(bitPattern: status)
        // STATUS_EAS_NOT_SUPPORTED (0xC000004F), STATUS_NOT_SUPPORTED (0xC00000BB),
        // STATUS_INVALID_DEVICE_REQUEST (0xC0000010).
        try #require(
            code == 0xC000_004F || code == 0xC000_00BB || code == 0xC000_0010,
            "Native NtSetEaFile probe failed with status 0x\(String(code, radix: 16))",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Extended attributes are not supported on the workspace file system (status 0x\(String(code, radix: 16)))",
            sourceLocation: sourceLocation
        )
    }


    /// Writes `attributes` as extended attributes of the item at `path`, keyed by name. A symbolic
    /// link at `path` is not followed.
    static func writeWindowsExtendedAttributes(
        _ attributes: [String: Data],
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let setEaFile = try ntdllFunction(
            "NtSetEaFile",
            as: NtSetEaFileFunction.self,
            sourceLocation: sourceLocation
        )
        var entries = Data()
        for (index, (name, value)) in attributes.sorted(by: { $0.key < $1.key }).enumerated() {
            let nameBytes = Data(name.utf8)
            var entry = Data(count: 8)
            entry[5] = UInt8(nameBytes.count)
            withUnsafeBytes(of: UInt16(value.count).littleEndian) {
                entry.replaceSubrange(6 ..< 8, with: $0)
            }
            entry += nameBytes + [0] + value
            if index < attributes.count - 1 {
                entry += Data(count: (4 - entry.count % 4) % 4)
                withUnsafeBytes(of: UInt32(entry.count).littleEndian) {
                    entry.replaceSubrange(0 ..< 4, with: $0)
                }
            }
            entries += entry
        }

        let handle = try openWindowsItemForExtendedAttributes(
            at: path,
            access: DWORD(FILE_WRITE_EA),
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(handle) }
        // NtSetEaFile wants the chain ULONG-aligned.
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(entries.count, 1), alignment: 8)
        defer { buffer.deallocate() }
        entries.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: entries.count)
        var ioStatus = (UInt64(0), UInt64(0))
        let status = withUnsafeMutableBytes(of: &ioStatus) {
            setEaFile(handle, $0.baseAddress!, buffer, ULONG(entries.count))
        }
        try #require(
            status == 0,
            "NtSetEaFile failed with status 0x\(String(UInt32(bitPattern: status), radix: 16))",
            sourceLocation: sourceLocation
        )
    }


    /// The extended attributes of the item at `path`, keyed by name as NTFS stores it (upper
    /// case). A symbolic link at `path` is not followed.
    static func captureWindowsExtendedAttributes(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: Data] {
        let queryEaFile = try ntdllFunction(
            "NtQueryEaFile",
            as: NtQueryEaFileFunction.self,
            sourceLocation: sourceLocation
        )
        let handle = try openWindowsItemForExtendedAttributes(
            at: path,
            access: DWORD(FILE_READ_EA),
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(handle) }
        // Large enough for the most NTFS keeps on one item (about 114 KiB).
        let bufferSize = 1 << 17
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        var ioStatus = (UInt64(0), UInt64(0))
        // Every entry from the first: no single-entry return, no name list, restart the scan.
        let status = withUnsafeMutableBytes(of: &ioStatus) {
            queryEaFile(handle, $0.baseAddress!, buffer, ULONG(bufferSize), 0, nil, 0, nil, 1)
        }
        let statusNoEasOnFile = Int32(bitPattern: 0xC000_0052)
        if status == statusNoEasOnFile { return [:] }
        try #require(
            status == 0,
            "NtQueryEaFile failed with status 0x\(String(UInt32(bitPattern: status), radix: 16))",
            sourceLocation: sourceLocation
        )

        var attributes = [String: Data]()
        var entry = UnsafeRawPointer(buffer)
        while true {
            let next = Int(entry.load(as: UInt32.self))
            let nameLength = Int(entry.load(fromByteOffset: 5, as: UInt8.self))
            let valueLength = Int(entry.load(fromByteOffset: 6, as: UInt16.self))
            let name = String(
                decoding: UnsafeRawBufferPointer(start: entry + 8, count: nameLength),
                as: UTF8.self
            )
            attributes[name] = Data(bytes: entry + 8 + nameLength + 1, count: valueLength)
            if next == 0 { return attributes }
            entry += next
        }
    }

}



extension FileSystemTestSupport {

    private typealias NtSetEaFileFunction = @convention(c) (
        HANDLE?, UnsafeMutableRawPointer, UnsafeMutableRawPointer, ULONG
    ) -> Int32

    private typealias NtQueryEaFileFunction = @convention(c) (
        HANDLE?, UnsafeMutableRawPointer, UnsafeMutableRawPointer, ULONG, UInt8,
        UnsafeMutableRawPointer?, ULONG, UnsafeMutablePointer<ULONG>?, UInt8
    ) -> Int32


    /// Looks up an ntdll function; the WinSDK module does not expose the NT API (winternl.h).
    private static func ntdllFunction<Function>(
        _ name: String,
        as type: Function.Type,
        sourceLocation: SourceLocation
    ) throws -> Function {
        let module = "ntdll.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }
        let function = try #require(
            GetProcAddress(module, name),
            "ntdll has no \(name)",
            sourceLocation: sourceLocation
        )
        return unsafeBitCast(function, to: type)
    }


    private static func openWindowsItemForExtendedAttributes(
        at path: FilePath,
        access: DWORD,
        sourceLocation: SourceLocation
    ) throws -> HANDLE {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                access,
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        let error = GetLastError()
        return try #require(
            handle == INVALID_HANDLE_VALUE ? nil : handle,
            "CreateFileW failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }

}

#endif
