import Foundation
import PlatformCLib
import SystemPackage
import Testing

/// Fixture-side file-time manipulation, independent of the library under test.
extension FileSystemTestSupport {

    /// Moves the access time of the item at `path` to `seconds` before the
    /// earlier of its access and modification time, without touching its
    /// modification time.
    ///
    /// Ending below the modification time lets the next read push the access
    /// time on APFS, which only updates an access time older than the
    /// modification time. Workspace items have a modification time far in the
    /// past (see `Workspace.nextItemTimes()`), so moving their present access
    /// time back by a day would not get there.
    ///
    /// Foundation's `setAttributes` cannot express this: writing any date
    /// attribute rewrites access and modification time together, which leaves
    /// the access time equal to the modification time, and APFS then does not
    /// update it on later reads.
    static func ageAccessTime(
        at path: FilePath,
        by seconds: Int64 = 86_400,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let times = try ItemMetadata.Times.capture(
            at: path,
            sourceLocation: sourceLocation
        )
        try writeAccessTime(
            min(times.access, times.modification).adding(seconds: -seconds),
            at: path,
            sourceLocation: sourceLocation
        )
    }


    /// Whether reads on `workspace`'s volume push access times forward.
    ///
    /// Access-time updates are a per-volume policy (relatime, `noatime`, NTFS
    /// `disablelastaccess`), so access-time tests probe first and cancel when
    /// updates are disabled. The probe file is created at a fixed path inside
    /// the workspace; call at most once per workspace.
    static func volumeUpdatesAccessTimeOnRead(
        in workspace: Workspace,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Bool {
        let probe = try workspace.makeFile(
            at: "access-time-read-probe",
            contents: "probe"
        )
        try ageAccessTime(at: probe, sourceLocation: sourceLocation)
        let before = try ItemMetadata.Times.capture(
            at: probe,
            sourceLocation: sourceLocation
        ).access
        try readOneByte(at: probe, sourceLocation: sourceLocation)
        let after = try ItemMetadata.Times.capture(
            at: probe,
            sourceLocation: sourceLocation
        ).access
        return after > before
    }


    /// Waits until the clock that stamps file times has passed `timestamp`, so that the next write
    /// to an item's metadata stamps a status-change time later than `timestamp`.
    ///
    /// Windows advances that clock once per clock interrupt (1–15.6 ms) and Linux once per
    /// scheduler tick (4 ms at 250 Hz) where the file system does not use fine-grained timestamps.
    /// A write in the same tick as the one that stamped `timestamp` stamps the same value, so a
    /// test that tells through an unchanged status-change time that something was not written
    /// waits first. Fails when the clock has not passed `timestamp` within a second.
    static func waitForFileTimeClock(
        toPass timestamp: ItemMetadata.Timestamp,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let deadline = currentFileTimeClock().adding(seconds: 1)
        while true {
            let now = currentFileTimeClock()
            if now > timestamp { return }
            try #require(
                now < deadline,
                "The file time clock did not pass \(timestamp) within a second",
                sourceLocation: sourceLocation
            )
            Thread.sleep(forTimeInterval: 0.001)
        }
    }


    /// Waits, as `waitForFileTimeClock(toPass:sourceLocation:)` does, until the clock has passed
    /// the latest status-change time in `snapshot`, so that a write to any item of the tree from
    /// then on shows in its status-change time. The latest is not always the root's: a fixture
    /// can touch nested items after their parents.
    static func waitForFileTimeClock(
        toPassChangesIn snapshot: TreeSnapshot,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let rootChange = snapshot.root.metadata.times.statusChange
        let latestChange = snapshot.descendants.values.reduce(rootChange) {
            max($0, $1.metadata.times.statusChange)
        }
        try waitForFileTimeClock(toPass: latestChange, sourceLocation: sourceLocation)
    }

}



#if !canImport(WinSDK)
extension FileSystemTestSupport {

    /// The present time of the clock that stamps file times: the coarse real-time clock on Linux,
    /// which the kernel reads for a file time unless the file system uses fine-grained
    /// timestamps, and the real-time clock elsewhere.
    fileprivate static func currentFileTimeClock() -> ItemMetadata.Timestamp {
        var now = timespec()
        #if os(Linux) || os(Android)
        clock_gettime(CLOCK_REALTIME_COARSE, &now)
        #else
        clock_gettime(CLOCK_REALTIME, &now)
        #endif
        return .init(platformTime: now)
    }

    #if canImport(Darwin) || os(FreeBSD)
    /// Lowers the birth time of the item at `path` to `target` while keeping
    /// its modification time.
    ///
    /// Uses the same platform semantics the copy implementation relies on:
    /// setting a modification time earlier than the current birth time also
    /// lowers the birth time. `target` must therefore be earlier than the
    /// item's current birth time; a later value is silently ignored by the
    /// platform.
    static func ageCreationTime(
        at path: FilePath,
        to target: ItemMetadata.Timestamp,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let times = try ItemMetadata.Times.capture(
            at: path,
            sourceLocation: sourceLocation
        )
        try writeTimes(
            creation: target,
            access: nil,
            modification: times.modification,
            at: path,
            sourceLocation: sourceLocation
        )
    }
    #endif


    /// Writes the given times of the item at `path` without following a symbolic link, and
    /// leaves each `nil` time as it is.
    ///
    /// On Darwin and FreeBSD a creation time is written the way `ageCreationTime` writes it, so it
    /// must be earlier than the item's current birth time and come with a modification time no
    /// earlier than itself. Other platforms cannot write a creation time and ignore it.
    static func writeTimes(
        creation: ItemMetadata.Timestamp?,
        access: ItemMetadata.Timestamp?,
        modification: ItemMetadata.Timestamp?,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(Darwin) || os(FreeBSD)
        if let creation {
            precondition(modification.map { $0 >= creation } == true)
            try writeTimes(
                access: nil,
                modification: creation,
                at: path,
                sourceLocation: sourceLocation
            )
        }
        #endif
        guard access != nil || modification != nil else { return }
        try writeTimes(
            access: access,
            modification: modification,
            at: path,
            sourceLocation: sourceLocation
        )
    }


    fileprivate static func writeAccessTime(
        _ access: ItemMetadata.Timestamp,
        at path: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        try writeTimes(
            access: access,
            modification: nil,
            at: path,
            sourceLocation: sourceLocation
        )
    }


    private static func writeTimes(
        access: ItemMetadata.Timestamp?,
        modification: ItemMetadata.Timestamp?,
        at path: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        func platformTime(_ timestamp: ItemMetadata.Timestamp?) -> timespec {
            guard let timestamp else {
                return timespec(tv_sec: 0, tv_nsec: .init(UTIME_OMIT))
            }
            return timespec(
                tv_sec: time_t(timestamp.secondsSinceUnixEpoch),
                tv_nsec: .init(timestamp.nanoseconds)
            )
        }
        let times = (platformTime(access), platformTime(modification))
        let result = path.withPlatformString { pathPointer in
            withUnsafePointer(to: times) { timesPointer in
                timesPointer.withMemoryRebound(to: timespec.self, capacity: 2) {
                    utimensat(AT_FDCWD, pathPointer, $0, AT_SYMLINK_NOFOLLOW)
                }
            }
        }
        try #require(result == 0, sourceLocation: sourceLocation)
    }


    fileprivate static func readOneByte(
        at path: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        let descriptor = path.withPlatformString { open($0, O_RDONLY) }
        try #require(descriptor >= 0, sourceLocation: sourceLocation)
        defer { close(descriptor) }
        var byte = UInt8(0)
        try #require(read(descriptor, &byte, 1) == 1, sourceLocation: sourceLocation)
    }

}
#endif



#if canImport(WinSDK)
extension FileSystemTestSupport {

    /// The present time of the clock that stamps file times, the system time, which advances once
    /// per clock interrupt.
    fileprivate static func currentFileTimeClock() -> ItemMetadata.Timestamp {
        var now = FILETIME()
        GetSystemTimeAsFileTime(&now)
        var ticks = LARGE_INTEGER()
        ticks.QuadPart = Int64(now.dwHighDateTime) << 32 | Int64(now.dwLowDateTime)
        return .init(platformTime: ticks)
    }


    /// Sets the creation time of the item at `path` to `target` while keeping its
    /// other times.
    ///
    /// Windows writes the creation time directly, without the lower-only restriction
    /// of the Darwin and FreeBSD birth time, so `target` may be any value.
    static func ageCreationTime(
        at path: FilePath,
        to target: ItemMetadata.Timestamp,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try writeTimes(
            creation: target,
            access: nil,
            modification: nil,
            at: path,
            sourceLocation: sourceLocation
        )
    }


    fileprivate static func writeAccessTime(
        _ access: ItemMetadata.Timestamp,
        at path: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        try writeTimes(
            creation: nil,
            access: access,
            modification: nil,
            at: path,
            sourceLocation: sourceLocation
        )
    }


    /// Writes the given times of the item at `path` without following a symbolic link, and
    /// leaves each `nil` time as it is.
    static func writeTimes(
        creation: ItemMetadata.Timestamp?,
        access: ItemMetadata.Timestamp?,
        modification: ItemMetadata.Timestamp?,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(FILE_WRITE_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }

        // `fileTimeSpec` already expresses the value relative to the 1601 epoch.
        func fileTime(_ timestamp: ItemMetadata.Timestamp?) -> FILETIME {
            guard let spec = timestamp?.fileTimeSpec else { return FILETIME() }
            let ticks = Int64(spec.seconds) * 10_000_000 + Int64(spec.nanoseconds) / 100
            return FILETIME(
                dwLowDateTime: DWORD(truncatingIfNeeded: ticks),
                dwHighDateTime: DWORD(truncatingIfNeeded: ticks >> 32)
            )
        }
        let succeeded = withUnsafePointer(to: fileTime(creation)) { creationPointer in
            withUnsafePointer(to: fileTime(access)) { accessPointer in
                withUnsafePointer(to: fileTime(modification)) { modificationPointer in
                    SetFileTime(
                        handle,
                        creation == nil ? nil : creationPointer,
                        access == nil ? nil : accessPointer,
                        modification == nil ? nil : modificationPointer
                    )
                }
            }
        }
        try #require(succeeded, sourceLocation: sourceLocation)
    }


    fileprivate static func readOneByte(
        at path: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                GENERIC_READ,
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                0,
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }
        var byte = UInt8(0)
        var bytesRead = DWORD(0)
        try #require(
            ReadFile(handle, &byte, 1, &bytesRead, nil) && bytesRead == 1,
            sourceLocation: sourceLocation
        )
    }

}
#endif
