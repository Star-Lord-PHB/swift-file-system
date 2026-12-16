#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of the Windows copy session for named streams: a stream is copied one block
    /// per step, after the main stream of a file, from the step that registers a link, or, for a
    /// directory, from the step after the one that leaves it or ends the enumeration of the root,
    /// which only stores its commit. Also of the commit of a
    /// directory, which lists the streams of its source through the handle the enumeration entered
    /// it with, creates each of them on the copy with an open checked against the copy's current
    /// DACL, and writes the copy's metadata through the handle it has held since it created or
    /// opened the copy.
    @Suite("Session named streams")
    struct CopySessionWindowsStreamTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: A data stream takes one step per block and one more that reads its end, which also opens
// the next named stream or, after the last, completes the item. The order in which an item's
// streams are copied is the order NTFS lists them in, so the tests count the steps of all of them
// together. The commit of a directory opens its first stream in a step of its own, the one after
// the step that leaves the directory or ends the enumeration of the root. A stream being copied
// shares only deletion; the tests watch it through `FileStreamInfo`, which lists the streams of an
// item and their sizes without opening them.
extension FileSystemAPITests.CopyTests.CopySessionWindowsStreamTests {

    /// The kinds of items that carry streams of their own.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
        case fileLink
        case directoryLink
    }


    /// Two blocks, the second of one byte, each filled differently.
    private static let twoBlockContents =
        Support.Workspace.largeFileBlock(index: 0, length: CopyTests.contentCopyChunkSize)
        + Support.Workspace.largeFileBlock(index: 1, length: 1)


    /// The main stream of a file source, also two blocks long.
    private static let mainContents =
        Support.Workspace.largeFileBlock(index: 2, length: CopyTests.contentCopyChunkSize)
        + Support.Workspace.largeFileBlock(index: 3, length: 1)


    /// A stream of two blocks and one of a single block.
    private static let sampleStreams: [String: Data] = [
        "first": twoBlockContents,
        "second": Data("second contents".utf8),
    ]


    /// The steps that copy a data stream holding `contents`.
    private static func steps(toCopy contents: Data) -> Int {
        let chunk = CopyTests.contentCopyChunkSize
        return (contents.count + chunk - 1) / chunk + 1
    }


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


    /// Creates `src` of the given kind with `streams` and a modification time from the workspace
    /// clock, stamped after the streams. A file holds `mainContents`, a directory is empty, and a
    /// link points to `target` by its absolute path. A link source first cancels the test where
    /// links cannot be copied.
    private func makeSource(
        _ kind: ItemKind,
        streams: [String: Data],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let src: FilePath
        switch kind {
            case .file:
                src = try workspace.makeFile(at: "src", contents: Self.mainContents)
            case .directory:
                src = try workspace.makeDirectory(at: "src")
            case .fileLink:
                try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
                let target = try workspace.makeFile(at: "target", contents: "target contents")
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
            case .directoryLink:
                try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
                let target = try workspace.makeDirectory(at: "target")
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
        }
        try writeStreams(streams, at: src, sourceLocation: sourceLocation)
        try workspace.stampModificationTime(at: src, sourceLocation: sourceLocation)
        return src
    }


    /// The only entry of `directory`, or `nil` when it has none or several. While a file or a link
    /// is being copied into an otherwise empty directory, it is the temp item.
    private func onlyEntry(of directory: FilePath) throws -> FilePath? {
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.string)
        return entries.count == 1 ? directory.appending(entries[0]) : nil
    }


    @Test(arguments: [.fileLink, .directoryLink] as [ItemKind])
    func `A link without streams is copied in the step that registers it`(kind: ItemKind) throws {

        let src = try makeSource(kind, streams: [:])
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        #expect(handler.errorCollector.errors.value == nil)
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test(arguments: [.file, .fileLink] as [ItemKind])
    func `A root item copies its streams one block per step after its main stream`(
        kind: ItemKind
    ) throws {

        let src = try makeSource(kind, streams: Self.sampleStreams)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let container = try workspace.makeDirectory(at: "container")
        let dst = container.appending("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: false, hasItem: true))
        // Everything goes to the temp item, the only entry, until the last step.
        try Support.expectItemNotExistNoFollow(at: dst)
        let tmpItem = try #require(try onlyEntry(of: container))
        if kind == .file {
            // The main stream comes first: one step per block, and the one that reads its end
            // opens the first named stream.
            for _ in 1 ..< Self.steps(toCopy: Self.mainContents) {
                #expect(handler.copyStep() == .paused)
                #expect(try Support.captureWindowsAlternateDataStreamSizes(at: tmpItem) == [:])
            }
            #expect(handler.copyStep() == .paused)
        }
        // One named stream is open and still empty; a link opens it in the step that registers it.
        #expect(Array(try Support.captureWindowsAlternateDataStreamSizes(at: tmpItem).values) == [0])
        let streamSteps = Self.sampleStreams.values.map(Self.steps(toCopy:)).reduce(0, +)
        #expect(try CopyTests.stepToCompletion(&handler) == streamSteps)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try CopyTests.entryCount(of: container) == 1)
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)

    }


    @Test
    func `A root directory copies its streams in the steps after its enumeration ends`() throws {

        let src = try makeSource(.directory, streams: Self.sampleStreams)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false))
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])
        // The step that ends the enumeration of the empty directory stores its commit, which the
        // directory context carries, without opening a stream; the next step opens the first one.
        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false))
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])
        #expect(handler.copyStep() == .paused)
        #expect(Array(try Support.captureWindowsAlternateDataStreamSizes(at: dst).values) == [0])
        let streamSteps = Self.sampleStreams.values.map(Self.steps(toCopy:)).reduce(0, +)
        #expect(try CopyTests.stepToCompletion(&handler) == streamSteps)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        #expect(handler.errorCollector.errors.value == nil)
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.sampleStreams)

    }


    @Test
    func `A subdirectory's streams are copied before the next entry is enumerated`() throws {

        let src = try workspace.makeDirectory(at: "src")
        for name in ["a", "b"] {
            let sub = try workspace.makeDirectory(at: src.appending(name))
            try writeStreams(["data": Self.twoBlockContents], at: sub)
            try workspace.stampModificationTime(at: sub)
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The step that leaves the subdirectory enumerated first stores its commit, and the next
        // one opens its stream. Whichever it is, the other one has not been created yet.
        try CopyTests.step(&handler) { _ in
            guard try Support.itemExistsNoFollow(at: dst), let sub = try onlyEntry(of: dst) else {
                return false
            }
            return try !Support.captureWindowsAlternateDataStreamSizes(at: sub).isEmpty
        }
        let firstSub = try #require(try onlyEntry(of: dst))
        // No entry is enumerated while the stream is copied. Its contents are read only after the
        // tree is compared: reading them can push the access time of the copy.
        for _ in 0 ..< Self.steps(toCopy: Self.twoBlockContents) {
            #expect(handler.copyStep() == .paused)
            #expect(try CopyTests.entryCount(of: dst) == 1)
        }
        #expect(
            try Support.captureWindowsAlternateDataStreamSizes(at: firstSub)
                == ["data": Int64(Self.twoBlockContents.count)]
        )
        // Then the enumeration goes on with the other subdirectory.
        #expect(handler.copyStep() == .paused)
        #expect(try CopyTests.entryCount(of: dst) == 2)
        try CopyTests.stepToCompletion(&handler)
        #expect(handler.errorCollector.errors.value == nil)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        for name in ["a", "b"] {
            #expect(
                try Support.captureWindowsAlternateDataStreams(at: dst.appending(name))
                    == ["data": Self.twoBlockContents]
            )
        }

    }


    @Test(arguments: ItemKind.allCases)
    func `Cancelling mid-stream deletes what was written of the stream`(kind: ItemKind) throws {

        let src = try makeSource(kind, streams: ["data": Self.twoBlockContents])
        let container = try workspace.makeDirectory(at: "container")
        let dst = container.appending("dst")
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The stream is created on the copy of a directory and on the temp item of a file or a
        // link, the only entry either way.
        try CopyTests.step(&handler) { _ in
            guard let item = try onlyEntry(of: container) else { return false }
            return try Support.captureWindowsAlternateDataStreamSizes(at: item)["data"] != nil
        }
        #expect(handler.copyStep() == .paused)
        let item = try #require(try onlyEntry(of: container))
        #expect(
            try Support.captureWindowsAlternateDataStreamSizes(at: item)["data"]
                == Int64(CopyTests.contentCopyChunkSize)
        )
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        if kind == .directory {
            // Directories are not rolled back: the copy stays, without the stream.
            #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])
        } else {
            // The temp item is gone, and no copy took its place.
            #expect(try CopyTests.entryCount(of: container) == 0)
        }
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: src) == ["data": Self.twoBlockContents]
        )

    }


    // The access time of the source is moved away from the value the copy cached in its first
    // step, so it shows whether the cancelled copy writes that value back whether or not its reads
    // move it. A link is moved itself.
    @Test(arguments: ItemKind.allCases)
    func `Cancelling mid-stream writes the cached source access time back`(kind: ItemKind) throws {

        let src = try makeSource(kind, streams: ["data": Self.twoBlockContents])
        let container = try workspace.makeDirectory(at: "container")
        let dst = container.appending("dst")
        let before = try Times.capture(at: src)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // One block of the stream is written, as in the test above.
        try CopyTests.step(&handler) { _ in
            guard let item = try onlyEntry(of: container) else { return false }
            return try Support.captureWindowsAlternateDataStreamSizes(at: item)["data"] != nil
        }
        try #require(handler.copyStep() == .paused)
        try Support.writeTimes(
            creation: nil,
            access: before.access.adding(seconds: -86_400),
            modification: nil,
            at: src
        )
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try Times.capture(at: src).access == before.access)

    }


    // Its commit reads nothing of the source before it opens a stream, but goes through a duplicate
    // of the handle that listed it, which has read the directory.
    @Test
    func `Cancelling a directory's commit before it opens a stream writes the cached source access time back`() throws {

        let src = try makeSource(.directory, streams: ["data": Self.twoBlockContents])
        let dst = workspace.path("dst")
        let before = try Times.capture(at: src)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The first step caches the times of the root, and the second ends its enumeration and
        // stores its commit. Moved away from the cached value, the access time shows whether
        // closing the commit writes it back.
        try #require(handler.copyStep() == .paused)
        try #require(handler.copyStep() == .paused)
        try #require(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])
        try Support.writeTimes(
            creation: nil,
            access: before.access.adding(seconds: -86_400),
            modification: nil,
            at: src
        )
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try Times.capture(at: src).access == before.access)

    }


    @Test
    func `A subdirectory moved out of the source after its entries are copied still gets its named stream`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let sub = src.appending("sub")
        try writeStreams(["data": Data("sub stream".utf8)], at: sub)
        // Back on the workspace clock after the stream, so that the times of the copy show that
        // its commit writes them after its stream.
        try workspace.stampModificationTime(at: sub)
        let subSnapshot = try Support.ItemSnapshot.capture(at: sub)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // Once its only entry is copied, the next step leaves the subdirectory and commits it. The
        // commit lists the streams of the source through the handle the enumeration entered it
        // with, which follows the directory where it is moved.
        try CopyTests.step(&handler) { handler in
            try CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false)
                && Support.itemExistsNoFollow(at: dst.appending("sub/inner.txt"))
        }
        try FileManager.default.moveItem(atPath: sub.string, toPath: workspace.path("moved").string)
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.errorCollector.errors.value == nil)
        try Support.expectItem(at: dst.appending("sub"), matches: subSnapshot, using: .copiedItem)
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst.appending("sub"))
                == ["data": Data("sub stream".utf8)]
        )

    }


    @Test
    func `A stream deleted after the listing is passed over without an error`() throws {

        let src = try makeSource(
            .file,
            streams: [
                "kept": Data("kept contents".utf8),
                "deleted": Data("deleted contents".utf8),
            ]
        )
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The step that registers a file lists its streams; the first one is opened only after
        // its main stream.
        #expect(handler.copyStep() == .paused)
        let deleted = "\(src.string):deleted:$DATA".withCString(encodedAs: UTF16.self) {
            DeleteFileW($0)
        }
        let deleteError = GetLastError()
        try #require(deleted, "DeleteFileW failed with error \(deleteError)")
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.errorCollector.errors.value == nil)
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: dst)
                == ["kept": Data("kept contents".utf8)]
        )

    }


    @Test
    func `A new directory denied FILE_ADD_FILE and FILE_WRITE_ATTRIBUTES after its creation is reported for its named stream and gets its times and attributes`() throws {

        let src = try makeSource(.directory, streams: ["data": Data("contents".utf8)])
        // Writing the stream marked the source for archiving, which nothing does for the copy, as
        // it gets none. HIDDEN in its place gives the commit attributes to write.
        try Support.setNativeWindowsAttributes(.windows(.isHidden), at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // Once the copy has created the directory in its first step, a protected DACL denies
        // everyone FILE_ADD_FILE and FILE_WRITE_ATTRIBUTES on the directory itself and allows
        // everything else. FILE_ADD_FILE is the same bit as FILE_WRITE_DATA, which the open that
        // creates a named stream asks for and which is checked against that DACL. The times and
        // the attributes are written through the handle that created the directory, which holds
        // FILE_WRITE_ATTRIBUTES.
        #expect(handler.copyStep() == .paused)
        let dacl = WindowsRawAcl(entries: [
            .init(permission: [.addFile, .writeAttributes], accessMode: .denyAccess, trustee: .everyone),
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ])
        try Support.setProtectedNativeWindowsDacl(dacl, at: dst, followSymlink: false)
        try Support.requireAccessDenied(.writeData, at: dst, followSymlink: false)
        try Support.requireAccessDenied(.writeAttributes, at: dst, followSymlink: false)
        try CopyTests.stepToCompletion(&handler)

        try CopyTests.expectReport(
            handler.reportResult().makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyAlternateDataStreams, .permissionDenied)]
        )
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem.excluding(.permissions))
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])

    }


    @Test
    func `Cancelling mid-stream restores a restricted directory's DACL and drops the stream`() throws {

        let src = try makeSource(.directory, streams: ["data": Self.twoBlockContents])
        let dst = try workspace.makeDirectory(at: "dst")
        defer {
            // Lets the workspace be removed.
            let fullAccess = WindowsRawAcl(entries: [
                .init(
                    permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                    inheritance: .allSubItems,
                    trustee: .everyone
                )
            ])
            try? Support.setProtectedNativeWindowsDacl(fullAccess, at: dst, followSymlink: false)
        }
        // Everyone may only read and traverse it: the copy extends the DACL to write the stream,
        // and needs it extended to delete what it wrote. A stream it cannot delete is left empty.
        let readOnly = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: FILE_GENERIC_READ | FILE_GENERIC_EXECUTE),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try Support.setProtectedNativeWindowsDacl(readOnly, at: dst, followSymlink: false)
        let dstSddlBefore = try Support.windowsSddlString(ofItemAt: dst)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The commit of the directory writes one block of its stream.
        try CopyTests.step(&handler) { _ in
            try Support.captureWindowsAlternateDataStreamSizes(at: dst)["data"] != nil
        }
        #expect(handler.copyStep() == .paused)
        #expect(
            try Support.captureWindowsAlternateDataStreamSizes(at: dst)["data"]
                == Int64(CopyTests.contentCopyChunkSize)
        )
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try Support.windowsSddlString(ofItemAt: dst) == dstSddlBefore)
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: dst) == [:])
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: src) == ["data": Self.twoBlockContents]
        )

    }

}

#endif
