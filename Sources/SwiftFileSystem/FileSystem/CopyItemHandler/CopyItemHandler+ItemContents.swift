import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// The content of an item whose copy spans steps, copied one block per step: the data of a regular file, then, on
    /// Windows, the named streams of a regular file, a symbolic link or a directory, one stream after another.
    struct CopyItemContentContext: ~Copyable {

        /// The source. On Windows, the handle the content of a regular file is read through, or the handle to a link
        /// or directory itself, opened without following it. Named streams are opened relative to it.
        let srcHandle: UnsafeSystemHandle
        /// The destination: the temp item of a regular file or a link, or a copied directory itself. Named streams are
        /// created relative to it.
        let dstHandle: UnsafeSystemHandle

        #if canImport(WinSDK)
        /// Whether the item has an unnamed data stream, copied before its named streams: a regular file.
        let hasMainStream: Bool
        /// The named streams still to copy, in order.
        var pendingAlternateDataStreams: [WindowsAlternateDataStream]
        /// The named stream being copied. `nil` while the main stream is, and otherwise only within a step.
        var alternateDataStreamContext: WindowsADSCopyContext? = nil
        /// The offset of the next block to read from the stream being copied: the main stream, then each named stream
        /// from 0. Source handles are opened for asynchronous I/O, which has no file position.
        var srcOffset: Int64 = 0

        /// The create options of every open of a named stream relative to a handle of the item, on either side.
        /// Relative to a link, an open without FILE_OPEN_REPARSE_POINT resolves through the link: with an absolute
        /// target it reaches the target's own stream; with a relative target it fails under a file link and, under a
        /// directory link, creates a file named after the target inside the target directory. A directory takes it
        /// as well, in case it has been replaced by a link meanwhile. An item with a main stream opens its streams
        /// relative to its data handle without it, so that a filter owning a reparse point serves them.
        var streamOpenFlags: WindowsNtOpenFlags {
            hasMainStream ? .nonDirectoryFile : [.nonDirectoryFile, .openReparsePoint]
        }
        #endif

        #if !canImport(WinSDK) && !canImport(Darwin)
        /// How the content is transferred. Starts with `copy_file_range`; a mechanism that turns out to be
        /// unusable for this pair of files before anything was transferred hands over to the next one.
        enum ContentCopyMechanism {
            case copyFileRange
            #if os(Linux) || os(Android)
            case sendfile
            #endif
            case readWrite
        }
        var mechanism: ContentCopyMechanism = .copyFileRange
        var srcOffset: off_t = 0
        var dstOffset: off_t = 0
        #endif

        /// Whether the copy has read from the source. On POSIX, set before the first block is read, whether the read
        /// succeeds or not. On Windows, set once data of the source is opened, which over SMB pushes its access time
        /// already: a regular file starts with it set, the exits between the open of its data handle and the making of
        /// its context writing the time back on their own, and a named stream sets it once opened. A link starts with
        /// it set as well, its reparse data being read before its context is made, and so does a directory commit made
        /// through a duplicate of the enumeration handle, which read the directory. Closing the item context or the
        /// directory commit that holds the context (``CopyItemContext/close()``,
        /// ``CopyDirContext/PendingDirCommit/close()``) writes the access time of the source back only then.
        var srcContentRead: Bool = false

    }


    enum ContentStepResult {
        case paused, completed
        /// The data of a regular file cannot be copied: the item is left out. A named stream that cannot be copied is
        /// reported and left out by the step itself.
        case failure(LowLevelError)
    }


    /// Takes the copy of the content of an item one step further.
    ///
    /// Each call does one thing: it copies one block of the stream being copied, the main stream of a regular file
    /// first; or, once that stream has ended, or when none has started yet (the first call for a link or a
    /// directory), it opens the next named stream. It returns `.completed` when no stream is left, and is not called
    /// again then. A call that opens a stream does not read it, so a stream takes one call more than its blocks. The
    /// callers write the metadata only after `.completed`.
    ///
    /// A named stream that cannot be copied is reported, what was written of it deleted, and the copy goes on with the
    /// next one. Throws only when a cancellation is requested or the error strategy aborts, with no named stream open
    /// and what was written of the stream being copied deleted: the callers only clean up the item itself.
    mutating func copyItemContentStep(
        _ context: inout CopyItemContentContext
    ) throws(RecursiveCopyAbortError) -> ContentStepResult {

        #if canImport(WinSDK)

        do {
            try checkCancellationRequest()
        } catch {
            if let streamContext = context.alternateDataStreamContext.take() {
                try? streamContext.close(discardingDst: true)
            }
            throw error
        }

        let copyingAlternateDataStream = context.alternateDataStreamContext != nil

        if copyingAlternateDataStream || context.hasMainStream {

            let blockResult = Result { () throws(LowLevelError) in
                switch context.alternateDataStreamContext {
                    case .some(let streamContext):
                        try copyWindowsDataBlock(from: streamContext.srcHandle, to: streamContext.dstHandle, offset: &context.srcOffset)
                    case .none:
                        try copyWindowsDataBlock(from: context.srcHandle, to: context.dstHandle, offset: &context.srcOffset)
                }
            }

            switch blockResult {
                case .success(.paused):
                    return .paused
                case .success(.completed) where copyingAlternateDataStream:
                    let streamContext = context.alternateDataStreamContext.take()!
                    do {
                        try streamContext.close(discardingDst: false)
                    } catch {
                        try errorCollector.handleError(error, operation: .releaseResources)
                    }
                case .success(.completed):
                    break
                case .failure(let error) where copyingAlternateDataStream:
                    // A named stream that cannot be copied is left out, the item is still copied.
                    let streamContext = context.alternateDataStreamContext.take()!
                    try? streamContext.close(discardingDst: true)
                    try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
                case .failure(let error):
                    return .failure(error)
            }

        }

        //// The main stream or a named stream is complete, or none has started yet: the named streams are copied one
        //// after another. The callers write the times and the DACL only once the content is complete, as writing a
        //// stream changes the former and creating one needs the latter to grant write access.
        try openNextAlternateDataStream(of: &context)
        return context.alternateDataStreamContext != nil ? .paused : .completed

        #else

        try checkCancellationRequest()

        context.srcContentRead = true

        do throws(LowLevelError) {

            #if canImport(Darwin)

            if fileContentCopyBuffer == nil {
                fileContentCopyBuffer = .init(count: 1024 * 1024)
            }

            let bytesRead = try fileContentCopyBuffer!.withUnsafeMutableBytes { (ptr) throws(LowLevelError) in
                try context.srcHandle.read(into: ptr)
            }

            if bytesRead == 0 { return .completed }

            try fileContentCopyBuffer!.withUnsafeBytes { (ptr) throws(LowLevelError) in
                var bytesWritten = 0 as Int64
                while bytesWritten < bytesRead {
                    bytesWritten += try context.dstHandle.write(contentsOf: ptr[Int(bytesWritten) ..< Int(bytesRead)])
                }
            }

            return .paused

            #else

            // A mechanism only hands over to the next one while nothing has been transferred yet: the offsets kept
            // here and the file positions the later mechanisms rely on agree only at zero. The cases are ordered by
            // preference, so handing over is a `fallthrough` into the next case.
            switch context.mechanism {

                case .copyFileRange:
                    // in-kernel copy with filesystem acceleration (reflink, server-side copy) where available. Every
                    // "not for this pair of files" outcome hands over: ENOSYS (no such syscall), EOPNOTSUPP and EINVAL
                    // (the filesystem or the kind of file is not supported) and EXDEV (any cross-filesystem copy since
                    // Linux 5.19)
                    let byteCopied = copy_file_range(
                        context.srcHandle.unsafeRawHandle, &context.srcOffset, context.dstHandle.unsafeRawHandle, &context.dstOffset,
                        8 * 1024 * 1024, 0
                    )
                    let unsupported = byteCopied < 0
                        && (errno == ENOSYS || errno == EOPNOTSUPP || errno == EXDEV || errno == EINVAL)
                    // A 0 before anything was copied hands over as well: for procfs and sysfs files, which report a
                    // size of 0, Linux 5.3 to 5.18 return 0 from a cross-filesystem copy instead of reporting it
                    // unsupported.
                    let handsOver = context.srcOffset == 0 && (unsupported || byteCopied == 0)
                    if handsOver {
                        #if os(Linux) || os(Android)
                        context.mechanism = .sendfile
                        #else
                        context.mechanism = .readWrite
                        #endif
                        fallthrough
                    }
                    // EINTR (interrupted) can be ignored and simply retry
                    guard byteCopied >= 0 else {
                        if errno == EINTR {
                            return .paused
                        }
                        try LowLevelError.assertError()
                    }
                    return byteCopied > 0 ? .paused : .completed

                #if os(Linux) || os(Android)
                case .sendfile:
                    // in-kernel copy through the splice path, which also works across filesystems. The destination is
                    // written at its file position, still 0 at this point. Sources without splice support (procfs,
                    // sysfs) report EINVAL.
                    let byteCopied = sendfile(
                        context.dstHandle.unsafeRawHandle, context.srcHandle.unsafeRawHandle, &context.srcOffset, 8 * 1024 * 1024
                    )
                    if byteCopied < 0 && (errno == EINVAL || errno == ENOSYS) && context.srcOffset == 0 {
                        context.mechanism = .readWrite
                        fallthrough
                    }
                    guard byteCopied >= 0 else {
                        if errno == EINTR {
                            return .paused
                        }
                        try LowLevelError.assertError()
                    }
                    return byteCopied > 0 ? .paused : .completed
                #endif

                case .readWrite:
                    // plain copy through a user-space buffer, for the pairs of files the kernel cannot copy itself
                    if fileContentCopyBuffer == nil {
                        fileContentCopyBuffer = .init(count: 1024 * 1024)
                    }
                    let bytesRead = try fileContentCopyBuffer!.withUnsafeMutableBytes { (ptr) throws(LowLevelError) in
                        try context.srcHandle.read(into: ptr)
                    }
                    guard bytesRead > 0 else { return .completed }
                    try fileContentCopyBuffer!.withUnsafeBytes { (ptr) throws(LowLevelError) in
                        var bytesWritten = 0 as Int64
                        while bytesWritten < bytesRead {
                            bytesWritten += try context.dstHandle.write(contentsOf: ptr[Int(bytesWritten) ..< Int(bytesRead)])
                        }
                    }
                    return .paused

            }

            #endif

        } catch {
            return .failure(error)
        }

        #endif

    }

}



#if canImport(WinSDK)
extension CopyItemHandler {

    /// Copies the next block of a data stream, the unnamed one of a file or a named one: reads up to 1 MiB from
    /// `srcHandle` at `offset` and writes it to `dstHandle` at its file position, advancing `offset`. Returns
    /// `.completed` once `offset` reaches the end of the source stream.
    ///
    /// `srcHandle` is opened for asynchronous I/O, which has no file position, so each block is read at its offset;
    /// a read at or past the end of the stream reports ERROR_HANDLE_EOF. `dstHandle` is opened for synchronous I/O.
    fileprivate mutating func copyWindowsDataBlock(
        from srcHandle: borrowing UnsafeSystemHandle,
        to dstHandle: borrowing UnsafeSystemHandle,
        offset: inout Int64
    ) throws(LowLevelError) -> StepResult {

        if fileContentCopyBuffer == nil {
            fileContentCopyBuffer = .init(count: 1024 * 1024)
        }

        var overlapped = WindowsOverlapped(offset: offset)
        let bytesRead: Int64
        do {
            bytesRead = try fileContentCopyBuffer!.withUnsafeMutableBytes { (ptr) throws(LowLevelError) in
                try srcHandle.read(into: ptr, overlapped: &overlapped).wait()
            }
        } catch where error.systemCode == .handleEOF {
            bytesRead = 0
        }
        guard bytesRead > 0 else { return .completed }

        try fileContentCopyBuffer!.withUnsafeBytes { (ptr) throws(LowLevelError) in
            var bytesWritten = 0 as Int64
            while bytesWritten < bytesRead {
                bytesWritten += try dstHandle.write(contentsOf: ptr[Int(bytesWritten) ..< Int(bytesRead)])
            }
        }
        offset += bytesRead

        return .paused

    }


    /// Opens the next stream of `context.pendingAlternateDataStreams` on both sides, removing the streams it goes
    /// through from the list, and stores it in `context.alternateDataStreamContext`; leaves that `nil` when none is
    /// left.
    ///
    /// The source stream is opened relative to the source handle, the destination stream is created relative to the
    /// destination handle: the handle of the temp item, or the copied directory itself, both with
    /// `context.streamOpenFlags`. Creating it is a fresh access check against the current DACL of the item, which must
    /// grant `FILE_WRITE_DATA | SYNCHRONIZE`, on a directory as on a file. A stream of the same name is emptied in the
    /// same open and overwritten: an existing directory the copy merges into may have one, a temp item has none to
    /// begin with. The stream shares delete only, so no one reads or writes it before the copy is complete, while the
    /// handle of a temp item, which holds `DELETE`, keeps working. A stream that has gone since it was listed is passed
    /// over; one that cannot be opened on either side is reported and passed over. Once a source stream is opened, the
    /// source counts as read (`context.srcContentRead`).
    fileprivate mutating func openNextAlternateDataStream(
        of context: inout CopyItemContentContext
    ) throws(RecursiveCopyAbortError) {

        while !context.pendingAlternateDataStreams.isEmpty {

            let stream = context.pendingAlternateDataStreams.removeFirst()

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
            // Over SMB, opening the stream for reading pushes the access time of the source already.
            context.srcContentRead = true

            do throws(LowLevelError) {
                let dstStreamHandle = try context.dstHandle.reOpen(
                    at: stream.name,
                    withAccess: [.writeData, .synchronize],
                    openOptions: [context.streamOpenFlags, .synchronousIONonAlert],
                    creation: .createIfMissing,
                    truncate: true,
                    shareMode: .delete
                )
                context.alternateDataStreamContext = .init(srcHandle: srcStreamHandle, dstHandle: dstStreamHandle)
                context.srcOffset = 0
                return
            } catch {
                try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
            }

        }

    }

}
#endif
