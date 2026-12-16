#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Windows alternate data streams")
    struct AlternateDataStreamCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: Named streams are not part of `ItemSnapshot`. The tests write the source's streams
// natively before taking snapshots, spell the expected ones out, and read the copy's back after
// comparing the copy with `expectItem` or `expectTree`. Writing a stream sets the modification
// time of its item to the current time. Where a copy is compared with a source whose streams
// were written, the source's is put back on the workspace clock afterwards
// (`stampModificationTime`), so that the comparison proves the copy writes the times, and writes
// them after the streams.
extension FileSystemAPITests.CopyTests.AlternateDataStreamCopyTests {

    /// The kinds of items that carry streams of their own.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
        case fileLink
        case directoryLink
    }


    /// The kind of the existing item an overwrite replaces.
    enum TargetKind: String, CaseIterable {
        case file
        case fileLink
    }


    /// Two whole content steps and one byte, each block filled differently, so that a copy that
    /// drops, repeats or reorders a block differs from the source.
    private static let multiBlockContents =
        Support.Workspace.largeFileBlock(index: 0, length: CopyTests.contentCopyChunkSize)
        + Support.Workspace.largeFileBlock(index: 1, length: CopyTests.contentCopyChunkSize)
        + Support.Workspace.largeFileBlock(index: 2, length: 1)


    /// One stream of each shape: empty, small, several content steps long, with a non-ASCII
    /// name, and the `Zone.Identifier` stream that marks a file as downloaded.
    private static let sampleStreams: [String: Data] = [
        "empty": Data(),
        "small": Data("small contents".utf8),
        "multi-block": multiBlockContents,
        "流名": Data([1, 2, 3]),
        "Zone.Identifier": Data("[ZoneTransfer]\r\nZoneId=3\r\n".utf8),
    ]


    /// The streams of a link's target, which are not the link's own.
    private static let targetStreams: [String: Data] = [
        "target": Data("target stream".utf8)
    ]


    private func writeStreams(
        _ streams: [String: Data],
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        for (name, contents) in streams {
            try Support.writeWindowsAlternateDataStream(
                name,
                contents: contents,
                at: path,
                sourceLocation: sourceLocation
            )
        }
    }


    /// Creates `src` of the given kind with `sampleStreams` and a modification time from the
    /// workspace clock, stamped after the streams. A directory holds `child.txt`, and a link points
    /// to `target` by its absolute path; `target` has `targetStreams`. A link source first cancels
    /// the test where links cannot be copied.
    private func makeSource(
        _ kind: ItemKind,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let src: FilePath
        switch kind {
            case .file:
                src = try workspace.makeFile(at: "src", contents: "contents")
            case .directory:
                src = try workspace.makeFixture(
                    at: "src",
                    [
                        "child.txt": .file(contents: "child contents")
                    ]
                )
            case .fileLink:
                try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
                let target = try workspace.makeFile(at: "target", contents: "target contents")
                try writeStreams(Self.targetStreams, at: target, sourceLocation: sourceLocation)
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
            case .directoryLink:
                try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
                let target = try workspace.makeFixture(
                    at: "target",
                    [
                        "file.txt": .file(contents: "contents")
                    ]
                )
                try writeStreams(Self.targetStreams, at: target, sourceLocation: sourceLocation)
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
        }
        try writeStreams(Self.sampleStreams, at: src, sourceLocation: sourceLocation)
        try workspace.stampModificationTime(at: src, sourceLocation: sourceLocation)
        return src
    }


    /// Installs a protected DACL on the directory at `path` that lets everyone only read and
    /// traverse it and its future children. The owner keeps its implicit right to change the DACL.
    private func restrictToReading(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: FILE_GENERIC_READ | FILE_GENERIC_EXECUTE),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try Support.setProtectedNativeWindowsDacl(
            dacl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    /// Gives everyone full access to the directory at `path` again, so that the workspace can be
    /// removed; call from a `defer`.
    private func restoreFullAccess(at path: FilePath) {
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try? Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: false)
    }


    @Test(arguments: ItemKind.allCases)
    func `Copies the item's own streams`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)
        let isLink = kind == .fileLink || kind == .directoryLink
        if isLink {
            // Read from the source link itself and written to the new link itself, never through
            // either.
            #expect(
                try Support.captureWindowsAlternateDataStreams(at: workspace.path("target"))
                    == Self.targetStreams
            )
        }
        // No temporary item is left beside the copy: only the source, the copy and a link's target.
        #expect(try CopyTests.entryCount(of: workspace.root) == (isLink ? 3 : 2))

    }


    @Test
    func `Copies a relative directory link's streams without creating entries in its target`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let targetDir = try workspace.makeFixture(
            at: "target",
            [
                "file.txt": .file(contents: "contents")
            ]
        )
        let src = try workspace.makeSymlink(at: "src", pointingTo: "target")
        try writeStreams(Self.sampleStreams, at: src)
        try workspace.stampModificationTime(at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)
        // Only a relative target needs this check: a stream open that resolves through such a
        // link creates a file named after the target inside the target directory, which
        // `expectItem` does not look into. Through the absolute links of `Copies the item's own
        // streams`, it reaches the target's own streams instead, which that test compares.
        #expect(try CopyTests.entryCount(of: targetDir) == 1)

    }


    @Test
    func `Copies the streams of every item in a tree`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents"),
                "plain.txt": .file(contents: "plain contents"),
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ],
            ]
        )
        let streams: [FilePath: [String: Data]] = [
            "": Self.sampleStreams,
            "file.txt": ["file": Data([7, 7])],
            "sub": ["sub": Self.multiBlockContents],
        ]
        for (relativePath, itemStreams) in streams {
            try writeStreams(itemStreams, at: src.pushing(relativePath))
        }
        for relativePath in streams.keys.sorted(by: { $0.string < $1.string }) {
            try workspace.stampModificationTime(at: src.pushing(relativePath))
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        // Every item of the tree: `plain.txt` and `sub/inner.txt` must still have none.
        for relativePath in [FilePath("")] + srcSnapshot.descendants.keys {
            #expect(
                try Support.captureWindowsAlternateDataStreams(at: dst.pushing(relativePath))
                    == streams[relativePath, default: [:]],
                "\(relativePath)"
            )
        }

    }


    @Test(arguments: ItemKind.allCases)
    func `Does not copy streams when the option is off`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(windowsCopyAlternateDataStreams: false)
        )

        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == [:])

    }


    @Test(arguments: ItemKind.allCases)
    func `Leaves out a stream whose read fails midway and reports it once`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        // The read of the second block fails, after the first one is written to the copy.
        let lock = try Support.lockWindowsByteRange(
            ofStream: "multi-block",
            at: src,
            offset: Int64(CopyTests.contentCopyChunkSize) + 10,
            length: 100
        )
        let dst = workspace.path("dst")

        let result = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn)
        lock.release()

        let report = result.makeItemErrorReport()
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyAlternateDataStreams, .unknown)]
        )
        #expect(report?.errors.map(\.systemCode) == [.lockViolation] as [SystemErrorCode?])
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        // What was written of the stream is deleted, the other streams are copied.
        var expectedStreams = Self.sampleStreams
        expectedStreams["multi-block"] = nil
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == expectedStreams)

    }


    @Test(arguments: ItemKind.allCases)
    func `Leaves out a stream another handle holds without sharing and reports it once`(
        kind: ItemKind
    ) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        // Held with data access and no sharing, so that the copy cannot open it.
        let holder = try CopyTests.holdWindowsItem(
            at: FilePath("\(src.string):small:$DATA"),
            access: DWORD(GENERIC_READ),
            share: 0
        )
        let dst = workspace.path("dst")

        let result = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn)
        holder.release()

        let report = result.makeItemErrorReport()
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyAlternateDataStreams, .unknown)]
        )
        #expect(report?.errors.map(\.systemCode) == [.sharingViolation] as [SystemErrorCode?])
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        var expectedStreams = Self.sampleStreams
        expectedStreams["small"] = nil
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == expectedStreams)

    }


    @Test(arguments: ["", "sub"] as [FilePath])
    func `A source directory another handle holds without sharing is reported for its contents and still gets its named streams`(
        directory: FilePath
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let held = src.appending(directory.components)
        try writeStreams(Self.sampleStreams, at: held)
        try workspace.stampModificationTime(at: held)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        // Held with data access and no sharing, so that the copy cannot enter it. The copy still
        // reads its metadata and lists its streams through opens without data access, which
        // sharing does not apply to, and opens the streams themselves, which the holder does not
        // hold.
        let holder = try CopyTests.holdWindowsItem(at: held, access: DWORD(GENERIC_READ), share: 0)
        let dst = workspace.path("dst")

        let result = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn)
        holder.release()

        let report = result.makeItemErrorReport()
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [(directory, .copyContents, .unknown)]
        )
        #expect(report?.errors.map(\.systemCode) == [.sharingViolation] as [SystemErrorCode?])
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        for path in expectation.descendants.keys where path != directory && path.starts(with: directory) {
            expectation.removeItem(at: path)
        }
        try Support.expectTree(at: dst, matches: expectation)
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst.appending(directory.components))
                == Self.sampleStreams
        )

    }


    @Test(arguments: ItemKind.allCases)
    func `A READONLY item gets its streams and its metadata`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")
        defer {
            Support.clearNativeWindowsAttributes(at: src)
            Support.clearNativeWindowsAttributes(at: dst)
        }
        try Support.addNativeWindowsAttributes(.windows(.isReadOnly), at: src)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        // Ordering sentinel: READONLY refuses the creation of a stream, so the copy writes it
        // after the streams.
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)

    }


    @Test(arguments: ItemKind.allCases)
    func `preserveSrcAccessTime keeps the access time of an item with streams`(kind: ItemKind) throws {

        // NOTE: On a local volume nothing the copy does to a file or a link moves its access time:
        // opening its data or a stream, the asynchronous reads of the main and named streams, and
        // listing streams through `FileStreamInfo` (whether reading the reparse data of a link
        // does is unmeasured). For those kinds this holds without a write-back, which "Session
        // named streams" pins by moving the access time between two steps. Listing a directory
        // moves it, so the directory kind checks the write-back of its commit. Over SMB the open
        // of the data and the reads move it too.
        try Support.requireAccessTimeUpdatesOnRead(in: workspace)
        let src = try makeSource(kind)
        try Support.ageAccessTime(at: src)
        let before = try Support.ItemMetadata.Times.capture(at: src)

        try fileSystem.copyItem(
            at: src,
            to: workspace.path("dst"),
            options: .init(preserveSrcAccessTime: true)
        )

        #expect(try Support.ItemMetadata.Times.capture(at: src).access == before.access)

    }


    @Test
    func `Overwrite merge replaces same-name streams and keeps the others`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst file"),
                "keep.txt": .file(contents: "dst keep"),
            ]
        )
        // The existing stream of the same name is the longer one, so that one written over
        // without emptying it first keeps a tail.
        try writeStreams(["shared": Data([1, 2]), "new-only": Data([3])], at: src)
        try writeStreams(["shared": Data(repeating: 9, count: 100), "old-only": Data([4])], at: dst)
        try writeStreams(["new-file": Data([5])], at: src.appending("file.txt"))
        try workspace.stampModificationTime(at: src)
        try workspace.stampModificationTime(at: src.appending("file.txt"))
        try writeStreams(["old-file": Data([6])], at: dst.appending("file.txt"))
        try writeStreams(["keep": Data([7])], at: dst.appending("keep.txt"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies(["": CopyTests.overwrittenExistingDirPolicy])
        try expectation.add(from: dstSnapshot, items: ["keep.txt": .unchanged])
        try Support.expectTree(at: dst, matches: expectation)
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst)
                == ["shared": Data([1, 2]), "new-only": Data([3]), "old-only": Data([4])]
        )
        // A replaced file has the source's only.
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst.appending("file.txt"))
                == ["new-file": Data([5])]
        )
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst.appending("keep.txt"))
                == ["keep": Data([7])]
        )

    }


    @Test
    func `Skip leaves the streams of an existing directory unchanged`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        try writeStreams(["shared": Data([1]), "new-only": Data([2])], at: src)
        try writeStreams(["shared": Data([9]), "old-only": Data([3])], at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst)
                == ["shared": Data([9]), "old-only": Data([3])]
        )

    }


    @Test(arguments: [.file, .fileLink] as [ItemKind], TargetKind.allCases)
    func `Overwriting an existing item leaves only the source's streams`(
        source: ItemKind,
        target: TargetKind
    ) throws {

        let src = try makeSource(source)
        let dst: FilePath
        switch target {
            case .file:
                dst = try workspace.makeFile(at: "dst", contents: "existing contents")
            case .fileLink:
                let existingTarget = try workspace.makeFile(
                    at: "existing-target",
                    contents: "existing target contents"
                )
                dst = try workspace.makeSymlink(at: "dst", pointingTo: existingTarget)
        }
        try writeStreams(["old-only": Data([3])], at: dst)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)
        // The links are replaced and copied, never written through.
        if source == .fileLink {
            #expect(
                try Support.captureWindowsAlternateDataStreams(at: workspace.path("target"))
                    == Self.targetStreams
            )
        }
        if target == .fileLink {
            let existingTarget = workspace.path("existing-target")
            #expect(try Support.captureWindowsAlternateDataStreams(at: existingTarget) == [:])
        }

    }


    @Test
    func `Copies streams into an existing directory whose DACL denies adding entries`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try writeStreams(Self.sampleStreams, at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        defer { restoreFullAccess(at: dst) }
        // On a directory, the right to create a stream is the right to add a file.
        try restrictToReading(at: dst)
        let dstSddlBefore = try Support.windowsSddlString(ofItemAt: dst)

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        )

        #expect(result.itemErrors == nil)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)
        #expect(try Support.windowsSddlString(ofItemAt: dst) == dstSddlBefore)

    }


    @Test
    func `Merging into a READONLY directory reports each stream and merges the entries`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        try writeStreams(["first": Data([1]), "second": Data([2])], at: src)
        try workspace.stampModificationTime(at: src)
        // Writing the streams marked the source for archiving; nothing marks the copy, which gets
        // none of them.
        try Support.setNativeWindowsAttributes(.windows(.isNormal), at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        defer { Support.clearNativeWindowsAttributes(at: dst) }
        try Support.addNativeWindowsAttributes(.windows(.isReadOnly), at: dst)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        )

        // READONLY refuses the creation of a stream on a directory, not of an entry in it. The
        // copy then writes the source's attributes, which clears it.
        try CopyTests.expectReport(
            result.makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [
                ("", .copyAlternateDataStreams, .permissionDenied),
                ("", .copyAlternateDataStreams, .permissionDenied),
            ]
        )
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies(["": CopyTests.overwrittenExistingDirPolicy])
        try Support.expectTree(at: dst, matches: expectation)
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])

    }


    @Test
    func `Aborting mid-stream restores a restricted directory's DACL and drops the stream`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try writeStreams(["multi-block": Self.multiBlockContents], at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        defer { restoreFullAccess(at: dst) }
        try restrictToReading(at: dst)
        let dstSddlBefore = try Support.windowsSddlString(ofItemAt: dst)
        // The read of the second block fails, after the first one is written to the directory.
        let lock = try Support.lockWindowsByteRange(
            ofStream: "multi-block",
            at: src,
            offset: Int64(CopyTests.contentCopyChunkSize) + 10,
            length: 100
        )

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(existingTarget: .overwrite),
                errorStrategy: .abortOnError
            )
        }
        lock.release()

        #expect(error?.systemCode == .lockViolation)
        #expect(try Support.windowsSddlString(ofItemAt: dst) == dstSddlBefore)
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])

    }

}

#endif
