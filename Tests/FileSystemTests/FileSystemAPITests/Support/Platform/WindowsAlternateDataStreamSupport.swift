#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing



/// Native helpers for alternate data streams that never go through the library: a stream is
/// opened by its path form `item:name:$DATA` with backup semantics and
/// `FILE_FLAG_OPEN_REPARSE_POINT`, so on a symbolic link it is the link's own stream.
///
/// NOTE (surveyed on the Windows test machine): opened this way, a stream of a file link or of a
/// directory link (relative or absolute target) is created, read, written and locked on the link
/// itself, and the target, its streams and the target directory's entries stay as they were.
/// Without `FILE_FLAG_OPEN_REPARSE_POINT` the path form reaches the target's stream of a file link
/// and fails on a directory link with ERROR_DIRECTORY.
extension FileSystemTestSupport {

    /// Writes `contents` as the named stream `name` of the item at `path`, replacing the stream if
    /// it exists. A symbolic link at `path` is not followed.
    static func writeWindowsAlternateDataStream(
        _ name: String,
        contents: Data,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let handle = try openWindowsDataStream(
            name,
            at: path,
            access: DWORD(GENERIC_WRITE),
            disposition: DWORD(CREATE_ALWAYS),
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(handle) }
        var offset = 0
        while offset < contents.count {
            let chunkLength = min(contents.count - offset, Workspace.largeFileBlockSize)
            var written = DWORD(0)
            let succeeded = contents.withUnsafeBytes {
                WriteFile(handle, $0.baseAddress! + offset, DWORD(chunkLength), &written, nil)
            }
            let error = GetLastError()
            try #require(
                succeeded,
                "WriteFile failed with error \(error)",
                sourceLocation: sourceLocation
            )
            offset += Int(written)
        }
    }


    /// The sizes of the named streams of the item at `path`, keyed by stream name, from
    /// `FileStreamInfo`. Reads no stream, so it also works on streams no one may open for reading.
    /// A symbolic link at `path` is not followed.
    static func captureWindowsAlternateDataStreamSizes(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: Int64] {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(FILE_READ_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }

        var bufferSize = 4096
        while true {
            let buffer = UnsafeMutableRawPointer.allocate(
                byteCount: bufferSize,
                alignment: MemoryLayout<FILE_STREAM_INFO>.alignment
            )
            defer { buffer.deallocate() }
            if GetFileInformationByHandleEx(handle, FileStreamInfo, buffer, DWORD(bufferSize)) {
                let nameLengthOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.StreamNameLength)!
                let sizeOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.StreamSize)!
                let nameOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.StreamName)!
                var sizes = [String: Int64]()
                var entry = buffer
                while true {
                    let units = UnsafeBufferPointer(
                        start: (entry + nameOffset).assumingMemoryBound(to: UInt16.self),
                        count: Int(entry.load(fromByteOffset: nameLengthOffset, as: DWORD.self)) / 2
                    )
                    // The name comes as `:name:$DATA`; the unnamed stream is `::$DATA`.
                    let name = String(
                        decoding: units.dropFirst().dropLast(":$DATA".utf16.count),
                        as: UTF16.self
                    )
                    if !name.isEmpty {
                        sizes[name] = entry.load(fromByteOffset: sizeOffset, as: Int64.self)
                    }
                    let next = Int(entry.load(as: DWORD.self))
                    if next == 0 { return sizes }
                    entry += next
                }
            }
            let error = GetLastError()
            switch error {
                case DWORD(ERROR_HANDLE_EOF):
                    // No data stream at all: a directory without named streams.
                    return [:]
                case DWORD(ERROR_MORE_DATA):
                    bufferSize *= 2
                default:
                    try #require(
                        Bool(false),
                        "FileStreamInfo failed with error \(error)",
                        sourceLocation: sourceLocation
                    )
            }
        }
    }


    /// The named streams of the item at `path` and their contents, keyed by stream name. A
    /// symbolic link at `path` is not followed.
    static func captureWindowsAlternateDataStreams(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: Data] {
        let names = try captureWindowsAlternateDataStreamSizes(
            at: path,
            sourceLocation: sourceLocation
        ).keys
        var streams = [String: Data]()
        for name in names {
            let handle = try openWindowsDataStream(
                name,
                at: path,
                access: DWORD(GENERIC_READ),
                disposition: DWORD(OPEN_EXISTING),
                sourceLocation: sourceLocation
            )
            defer { CloseHandle(handle) }
            var contents = Data()
            var buffer = [UInt8](repeating: 0, count: Workspace.largeFileBlockSize)
            while true {
                var bytesRead = DWORD(0)
                let succeeded = buffer.withUnsafeMutableBytes {
                    ReadFile(handle, $0.baseAddress, DWORD($0.count), &bytesRead, nil)
                }
                let error = GetLastError()
                try #require(
                    succeeded,
                    "ReadFile failed with error \(error)",
                    sourceLocation: sourceLocation
                )
                if bytesRead == 0 { break }
                contents.append(contentsOf: buffer[..<Int(bytesRead)])
            }
            streams[name] = contents
        }
        return streams
    }


    /// Locks `length` bytes at `offset` of a data stream of the item at `path` exclusively until
    /// the returned lock is released: the named stream `name`, or the unnamed one for `nil`. Reads
    /// of the range through any other handle then fail with ERROR_LOCK_VIOLATION. A symbolic link
    /// at `path` is not followed.
    static func lockWindowsByteRange(
        ofStream name: String?,
        at path: FilePath,
        offset: Int64,
        length: Int64,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsByteRangeLock {
        let handle = try openWindowsDataStream(
            name,
            at: path,
            access: DWORD(GENERIC_READ),
            disposition: DWORD(OPEN_EXISTING),
            sourceLocation: sourceLocation
        )
        var overlapped = OVERLAPPED()
        overlapped.Offset = DWORD(truncatingIfNeeded: offset)
        overlapped.OffsetHigh = DWORD(truncatingIfNeeded: offset >> 32)
        let locked = LockFileEx(
            handle,
            DWORD(LOCKFILE_EXCLUSIVE_LOCK) | DWORD(LOCKFILE_FAIL_IMMEDIATELY),
            0,
            DWORD(truncatingIfNeeded: length),
            DWORD(truncatingIfNeeded: length >> 32),
            &overlapped
        )
        let error = GetLastError()
        if !locked { CloseHandle(handle) }
        try #require(locked, "LockFileEx failed with error \(error)", sourceLocation: sourceLocation)
        return WindowsByteRangeLock(handle: handle)
    }


    /// A byte-range lock held through a handle of its own; releasing it closes the handle.
    final class WindowsByteRangeLock {

        private var handle: HANDLE?


        fileprivate init(handle: HANDLE) {
            self.handle = handle
        }


        func release() {
            if let handle {
                CloseHandle(handle)
            }
            handle = nil
        }


        deinit {
            release()
        }

    }

}



extension FileSystemTestSupport {

    /// Opens the named stream `name` of the item at `path`, or the item's unnamed stream for
    /// `nil`, without following a symbolic link.
    private static func openWindowsDataStream(
        _ name: String?,
        at path: FilePath,
        access: DWORD,
        disposition: DWORD,
        sourceLocation: SourceLocation
    ) throws -> HANDLE {
        let streamPath = name.map { "\(path.string):\($0):$DATA" } ?? path.string
        let handle = streamPath.withCString(encodedAs: UTF16.self) { pathPointer in
            CreateFileW(
                pathPointer,
                access,
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                disposition,
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        let error = GetLastError()
        return try #require(
            handle == INVALID_HANDLE_VALUE ? nil : handle,
            "Opening \(streamPath) failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }

}

#endif
