#if canImport(WinSDK)

import Foundation
import Testing
import SwiftAsyncFileSystem



extension AsyncFileSystemAPITests.CopyTests {

    /// The handler copies the named streams of an item one block per step and writes the item's
    /// times after them, so the driver spreads a long stream, and the commit that follows it, over
    /// several time slices; the slice boundaries must be invisible in the result.
    @Suite("Windows alternate data streams")
    struct CopyWindowsStreamTests {

        typealias Support = AsyncFileSystemAPITests.Support
        typealias CopyTests = AsyncFileSystemAPITests.CopyTests

        let asyncFileSystem = AsyncFileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: Named streams are not part of `ItemSnapshot`. The test writes the source's streams
// natively before taking the snapshot and reads the copy's back after comparing the copy with
// `expectTree`.
extension AsyncFileSystemAPITests.CopyTests.CopyWindowsStreamTests {

    /// The kinds of items that carry streams of their own.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
        case fileLink
        case directoryLink
    }


    /// A stream whose content steps span several time slices, each block filled differently, and
    /// a small one.
    private static let streams: [String: Data] = [
        "large": (0 ..< CopyTests.multiSliceContentSize / Support.Workspace.largeFileBlockSize)
            .reduce(into: Data()) {
                $0 += Support.Workspace.largeFileBlock(
                    index: $1,
                    length: Support.Workspace.largeFileBlockSize
                )
            },
        "small": Data("small contents".utf8),
    ]


    @Test(arguments: ItemKind.allCases)
    func `Copies the item's own streams across time slices`(kind: ItemKind) async throws {

        // A directory holds a file, and a link points to `target` by its absolute path.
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
                try Support.requireSymlinkCopyAvailable(in: workspace)
                let target = try workspace.makeFile(at: "target", contents: "target contents")
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
            case .directoryLink:
                try Support.requireSymlinkCopyAvailable(in: workspace)
                let target = try workspace.makeDirectory(at: "target")
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
        }
        for (name, contents) in Self.streams {
            try Support.writeWindowsAlternateDataStream(name, contents: contents, at: src)
        }
        // Writing a stream sets the modification time to the current time. Put back on the
        // workspace clock, it shows whether the copy writes the times after the streams.
        try workspace.stampModificationTime(at: src)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try await asyncFileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == Self.streams)
        // No temporary item is left beside the copy: only the source, the copy and a link's target.
        let isLink = kind == .fileLink || kind == .directoryLink
        let entryCount = try FileManager.default.contentsOfDirectory(atPath: workspace.root.string).count
        #expect(entryCount == (isLink ? 3 : 2))

    }

}

#endif
