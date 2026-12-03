import Foundation
import SystemPackage
import Testing

@testable import FileSystemCore

#if canImport(WinSDK) || os(Linux) || os(Android)
import PlatformCLib
#endif

@Suite("File-system test support", .executionGroup(.default), .catchTestCancellation)
struct FileSystemTestSupportTests {

    typealias Support = FileSystemTestSupport

    @Test
    func `Workspace creates paths and cleans them up explicitly`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let otherWorkspace = try Support.Workspace(keepArtifacts: false)
        let root = workspace.root

        #expect(FileManager.default.fileExists(atPath: root.string))
        #expect(root != otherWorkspace.root)
        #expect(root.lastComponent?.string.contains("-p\(ProcessInfo.processInfo.processIdentifier)-t") == true)
        #expect(workspace.path("a/../b") == root.appending("b"))
        #if KEEP_FILE_SYSTEM_TEST_WORKSPACES
            #expect(Support.Workspace.defaultKeepArtifacts)
        #else
            #expect(!Support.Workspace.defaultKeepArtifacts)
        #endif

        try workspace.cleanup()

        #expect(!FileManager.default.fileExists(atPath: root.string))

    }

    @Test
    func `Workspace APIs accept absolute paths inside the workspace`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let directory = try workspace.makeDirectory(at: "parent")

        let file = try workspace.makeFile(at: directory.appending("file.txt"), contents: "contents")

        #expect(file == workspace.path("parent/file.txt"))
        #expect(workspace.path(directory) == directory)
        #expect(workspace.path(directory.appending("a/../b")) == directory.appending("b"))
        try Support.expectItemExistNoFollow(at: file)

    }

    @Test
    func `Fixture creation and tree snapshots preserve logical structure`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let fixture = [
            "file.txt": .file(contents: "root contents"),
            "link": .symlink(target: "file.txt"),
            "dangling-link": .symlink(target: "missing.txt"),
            "directory": [
                "nested.txt": .file(contents: "nested contents")
            ],
        ] as Support.Fixture

        let source = try workspace.makeFixture(at: "source", fixture)
        let destination = try workspace.makeFixture(at: "destination", fixture)
        let snapshot = try Support.TreeSnapshot.capture(at: source)

        #expect(snapshot.root.metadata.type == .typeDirectory)
        #expect(snapshot.descendants.count == 5)
        #expect(snapshot["file.txt"]?.payload == .file("root contents"))
        #expect(snapshot["link"]?.payload == .symlinkTarget("file.txt"))
        #expect(snapshot["dangling-link"]?.payload == .symlinkTarget("missing.txt"))
        #expect(snapshot["directory"]?.metadata.type == .typeDirectory)
        #expect(snapshot["directory/nested.txt"]?.payload == .file("nested contents"))

        try Support.expectTree(at: source, matches: snapshot, using: .unchanged)
        try Support.expectTree(at: destination, matches: snapshot, using: .logicalContents)

    }

    @Test
    func `Item snapshots can compare stable unchanged state`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try workspace.makeFile(at: "file.txt", contents: "contents")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        #expect(Support.ItemComparisonPolicy.unchanged.fields.contains(.accessTime))
        #expect(Support.ItemComparisonPolicy.unchanged.fields.contains(.statusChangeTime))
        #expect(Support.ItemComparisonPolicy.copiedItem.fields.contains(.accessTime))
        #expect(!Support.ItemComparisonPolicy.copiedItem.fields.contains(.statusChangeTime))
        #expect(Support.ItemComparisonPolicy.unchanged.fields.contains(.creationTime))
        #if os(Linux) || os(Android)
        #expect(!Support.ItemComparisonPolicy.copiedItem.fields.contains(.creationTime))
        #else
        #expect(Support.ItemComparisonPolicy.copiedItem.fields.contains(.creationTime))
        #endif
        #expect(Support.ItemComparisonPolicy.copiedItem.fields.contains(.permissions))
        #expect(
            !Support.ItemComparisonPolicy.copiedItem
                .excluding(.accessTime).fields.contains(.accessTime)
        )
        try Support.expectItem(at: path, matches: snapshot, using: .unchanged)

    }


    @Test
    func `FileTimeSpec conversion preserves timestamp precision`() {

        let timestamp = Support.ItemMetadata.Timestamp(
            secondsSinceUnixEpoch: 1_765_432_100,
            nanoseconds: 123_456_700
        )

        #expect(
            Support.ItemMetadata.Timestamp(
                fileTimeSpec: timestamp.fileTimeSpec
            ) == timestamp
        )

    }


    @Test
    func `FileTimeSpec conversion accounts for platform epoch`() {

        #if canImport(WinSDK)
        let platformSecondsAtUnixEpoch = 11_644_473_600
        #else
        let platformSecondsAtUnixEpoch = 0
        #endif
        let timestamp = Support.ItemMetadata.Timestamp(
            fileTimeSpec: .init(
                seconds: platformSecondsAtUnixEpoch,
                nanoseconds: 0
            )
        )

        #expect(timestamp.secondsSinceUnixEpoch == 0)
        #expect(timestamp.nanoseconds == 0)

    }

    @Test
    func `ageAccessTime moves access time below modification time and preserves modification time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try workspace.makeFile(at: "file.txt", contents: "contents")
        let before = try Support.ItemMetadata.Times.capture(at: path)

        try Support.ageAccessTime(at: path)

        let after = try Support.ItemMetadata.Times.capture(at: path)
        Support.expectTimestampEquals(
            after.access,
            min(before.access, before.modification).adding(seconds: -86_400)
        )
        Support.expectTimestampEquals(after.modification, before.modification)
        #expect(after.access < after.modification)

    }

    @Test
    func `waitForFileTimeClock makes the next time write stamp a later status-change time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try workspace.makeFile(at: "file.bin", contents: "contents")
        let before = try Support.ItemMetadata.Times.capture(at: path)

        try Support.waitForFileTimeClock(toPass: before.statusChange)
        // A modification time, which every platform stamps a status-change time for writing.
        try Support.writeTimes(
            creation: nil,
            access: nil,
            modification: before.modification.adding(seconds: 1),
            at: path
        )

        #expect(try Support.ItemMetadata.Times.capture(at: path).statusChange > before.statusChange)

    }

    @Test
    func `Workspace gives new items and missing parents clock times in creation order`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let file = try workspace.makeFile(at: "a/b/file.txt", contents: "contents")
        let directory = try workspace.makeDirectory(at: "c")
        let link = try workspace.makeSymlink(at: "c/link", pointingTo: workspace.path("a"))
        let large = try workspace.makeLargeFile(at: "large.bin", byteCount: 1)
        let tree = try workspace.makeFixture(at: "tree", ["y": .file(contents: "y"), "x": [:]])

        let items = [
            workspace.path("a"), workspace.path("a/b"), file, directory, link, large,
            tree, tree.appending("x"), tree.appending("y"),
        ]
        for (tick, item) in items.enumerated() {
            let times = try Support.ItemMetadata.Times.capture(at: item)
            let expected = Support.Workspace.itemTimes(tick: Int64(tick))
            Support.expectTimestampEquals(times.modification, expected.modification)
            #if canImport(WinSDK) || canImport(Darwin) || os(FreeBSD)
            Support.expectTimestampEquals(times.creation, expected.creation)
            #endif
        }

    }

    @Test
    func `Workspace keeps the access, modification and creation time of an existing directory that gains entries`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let directory = try workspace.makeDirectory(at: "dir")
        let before = try Support.ItemMetadata.Times.capture(at: directory)

        try workspace.makeFile(at: "dir/file.txt", contents: "contents")
        try workspace.makeDirectory(at: "dir/sub")
        try workspace.makeSymlink(at: "dir/link", pointingTo: "file.txt")
        try workspace.makeLargeFile(at: "dir/large.bin", byteCount: 1)
        try workspace.makeFixture(at: "dir/tree", ["leaf.txt": .file(contents: "leaf")])
        try workspace.makeFile(at: "dir/new/nested.txt", contents: "nested")

        let after = try Support.ItemMetadata.Times.capture(at: directory)
        Support.expectTimestampEquals(after.access, before.access)
        Support.expectTimestampEquals(after.modification, before.modification)
        Support.expectTimestampEquals(after.creation, before.creation)

    }

    #if !canImport(WinSDK)
    @Test
    func `makeFifo gives the FIFO clock times and keeps its directory's access and modification time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let directory = try workspace.makeDirectory(at: "dir")
        let directoryBefore = try Support.ItemMetadata.Times.capture(at: directory)

        let fifo = try workspace.makeFifo(at: "dir/fifo")

        let expected = Support.Workspace.itemTimes(tick: 1)
        let fifoTimes = try Support.ItemMetadata.Times.capture(at: fifo)
        Support.expectTimestampEquals(fifoTimes.modification, expected.modification)
        #if canImport(Darwin) || os(FreeBSD)
        Support.expectTimestampEquals(fifoTimes.creation, expected.creation)
        #endif
        let directoryAfter = try Support.ItemMetadata.Times.capture(at: directory)
        Support.expectTimestampEquals(directoryAfter.access, directoryBefore.access)
        Support.expectTimestampEquals(directoryAfter.modification, directoryBefore.modification)

    }
    #endif

    #if os(Linux) || os(Android)
    @Test
    func `makeUnixSocket makes a socket with clock times and keeps its directory's access and modification time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let directory = try workspace.makeDirectory(at: "dir")
        let directoryBefore = try Support.ItemMetadata.Times.capture(at: directory)

        let socketPath = try workspace.makeUnixSocket(at: "dir/socket")

        var status = stat()
        try #require(lstat(socketPath.string, &status) == 0)
        #expect(FileKind(mode: status.st_mode) == .socket)
        let expected = Support.Workspace.itemTimes(tick: 1)
        let socketTimes = try Support.ItemMetadata.Times.capture(at: socketPath)
        Support.expectTimestampEquals(socketTimes.modification, expected.modification)
        let directoryAfter = try Support.ItemMetadata.Times.capture(at: directory)
        Support.expectTimestampEquals(directoryAfter.access, directoryBefore.access)
        Support.expectTimestampEquals(directoryAfter.modification, directoryBefore.modification)

    }

    @Test
    func `opensFifo reports an open of the FIFO and not a stat`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let fifo = try workspace.makeFifo(at: "fifo")

        let statted = try Support.opensFifo(at: fifo) {
            var status = stat()
            try #require(stat(fifo.string, &status) == 0)
        }
        // A blocking open, which the helper keeps from waiting for a writer.
        let opened = try Support.opensFifo(at: fifo) {
            let descriptor = open(fifo.string, O_RDONLY | O_CLOEXEC)
            try #require(descriptor >= 0)
            close(descriptor)
        }

        #expect(!statted)
        #expect(opened)

    }
    #endif

    #if canImport(WinSDK)
    @Test
    func `makeJunction gives the junction clock times and keeps its directory's access and modification time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let target = try workspace.makeDirectory(at: "target")
        let directory = try workspace.makeDirectory(at: "dir")
        let directoryBefore = try Support.ItemMetadata.Times.capture(at: directory)

        let junction = try workspace.makeJunction(at: "dir/junction", pointingTo: target)

        let expected = Support.Workspace.itemTimes(tick: 2)
        let junctionTimes = try Support.ItemMetadata.Times.capture(at: junction)
        Support.expectTimestampEquals(junctionTimes.modification, expected.modification)
        Support.expectTimestampEquals(junctionTimes.creation, expected.creation)
        let directoryAfter = try Support.ItemMetadata.Times.capture(at: directory)
        Support.expectTimestampEquals(directoryAfter.access, directoryBefore.access)
        Support.expectTimestampEquals(directoryAfter.modification, directoryBefore.modification)

    }
    #endif

    @Test
    func `stampModificationTime gives the next clock modification time and keeps the creation time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let file = try workspace.makeFile(at: "file.txt", contents: "contents")
        try Data("changed".utf8).write(to: URL(filePath: file.string))

        try workspace.stampModificationTime(at: file)

        let times = try Support.ItemMetadata.Times.capture(at: file)
        Support.expectTimestampEquals(times.modification, Support.Workspace.itemTimes(tick: 1).modification)
        #if canImport(WinSDK) || canImport(Darwin) || os(FreeBSD)
        Support.expectTimestampEquals(times.creation, Support.Workspace.itemTimes(tick: 0).creation)
        #endif

    }

    @Test
    func `makeFixture makes symbolic links after the other entries`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let root = try workspace.makeFixture(
            at: "root",
            [
                "a-link": .symlink(target: "b-directory"),
                "b-directory": [:],
            ]
        )

        let link = root.appending("a-link")
        for (tick, item) in [root, root.appending("b-directory"), link].enumerated() {
            Support.expectTimestampEquals(
                try Support.ItemMetadata.Times.capture(at: item).modification,
                Support.Workspace.itemTimes(tick: Int64(tick)).modification
            )
        }
        #if canImport(WinSDK)
        // Made after its target, the link is a directory link.
        let attributes = link.withPlatformString { GetFileAttributesW($0) }
        #expect(attributes != INVALID_FILE_ATTRIBUTES && attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0)
        #endif

    }

    @Test
    func `volumeUpdatesAccessTimeOnRead matches an observed read`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let updatesAccessTime = try Support.volumeUpdatesAccessTimeOnRead(in: workspace)

        let path = try workspace.makeFile(at: "file.txt", contents: "contents")
        try Support.ageAccessTime(at: path)
        let before = try Support.ItemMetadata.Times.capture(at: path).access
        let readHandle = try FileHandle(forReadingFrom: URL(filePath: path.string))
        _ = try readHandle.read(upToCount: 1)
        try readHandle.close()
        let after = try Support.ItemMetadata.Times.capture(at: path).access

        #expect((after > before) == updatesAccessTime)

    }

    @Test
    func `makeLargeFile writes the exact size with block-varying contents`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let blockSize = Support.Workspace.largeFileBlockSize
        let path = try workspace.makeLargeFile(at: "large.bin", byteCount: 2 * blockSize + 4097)
        let empty = try workspace.makeLargeFile(at: "empty.bin", byteCount: 0)

        let contents = try Data(contentsOf: URL(filePath: path.string))
        #expect(contents.count == 2 * blockSize + 4097)
        #expect(
            contents == Support.Workspace.largeFileBlock(index: 0, length: blockSize)
                + Support.Workspace.largeFileBlock(index: 1, length: blockSize)
                + Support.Workspace.largeFileBlock(index: 2, length: 4097)
        )
        // Fill bytes differ between blocks and every page carries its own index.
        #expect(contents[8] != contents[blockSize + 8])
        #expect(contents[4096] == 1)
        #expect(contents[blockSize] == 0 && contents[blockSize + 1] == 1)
        #expect(try Data(contentsOf: URL(filePath: empty.string)).isEmpty)

    }

    @Test
    func `expectTree allowingMissingItems accepts a subset of the expectation`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let source = try workspace.makeFixture(
            at: "source",
            [
                "file.txt": .file(contents: "root contents"),
                "link": .symlink(target: "file.txt"),
                "directory": [
                    "nested.txt": .file(contents: "nested contents"),
                    "other.txt": .file(contents: "other contents"),
                ],
            ]
        )
        let subset = try workspace.makeFixture(
            at: "subset",
            [
                "directory": [
                    "nested.txt": .file(contents: "nested contents")
                ]
            ]
        )
        let snapshot = try Support.TreeSnapshot.capture(at: source)

        try Support.expectTree(at: subset, matches: snapshot, using: .logicalContents, allowingMissingItems: true)
        try Support.expectTree(at: source, matches: snapshot, using: .unchanged, allowingMissingItems: true)

    }

    #if canImport(Darwin) || os(FreeBSD)
    @Test
    func `ageCreationTime lowers birth time and preserves modification time`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try workspace.makeFile(at: "file.txt", contents: "contents")
        let before = try Support.ItemMetadata.Times.capture(at: path)
        let target = try #require(before.creation).adding(seconds: -86_400)

        try Support.ageCreationTime(at: path, to: target)

        let after = try Support.ItemMetadata.Times.capture(at: path)
        Support.expectTimestampEquals(after.creation, target)
        Support.expectTimestampEquals(after.modification, before.modification)

    }
    #endif

    #if canImport(WinSDK)
    @Test(arguments: [false, true])
    func `Stream helpers find no named streams on a fresh item`(isDirectory: Bool) throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try isDirectory ? workspace.makeDirectory(at: "item") : workspace.makeFile(at: "item")

        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: path).isEmpty)
        #expect(try Support.captureWindowsAlternateDataStreams(at: path).isEmpty)

    }

    @Test(arguments: [false, true])
    func `Stream helpers round-trip named streams`(isDirectory: Bool) throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try isDirectory
            ? workspace.makeDirectory(at: "item")
            : workspace.makeFile(at: "item", contents: "unnamed contents")
        let blockSize = Support.Workspace.largeFileBlockSize
        let streams = [
            "empty": Data(),
            "small": Data("small".utf8),
            "multi-block": Support.Workspace.largeFileBlock(index: 0, length: blockSize)
                + Support.Workspace.largeFileBlock(index: 1, length: blockSize)
                + Support.Workspace.largeFileBlock(index: 2, length: 1),
            "流名": Data([1, 2, 3]),
        ]
        for (name, contents) in streams {
            try Support.writeWindowsAlternateDataStream(name, contents: contents, at: path)
        }

        #expect(try Support.captureWindowsAlternateDataStreams(at: path) == streams)
        #expect(
            try Support.captureWindowsAlternateDataStreamSizes(at: path)
                == streams.mapValues { Int64($0.count) }
        )

    }

    // A relative target: resolved through a directory link, a stream name would land in the
    // target directory.
    @Test(arguments: [false, true])
    func `Stream helpers reach a link's own streams, never its target's`(directoryLink: Bool) throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let target = try directoryLink
            ? workspace.makeDirectory(at: "target")
            : workspace.makeFile(at: "target", contents: "target contents")
        try Support.writeWindowsAlternateDataStream("shared", contents: Data("target".utf8), at: target)
        let link = try workspace.makeSymlink(at: "link", pointingTo: "target")

        try Support.writeWindowsAlternateDataStream("shared", contents: Data("link".utf8), at: link)
        try Support.writeWindowsAlternateDataStream("own", contents: Data("own".utf8), at: link)

        #expect(
            try Support.captureWindowsAlternateDataStreams(at: link)
                == ["shared": Data("link".utf8), "own": Data("own".utf8)]
        )
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: target) == ["shared": Data("target".utf8)]
        )
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: workspace.root.string).sorted()
                == ["link", "target"]
        )
        if directoryLink {
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.string).isEmpty)
        }

    }

    @Test(arguments: [nil, "stream"] as [String?])
    func `lockWindowsByteRange blocks reads of the range until released`(stream: String?) throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try workspace.makeFile(at: "item", contents: Data(count: 8192))
        if let stream {
            try Support.writeWindowsAlternateDataStream(stream, contents: Data(count: 8192), at: path)
        }
        // The error of a one-byte read at `offset` through a handle of its own, 0 on success.
        func readError(at offset: DWORD) -> DWORD {
            let streamPath = stream.map { "\(path.string):\($0):$DATA" } ?? path.string
            let handle = streamPath.withCString(encodedAs: UTF16.self) { pathPointer in
                CreateFileW(
                    pathPointer,
                    DWORD(GENERIC_READ),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                    nil,
                    DWORD(OPEN_EXISTING),
                    0,
                    nil
                )
            }
            guard let handle, handle != INVALID_HANDLE_VALUE else { return GetLastError() }
            defer { CloseHandle(handle) }
            var overlapped = OVERLAPPED()
            overlapped.Offset = offset
            var byte = UInt8(0)
            var bytesRead = DWORD(0)
            return ReadFile(handle, &byte, 1, &bytesRead, &overlapped) ? 0 : GetLastError()
        }

        let lock = try Support.lockWindowsByteRange(
            ofStream: stream,
            at: path,
            offset: 4096,
            length: 4096
        )

        #expect(readError(at: 0) == 0)
        #expect(readError(at: 4096) == DWORD(ERROR_LOCK_VIOLATION))
        lock.release()
        #expect(readError(at: 4096) == 0)

    }

    @Test(arguments: [false, true])
    func `Extended attribute helpers replace same-name entries and keep the others`(
        isDirectory: Bool
    ) throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let path = try isDirectory ? workspace.makeDirectory(at: "item") : workspace.makeFile(at: "item")
        #expect(try Support.captureWindowsExtendedAttributes(at: path).isEmpty)

        // NTFS stores names upper-cased, and an entry with an empty value is not stored.
        try Support.writeWindowsExtendedAttributes(
            ["Alpha": Data([1, 2, 3, 4]), "beta.x": Data([0, 255]), "GAMMA": Data([7]), "EMPTY": Data()],
            at: path
        )
        #expect(
            try Support.captureWindowsExtendedAttributes(at: path)
                == ["ALPHA": Data([1, 2, 3, 4]), "BETA.X": Data([0, 255]), "GAMMA": Data([7])]
        )
        // An empty value deletes an existing entry.
        try Support.writeWindowsExtendedAttributes(["ALPHA": Data([9]), "beta.x": Data()], at: path)
        #expect(
            try Support.captureWindowsExtendedAttributes(at: path)
                == ["ALPHA": Data([9]), "GAMMA": Data([7])]
        )

    }

    @Test
    func `Extended attribute helpers act on a link itself`() throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        let target = try workspace.makeFile(at: "target", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        try Support.writeWindowsExtendedAttributes(["LINK": Data([1])], at: link)

        #expect(try Support.captureWindowsExtendedAttributes(at: link) == ["LINK": Data([1])])
        #expect(try Support.captureWindowsExtendedAttributes(at: target).isEmpty)

    }

    @Test(arguments: [false, true])
    func `Native SACL helper installs only the given kinds of entries`(isDirectory: Bool) throws {

        let workspace = try Support.Workspace(keepArtifacts: false)
        // Writing a label needs WRITE_OWNER, which the item gets from this grant rather than from
        // what the workspace inherits.
        try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        let path = try isDirectory ? workspace.makeDirectory(at: "item") : workspace.makeFile(at: "item")
        let label = "(ML;;NW;;;LW)"
        let attribute = "(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"

        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(label)\(attribute)",
            members: .mandatoryLabel,
            at: path
        )
        let labelOnly = try Support.captureWindowsSecuritySnapshot(
            at: path,
            querying: [.mandatoryLabel, .resourceAttributes]
        )
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(label)\(attribute)",
            members: .resourceAttributes,
            at: path
        )
        let both = try Support.captureWindowsSecuritySnapshot(
            at: path,
            querying: [.mandatoryLabel, .resourceAttributes]
        )

        Support.expectWindowsAcl(
            labelOnly.sacl,
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(label)")
        )
        Support.expectWindowsAcl(
            both.sacl,
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(label)\(attribute)")
        )

    }

    @Test
    func `Native label ACL matches the label SDDL parses into`() throws {

        let actual = try Support.makeNativeWindowsLabelAcl(
            level: DWORD(SECURITY_MANDATORY_LOW_RID),
            policy: DWORD(SYSTEM_MANDATORY_LABEL_NO_WRITE_UP | SYSTEM_MANDATORY_LABEL_NO_READ_UP),
            flags: DWORD(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE)
        )

        Support.expectWindowsAcl(
            actual,
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:(ML;OICI;NWNR;;;LW)")
        )

    }

    @Test
    func `Caller integrity level is a named level`() throws {

        let level = try Support.callerIntegrityLevel()

        #expect([.untrusted, .low, .medium, .mediumPlus, .high, .system].contains(level))

    }
    #endif

}
