import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Access time")
    struct AccessTimeTests {

        typealias Support = FileSystemAPITests.Support
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: No file whose access time is asserted is a .txt file: the Windows search indexer reads one
// soon after it is made or its times are written, which pushes its access time.
extension FileSystemAPITests.CopyTests.AccessTimeTests {

    /// Ages the item's access time and captures the resulting times.
    ///
    /// Nothing may read the item's contents (or enumerate it, for a directory) between
    /// this call and the copy, or the aged access time is pushed before the copy can
    /// cache it.
    private func ageAccessTimeAndCapture(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Times {
        try Support.ageAccessTime(at: path, sourceLocation: sourceLocation)
        return try Times.capture(at: path, sourceLocation: sourceLocation)
    }


    /// Moves the access time of the file at `path` a day past its status-change time, where
    /// reads leave it: relatime updates only an access time not after the modification and
    /// status-change times or a day old, APFS only one before the modification time, and on a
    /// local Windows volume the asynchronous reads of the copy push none. POSIX reads a byte to
    /// check and cancels the test where the read moves it anyway (a strictatime mount); Windows
    /// does not check, as a plain read there moves an access time in the future back to the
    /// present.
    private func moveAccessTimeAheadOfReads(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let times = try Times.capture(at: path, sourceLocation: sourceLocation)
        try Support.writeTimes(
            creation: nil,
            access: times.statusChange.adding(seconds: 86_400),
            modification: nil,
            at: path,
            sourceLocation: sourceLocation
        )
        #if !canImport(WinSDK)
        let moved = try Times.capture(at: path, sourceLocation: sourceLocation).access
        let readHandle = try FileHandle(forReadingFrom: URL(filePath: path.string))
        _ = try readHandle.read(upToCount: 1)
        try readHandle.close()
        if try Times.capture(at: path, sourceLocation: sourceLocation).access != moved {
            try Test.cancel(
                "Reads on the volume move an access time in the future",
                sourceLocation: sourceLocation
            )
        }
        #endif
    }


    #if !canImport(WinSDK)
    @Test
    func `Copy does not restore the source access time by default`() throws {

        // NOTE: This is POSIX-only; on Windows the copy leaves the source access time
        // unchanged (see the Windows counterpart of this test).
        #if canImport(Darwin)
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)
        #endif

        let src = try workspace.makeFile(at: "src.bin", contents: "contents")
        let before = try ageAccessTimeAndCapture(at: src)
        try Support.waitForFileTimeClock(toPass: before.statusChange)

        try fileSystem.copyItem(at: src, to: workspace.path("dst.bin"))

        let after = try Times.capture(at: src)

        #if canImport(Darwin)
        #expect(after.access > before.access)
        #else
        // An in-kernel copy may leave the access time untouched even where plain reads push it
        // (as in the CI's Docker containers), which `requireAccessTimeUpdatesOnRead(in:)` cannot
        // detect since it probes with a plain read. Restoring the src access time is therefore
        // ruled out through the status-change time it would push instead.
        #expect(after.access >= before.access)
        #expect(after.statusChange == before.statusChange)
        #endif
        #expect(after.modification == before.modification)

    }
    #endif


    #if canImport(WinSDK)
    @Test
    func `Copy keeps the source access time by default`() throws {

        // NOTE: The copy reads the source through an asynchronous handle, which on a local
        // volume leaves the access time alone even though plain reads on the same volume push
        // it (the probe above proves the volume maintains access times). Over SMB the open of
        // the data and the reads push it. On POSIX, whether the copy pushes it is up to the
        // kernel — see the POSIX counterpart of this test.
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFile(at: "src.bin", contents: "contents")
        let before = try ageAccessTimeAndCapture(at: src)

        try fileSystem.copyItem(at: src, to: workspace.path("dst.bin"))

        let after = try Times.capture(at: src)
        #expect(after.access == before.access)
        #expect(after.modification == before.modification)

    }
    #endif


    @Test
    func `Destination receives the source access time cached before the copy`() throws {

        // No volume probe: the destination times are written explicitly from the cached
        // source values, which works whether or not the volume pushes access times.
        let src = try workspace.makeFile(at: "src.bin", contents: "contents")
        let dst = workspace.path("dst.bin")
        let srcBefore = try ageAccessTimeAndCapture(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        let dstTimes = try Times.capture(at: dst)
        #expect(dstTimes.access == srcBefore.access)
        #expect(dstTimes.modification == srcBefore.modification)

    }


    @Test
    func `preserveSrcAccessTime restores the source file access time`() throws {

        // NOTE: The copy writes the access time back only where its reads moved it. On Windows
        // on a local volume, and where an in-kernel copy does not push it (as in the CI's Docker
        // containers), nothing moves and nothing is written, so this holds there without a
        // write-back; "Session source access time" moves the access time between two steps to
        // pin the write-back itself.
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFile(at: "src.bin", contents: "contents")
        let before = try ageAccessTimeAndCapture(at: src)

        try fileSystem.copyItem(
            at: src,
            to: workspace.path("dst.bin"),
            options: .init(preserveSrcAccessTime: true)
        )

        let after = try Times.capture(at: src)
        #expect(after.access == before.access)
        #expect(after.modification == before.modification)

    }


    #if canImport(Darwin)
    @Test
    func `Restoring the access time keeps the status-change time`() throws {

        // NOTE: APFS does not dirty the status-change time when an access time is
        // written back; on Linux the same restore pushes it (see the Linux-only
        // counterpart of this test).
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFile(at: "src.bin", contents: "contents")
        let before = try ageAccessTimeAndCapture(at: src)

        try fileSystem.copyItem(
            at: src,
            to: workspace.path("dst.bin"),
            options: .init(preserveSrcAccessTime: true)
        )

        let after = try Times.capture(at: src)
        #expect(after.access == before.access)
        #expect(after.statusChange == before.statusChange)

    }
    #endif


    #if os(Linux) || os(Android)
    @Test
    func `Restoring a directory's access time updates its status-change time`() throws {

        // NOTE: Linux pushes the status-change time when the copy writes back an access time
        // it moved; macOS/APFS leaves it untouched (see the Darwin-only counterpart of this
        // test). The copy writes an access time back only where it moved, and an in-kernel
        // copy of a file may not move it (as in the CI's Docker containers), so the source is
        // a directory, whose listing is a plain read like the volume probe. Source-side
        // "unchanged" assertions after a preserving copy must therefore not include the
        // status-change time on Linux for the items whose access times the copy moved.
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeDirectory(at: "src")
        let before = try ageAccessTimeAndCapture(at: src)
        try Support.waitForFileTimeClock(toPass: before.statusChange)

        try fileSystem.copyItem(
            at: src,
            to: workspace.path("dst"),
            options: .init(preserveSrcAccessTime: true)
        )

        let after = try Times.capture(at: src)
        #expect(after.access == before.access)
        #expect(after.statusChange > before.statusChange)

    }
    #endif


    @Test
    func `A preserving copy keeps the access and status-change times of a source file whose access time it does not move`() throws {

        // NOTE: The copy writes the cached access time back only where it moved, as the write
        // pushes the status-change time on Linux and on Windows. APFS leaves the status-change
        // time alone when an access time is written, so on Darwin this holds either way.
        let src = try workspace.makeFile(at: "src.bin", contents: "contents")
        try moveAccessTimeAheadOfReads(at: src)
        let before = try Times.capture(at: src)
        try Support.waitForFileTimeClock(toPass: before.statusChange)

        try fileSystem.copyItem(
            at: src,
            to: workspace.path("dst.bin"),
            options: .init(preserveSrcAccessTime: true)
        )

        let after = try Times.capture(at: src)
        #expect(after.access == before.access)
        #expect(after.statusChange == before.statusChange)

    }


    @Test
    func `preserveSrcAccessTime restores directory access times across a tree`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.bin": .file(contents: "file contents"),
                "sub": [
                    "nested.bin": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = workspace.path("dst")
        let relativePaths = ["", "file.bin", "sub", "sub/nested.bin"]
        var srcTimesBefore = [Times]()
        for item in relativePaths {
            srcTimesBefore.append(try ageAccessTimeAndCapture(at: src.appending(item)))
        }

        try fileSystem.copyItem(at: src, to: dst, options: .init(preserveSrcAccessTime: true))

        // Each directory the copy entered is written back when the copy leaves it, and each
        // file when the copy releases its source: on POSIX through the descriptor that read
        // it, before closing it; on Windows through a reopen once the last handle that read it
        // is closed. On Windows on a local volume the copy reads files without moving their
        // access times, so only the directories are written there.
        for (item, expected) in zip(relativePaths, srcTimesBefore) {
            let srcAfter = try Times.capture(at: src.appending(item))
            #expect(srcAfter.access == expected.access, "src item: \(item)")
        }
        // The destination receives the cached (aged) values regardless of the option.
        for (item, expected) in zip(relativePaths, srcTimesBefore) {
            let dstTimes = try Times.capture(at: dst.appending(item))
            #expect(dstTimes.access == expected.access, "dst item: \(item)")
            #expect(dstTimes.modification == expected.modification, "dst item: \(item)")
        }

    }


    @Test
    func `Skip merge restores each skipped directory's own access time`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "new.bin": .file(contents: "src new")
                ]
            ]
        )
        let dst = try workspace.makeFixture(at: "dst", ["sub": [:]])
        let srcSub = src.appending("sub")
        let srcNew = srcSub.appending("new.bin")
        let srcBefore = try ageAccessTimeAndCapture(at: src)
        let srcSubBefore = try ageAccessTimeAndCapture(at: srcSub)
        let srcNewBefore = try ageAccessTimeAndCapture(at: srcNew)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .skip, preserveSrcAccessTime: true)
        )

        // A skipped directory restores its own pre-copy access time, not anything
        // derived from the existing destination.
        #expect(try Times.capture(at: src).access == srcBefore.access)
        #expect(try Times.capture(at: srcSub).access == srcSubBefore.access)
        #expect(try Times.capture(at: srcNew).access == srcNewBefore.access)
        // The missing file is still copied into the skipped directory, with cached times.
        let dstNewTimes = try Times.capture(at: dst.appending("sub/new.bin"))
        #expect(dstNewTimes.access == srcNewBefore.access)
        #expect(dstNewTimes.modification == srcNewBefore.modification)

    }


    /// Where a source symbolic link sits in a copy.
    enum LinkPosition: String, CaseIterable {
        /// An entry of the source directory.
        case inTree
        /// The root of the copy, copied into a parent that does not exist: the copy fails once
        /// it has read the link.
        case asRootIntoMissingParent
    }


    @Test(arguments: LinkPosition.allCases)
    func `A source symbolic link gets its own cached access time back without its target's times changing`(
        position: LinkPosition
    ) throws {

        // NOTE: Linux pushes the access time of a link that is read. Darwin does not, so this
        // holds there without a write-back, and may on Windows, where whether reading the
        // reparse data of a link pushes it is unmeasured.
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)
        try Support.requireSymlinkCopyAvailable(in: workspace)

        let target = try workspace.makeFile(at: "target.bin", contents: "target contents")
        let src = switch position {
            case .inTree: try workspace.makeDirectory(at: "src")
            case .asRootIntoMissingParent: workspace.path("src-link")
        }
        let link = try workspace.makeSymlink(
            at: position == .inTree ? src.appending("link") : src,
            pointingTo: target
        )
        let linkBefore = try ageAccessTimeAndCapture(at: link)
        let targetBefore = try Times.capture(at: target)

        _ = fileSystem.copyItem(
            at: src,
            to: position == .inTree ? workspace.path("dst") : workspace.path("missing/dst"),
            options: .init(preserveSrcAccessTime: true),
            errorStrategy: .collectAndReturn
        )

        #expect(try Times.capture(at: link).access == linkBefore.access)
        #expect(try Times.capture(at: target) == targetBefore)

    }


    @Test
    func `Abort restores source directory access times and skips destination times`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "clash": [
                        "inner.txt": .file(contents: "src inner")
                    ]
                ]
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "sub": [
                    "clash": .file(contents: "dst clash")
                ]
            ]
        )
        let srcSub = src.appending("sub")
        let dstSub = dst.appending("sub")
        let srcBefore = try ageAccessTimeAndCapture(at: src)
        let srcSubBefore = try ageAccessTimeAndCapture(at: srcSub)
        let dstBefore = try Times.capture(at: dst)
        let dstSubBefore = try Times.capture(at: dstSub)

        #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(preserveSrcAccessTime: true),
                errorStrategy: .abortOnError
            )
        }

        // The abort's cleanup writes back every source directory still on the stack, all of
        // which the copy entered.
        #expect(try Times.capture(at: src).access == srcBefore.access)
        #expect(try Times.capture(at: srcSub).access == srcSubBefore.access)
        // The unfinished destination directories never receive the source times. Their
        // access times cannot be compared to their own pre-copy values (on Windows the
        // failed creation attempt for an existing directory pushes its parent's access
        // time), but they must never become the source's aged values.
        let dstAfter = try Times.capture(at: dst)
        #expect(dstAfter.modification == dstBefore.modification)
        #expect(dstAfter.creation == dstBefore.creation)
        #expect(dstAfter.access != srcBefore.access)
        let dstSubAfter = try Times.capture(at: dstSub)
        #expect(dstSubAfter.modification == dstSubBefore.modification)
        #expect(dstSubAfter.creation == dstSubBefore.creation)
        #expect(dstSubAfter.access != srcSubBefore.access)

    }

}
