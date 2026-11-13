import Testing

import PlatformCLib

/// Process-wide resource counting for dedicated resource-lifetime tests.
///
/// Counts are affected by every concurrently running test in the process. Do
/// not use this helper in ordinary functional suites; it is reserved for the
/// serialized ResourceLifetime suite, which runs in its own process-exclusive
/// `TestExecutionGroup`.
extension FileSystemTestSupport {

    enum ProcessResourceLeakChecker {

        static func currentOpenResourceCount() throws -> Int64 {
            #if canImport(WinSDK)
                var count = DWORD(0)
                guard GetProcessHandleCount(GetCurrentProcess(), &count) else {
                    throw CountError.unableToReadOpenResourceCount
                }
                return Int64(count)

            #elseif os(macOS)
                // Without a buffer `proc_pidinfo` only reports a size covering the descriptor table, which does not
                // change when a descriptor is opened below its end; the descriptors themselves are listed and counted.
                // It reports a failure as 0, and a running process always has descriptors open.
                let entrySize = MemoryLayout<proc_fdinfo>.size
                let estimatedByteCount = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
                guard estimatedByteCount > 0 else {
                    throw CountError.unableToReadOpenResourceCount
                }
                let capacity = Int(estimatedByteCount) / entrySize + 64
                let buffer = UnsafeMutablePointer<proc_fdinfo>.allocate(capacity: capacity)
                defer { buffer.deallocate() }
                let byteCount = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, buffer, Int32(capacity * entrySize))
                guard byteCount > 0 else {
                    throw CountError.unableToReadOpenResourceCount
                }
                return Int64(Int(byteCount) / entrySize)

            #elseif canImport(Darwin)
                // libproc is macOS-only and there is no /proc, so probe every descriptor slot.
                var count = Int64(0)
                for fd in 0 ..< getdtablesize() where fcntl(fd, F_GETFD) != -1 {
                    count += 1
                }
                return count

            #else
                guard let directory = opendir("/proc/self/fd") else {
                    throw CountError.unableToReadOpenResourceCount
                }
                defer { closedir(directory) }

                var count = Int64(0)
                while readdir(directory) != nil {
                    count += 1
                }
                // Exclude `.` and `..`. The directory descriptor remains part of both
                // the before and after samples and therefore does not affect the delta.
                return count - 2
            #endif
        }

        /// Verifies that `operation` does not leak process-wide fd/handle resources.
        ///
        /// The operation first runs once as a warm-up, so resources the OS or runtime lazily
        /// creates on first use exist before any sample is taken. Each measurement attempt then
        /// samples the count, runs the operation `iterations` times and samples again: a
        /// deterministic per-call leak inflates the delta by at least `iterations`, while
        /// unrelated background activity only shifts it by a few. A non-zero delta retries the
        /// whole measurement (up to `attempts`), so one-off OS activity between two samples does
        /// not fail the check, while a real leak fails every attempt.
        static func expectNoLeak(
            iterations: Int = 8,
            attempts: Int = 3,
            sourceLocation: SourceLocation = #_sourceLocation,
            operation: () throws -> Void
        ) throws {
            try operation()

            var deltas = [Int64]()
            repeat {
                let before = try currentOpenResourceCount()
                for _ in 0 ..< iterations {
                    try operation()
                }
                let after = try currentOpenResourceCount()
                guard after != before else { return }
                deltas.append(after - before)
            } while deltas.count < attempts

            #expect(
                Bool(false),
                """
                Open process resource count changed on every attempt; \
                deltas per \(iterations) iterations: \(deltas)
                """,
                sourceLocation: sourceLocation
            )
        }

    }

}

extension FileSystemTestSupport.ProcessResourceLeakChecker {

    enum CountError: Error {
        case unableToReadOpenResourceCount
    }

}
