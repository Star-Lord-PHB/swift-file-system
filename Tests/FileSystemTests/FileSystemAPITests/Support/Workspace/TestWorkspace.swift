import Foundation
import SystemPackage
import Testing

/// An isolated filesystem workspace owned by one test instance.
///
/// Test suites should hold this type as a stored property instead of inheriting
/// filesystem helpers from a common base class.
extension FileSystemTestSupport {

    final class Workspace {

        static let parentDirectory = FilePath(URL.temporaryDirectory.path)
            .appending("swift-file-system-tests-v2")

        #if KEEP_FILE_SYSTEM_TEST_WORKSPACES
            static let defaultKeepArtifacts = true
        #else
            static let defaultKeepArtifacts = false
        #endif

        let root: FilePath

        private var hasCleanedUp = false

        /// The number of clock times handed out by `nextItemTimes()`.
        private var issuedItemTimes: Int64 = 0

        convenience init(
            parentDirectory: FilePath = Workspace.parentDirectory,
            keepArtifacts: Bool = Workspace.defaultKeepArtifacts
        ) throws {
            let test = try #require(Test.current, "Workspace must be created while a test is running")
            try self.init(name: test.name, parentDirectory: parentDirectory, keepArtifacts: keepArtifacts)
        }

        /// Makes a workspace named after `name` instead of the current test, for code that runs
        /// outside one: in the child process of an exit test `Test.current` is `nil`.
        init(
            name: String,
            parentDirectory: FilePath = Workspace.parentDirectory,
            keepArtifacts: Bool = Workspace.defaultKeepArtifacts
        ) throws {
            root = try Self.makeUniqueRoot(
                in: parentDirectory,
                testName: Self.sanitizedPathComponent(from: name)
            )
            self.keepArtifacts = keepArtifacts
        }

        deinit {
            try? cleanup()
        }

        private let keepArtifacts: Bool

        /// Resolves a test path to an absolute path inside the workspace.
        ///
        /// Accepts a workspace-relative path (resolved against the root without allowing
        /// lexical traversal outside of it) or an absolute path that already lies inside
        /// the workspace — so paths returned by other workspace APIs compose freely.
        /// Anything else traps.
        func path(_ itemPath: FilePath) -> FilePath {
            guard itemPath.isRelative else {
                let normalized = itemPath.lexicallyNormalized()
                precondition(
                    normalized.starts(with: root),
                    "Absolute test workspace paths must lie inside the workspace root: \(itemPath)"
                )
                return normalized
            }
            guard let resolved = root.lexicallyResolving(itemPath) else {
                preconditionFailure("Test workspace path escapes its root: \(itemPath)")
            }
            return resolved
        }

        func path(_ itemPath: String) -> FilePath {
            path(FilePath(itemPath))
        }

        /// Returns a diagnostic path relative to the workspace when possible.
        func diagnosticPath(for path: FilePath) -> FilePath {
            guard !path.isRelative, path.starts(with: root) else { return path }
            return FilePath(root: nil, path.components.dropFirst(root.components.count))
        }

        /// Removes the workspace. Calling this method more than once is harmless.
        func cleanup() throws {
            guard !hasCleanedUp else { return }

            if !keepArtifacts, FileManager.default.fileExists(atPath: root.string) {
                try FileManager.default.removeItem(at: URL(filePath: root.string))
            }
            hasCleanedUp = true
        }

        private static func sanitizedPathComponent(from name: String) -> String {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
            let scalars = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
            let sanitized = String(scalars).prefix(48)
            return sanitized.isEmpty ? "test" : String(sanitized)
        }

        private static func makeUniqueRoot(
            in parentDirectory: FilePath,
            testName: String
        ) throws -> FilePath {
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: URL(filePath: parentDirectory.string),
                withIntermediateDirectories: true
            )

            let processID = ProcessInfo.processInfo.processIdentifier
            while true {
                let testID = idSource.next()
                let candidate = parentDirectory.appending("\(testName)-p\(processID)-t\(testID)")

                // The counter guarantees uniqueness inside this process and the PID
                // separates concurrently running test processes. Checking for an
                // existing path also handles a stale directory after PID reuse.
                guard !fileManager.fileExists(atPath: candidate.string) else { continue }

                try fileManager.createDirectory(
                    at: URL(filePath: candidate.string),
                    withIntermediateDirectories: false
                )
                return candidate
            }
        }

        private static let idSource = AtomicIDSource()

    }

}

extension FileSystemTestSupport.Workspace {

    typealias Timestamp = FileSystemTestSupport.ItemMetadata.Timestamp

    // Items made in quick succession share their timestamps where the file system clock is
    // coarse: Windows advances file times once per clock interrupt (1–15.6 ms) and Linux by
    // default once per scheduler tick (4 ms at 250 Hz). A copy that never wrote a time would then
    // match its source anyway, so the creation APIs give every item they make its own creation
    // and modification time from a clock that starts at a fixed point in the past and advances one
    // second per item, in creation order; `stampModificationTime` takes the next tick as well, for
    // an item changed after it was made. The modification time is half a second after the
    // creation time, so no two items and no two fields share a value. Linux cannot write a
    // creation time and keeps the real one. The fractional part is a multiple of 100 ns, which
    // APFS, ext4 and NTFS store exactly, but not of a microsecond, so a copy that rounds times is
    // caught too.
    //
    // Access times are left alone: on Windows and Linux the payload read of a snapshot pushes an
    // older access time back to the present anyway, so a copy that never writes the access time
    // can still go unnoticed there. On APFS, which only pushes an access time older than the
    // modification time, the present access time of a workspace item stays put on reads until
    // `ageAccessTime` moves it back.

    /// The creation and modification time of the item made `tick` items after the first one.
    static func itemTimes(tick: Int64) -> (creation: Timestamp, modification: Timestamp) {
        // 2020-01-01T00:00:00.1234567Z and half a second later.
        (
            Timestamp(secondsSinceUnixEpoch: 1_577_836_800 + tick, nanoseconds: 123_456_700),
            Timestamp(secondsSinceUnixEpoch: 1_577_836_800 + tick, nanoseconds: 623_456_700)
        )
    }

    /// The times for the next item the workspace makes, or for the next `stampModificationTime`.
    func nextItemTimes() -> (creation: Timestamp, modification: Timestamp) {
        defer { issuedItemTimes += 1 }
        return Self.itemTimes(tick: issuedItemTimes)
    }

    /// Gives the item at `itemPath` the next clock modification time, after something other than
    /// the creation APIs changed it: writing its contents or one of its streams pushes its
    /// modification time to the present.
    func stampModificationTime(
        at itemPath: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try FileSystemTestSupport.writeTimes(
            creation: nil,
            access: nil,
            modification: nextItemTimes().modification,
            at: path(itemPath),
            sourceLocation: sourceLocation
        )
    }

}

extension FileSystemTestSupport.Workspace {

    private final class AtomicIDSource: @unchecked Sendable {

        private let lock = NSLock()
        private var value = UInt64(0)

        func next() -> UInt64 {
            lock.withLock {
                value += 1
                return value
            }
        }

    }

}
