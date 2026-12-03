#if os(Linux) || os(Android)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileSystemTestSupport {

    /// Runs `body` and returns whether it opened the FIFO at `path`.
    ///
    /// The FIFO is held open for reading and writing while `body` runs, so an open of it by `body` finds both ends
    /// connected and returns at once instead of blocking the test. Opens are seen through an inotify watch, which
    /// neither a stat nor an `O_PATH` open triggers.
    static func opensFifo(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation,
        during body: () throws -> Void
    ) throws -> Bool {

        // Linux opens a FIFO for reading and writing without waiting for a peer.
        let holder = path.withPlatformString { open($0, O_RDWR | O_NONBLOCK | O_CLOEXEC) }
        try #require(holder >= 0, "open failed with errno \(errno)", sourceLocation: sourceLocation)
        defer { close(holder) }

        // The watch starts after the open above, so that open is not counted.
        let watcher = inotify_init1(O_NONBLOCK | O_CLOEXEC)
        try #require(watcher >= 0, "inotify_init1 failed with errno \(errno)", sourceLocation: sourceLocation)
        defer { close(watcher) }
        let watch = path.withPlatformString { inotify_add_watch(watcher, $0, UInt32(IN_OPEN)) }
        try #require(watch >= 0, "inotify_add_watch failed with errno \(errno)", sourceLocation: sourceLocation)

        try body()

        // An open queues its event before it returns, so every open by `body` is in the queue by now.
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = buffer.withUnsafeMutableBytes { read(watcher, $0.baseAddress, $0.count) }
        let error = errno
        guard count < 0 else { return true }
        try #require(error == EAGAIN, "Reading the inotify events failed with errno \(error)", sourceLocation: sourceLocation)
        return false

    }

}

#endif
