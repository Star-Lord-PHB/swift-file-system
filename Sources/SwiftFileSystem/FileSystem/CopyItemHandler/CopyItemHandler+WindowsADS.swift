#if canImport(WinSDK)

import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// A named data stream (an alternate data stream) of a file, directory or symbolic link.
    struct WindowsAlternateDataStream {
        /// The name in the form `FileStreamInfo` reports it, `:name:$DATA`: a path relative to a handle of the item
        /// that opens the stream through
        /// `UnsafeSystemHandle.reOpen(at:withAccess:openOptions:attributes:creation:truncate:shareMode:creationPermissions:)`.
        let name: FilePath
        /// The size of the stream in bytes when it was listed.
        let size: Int64
    }



    /// A named data stream being copied, through handles to the stream itself on both sides.
    struct WindowsADSCopyContext: ~Copyable {
        /// The source stream, opened for asynchronous I/O.
        let srcHandle: UnsafeSystemHandle
        /// The stream created on the destination item, opened for synchronous I/O.
        let dstHandle: UnsafeSystemHandle

        /// Closes both handles. With `discardingDst`, the stream is left out of the copy first: what was written of it
        /// is deleted through a reopen of the destination stream handle (an empty name relative to it names the stream,
        /// not the item), which the DACL of the item may deny; the stream is emptied then, so that no partial content
        /// reaches the destination. The reopen does not follow a reparse point: relative to a stream of a link, it
        /// fails otherwise.
        consuming func close(discardingDst: Bool) throws(LowLevelError) {
            if discardingDst {
                do {
                    let deleteHandle = try dstHandle.reOpen(withAccess: .delete, openOptions: [.nonDirectoryFile, .openReparsePoint])
                    try deleteHandle.unlink()
                } catch {
                    try? dstHandle.truncate(to: 0)
                }
            }
            try srcHandle.close()
            try dstHandle.close()
        }
    }

}



extension CopyItemHandler {

    /// Lists the named data streams of the file, directory or symbolic link behind `handle`, leaving out the unnamed
    /// data stream of a file. The handle needs no particular access right.
    ///
    /// A file system without named streams fails with kind `.unsupported`.
    fileprivate static func getWindowsAlternateDataStreams(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(LowLevelError) -> [WindowsAlternateDataStream] {

        let nextEntryOffsetOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.NextEntryOffset)!
        let nameLengthOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.StreamNameLength)!
        let sizeOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.StreamSize)!
        let nameOffset = MemoryLayout<FILE_STREAM_INFO>.offset(of: \.StreamName)!
        let unnamedDataStreamName = Array("::$DATA".utf16)

        // FileStreamInfo tells no size it needs, and the number of streams has no limit: a buffer too small for the
        // whole list only fails, so it grows until the list fits.
        var bufferSize = 4096
        while true {

            let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
                byteCount: bufferSize,
                alignment: MemoryLayout<FILE_STREAM_INFO>.alignment
            )

            do {
                try execThrowingCFunction {
                    GetFileInformationByHandleEx(handle.unsafeRawHandle, FileStreamInfo, buffer.unsafeRawPtr, DWORD(bufferSize))
                }
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_MORE_DATA)) && bufferSize < 1 << 26 {
                bufferSize *= 2
                continue
            } catch where error.systemCode == .handleEOF {
                // A directory without named streams has no entry at all.
                return []
            } catch where error.systemCode == .invalidParameter || error.systemCode == .invalidFunction {
                // File systems without named streams, such as FAT, reject the request.
                throw error.overridingKind(.unsupported)
            }

            var streams = [WindowsAlternateDataStream]()
            var entry = UnsafeRawPointer(buffer.unsafeRawPtr)

            while true {

                let nameLength = Int(entry.load(fromByteOffset: nameLengthOffset, as: DWORD.self)) / MemoryLayout<WCHAR>.size
                let name = UnsafeBufferPointer(
                    start: (entry + nameOffset).assumingMemoryBound(to: CInterop.PlatformChar.self),
                    count: nameLength
                )

                if !name.elementsEqual(unnamedDataStreamName) {
                    // Copied into a terminated buffer, the name keeps every code unit, unpaired surrogates included.
                    let path = withUnsafeTemporaryAllocation(of: CInterop.PlatformChar.self, capacity: nameLength + 1) { terminated in
                        _ = terminated.initialize(fromContentsOf: name)
                        terminated[nameLength] = 0
                        return FilePath(platformString: terminated.baseAddress!)
                    }
                    streams.append(.init(name: path, size: entry.load(fromByteOffset: sizeOffset, as: Int64.self)))
                }

                let nextEntryOffset = Int(entry.load(fromByteOffset: nextEntryOffsetOffset, as: DWORD.self))
                guard nextEntryOffset != 0 else { break }
                entry += nextEntryOffset

            }

            return streams

        }

    }


    /// Whether the file system behind `handle` has named streams. When it cannot be told, it is assumed to have
    /// them, and any stream that cannot be created is reported.
    static func windowsVolumeSupportsNamedStreams(forHandle handle: borrowing UnsafeSystemHandle) -> Bool {
        var fileSystemFlags = 0 as DWORD
        guard GetVolumeInformationByHandleW(handle.unsafeRawHandle, nil, 0, nil, nil, &fileSystemFlags, nil, 0) else {
            return true
        }
        return fileSystemFlags & DWORD(FILE_NAMED_STREAMS) != 0
    }


    /// Lists the named streams of the source item behind `handle` that are to be copied: none when
    /// `windowsCopyAlternateDataStreams` is off or the source file system has no named streams. A failure to list
    /// them is reported, and the item is copied without them.
    mutating func listWindowsAlternateDataStreamsForCopy(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> [WindowsAlternateDataStream] {

        guard options.windowsCopyAlternateDataStreams else { return [] }

        do {
            return try Self.getWindowsAlternateDataStreams(forHandle: handle)
        } catch where error.kind == .unsupported {
            // A source on a file system without named streams has none.
            return []
        } catch {
            try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
            return []
        }

    }


    /// Opens the next stream of `context.pendingAlternateStreams` on both sides, removing the streams it goes through
    /// from the list, and stores it in `context.alternateStreamContext`; leaves that `nil` when none is left.
    ///
    /// The source stream is opened relative to the source handle, the destination stream is created relative to the
    /// destination handle: the handle of the temp item, or the copied directory itself, both with
    /// `context.streamOpenFlags`. Creating it is a fresh access check against the current DACL of the item, which must
    /// grant `FILE_WRITE_DATA | SYNCHRONIZE`, on a directory as on a file. A stream of the same name is emptied in the
    /// same open and overwritten: an existing directory the copy merges into may have one, a temp item has none to
    /// begin with. The stream shares delete only, so no one reads or writes it before the copy is complete, while the
    /// handle of a temp item, which holds `DELETE`, keeps working. A stream that has gone since it was listed is passed
    /// over; one that cannot be opened on either side is reported and passed over.
    mutating func openNextWindowsAlternateDataStream(
        of context: inout CopyItemContentContext
    ) throws(RecursiveCopyAbortError) {

        while !context.pendingAlternateStreams.isEmpty {

            let stream = context.pendingAlternateStreams.removeFirst()

            let srcStreamHandle: UnsafeSystemHandle
            do {
                srcStreamHandle = try context.srcHandle.reOpen(
                    at: stream.name,
                    withAccess: [.readData, .synchronize],
                    openOptions: context.streamOpenFlags
                )
            } catch where error.kind == .notFound {
                continue
            } catch {
                try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                continue
            }

            do throws(LowLevelError) {
                let dstStreamHandle = try context.dstHandle.reOpen(
                    at: stream.name,
                    withAccess: [.writeData, .synchronize],
                    openOptions: [context.streamOpenFlags, .synchronousIONonAlert],
                    creation: .createIfMissing,
                    truncate: true,
                    shareMode: .delete
                )
                context.alternateStreamContext = .init(srcHandle: srcStreamHandle, dstHandle: dstStreamHandle)
                context.srcOffset = 0
                return
            } catch {
                try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
            }

        }

    }

}

#endif
