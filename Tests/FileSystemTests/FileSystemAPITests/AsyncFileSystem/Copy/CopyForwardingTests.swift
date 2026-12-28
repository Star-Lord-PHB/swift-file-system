import Testing
import SwiftAsyncFileSystem



extension AsyncFileSystemAPITests.CopyTests {

    /// The roots, the choice to follow a source root link, the options and the default strategy
    /// reach the handler, and the result of a copy that the driver spreads over several time
    /// slices is the same as a synchronous one.
    @Suite("Forwarding")
    struct CopyForwardingTests {

        typealias Support = AsyncFileSystemAPITests.Support
        typealias CopyTests = AsyncFileSystemAPITests.CopyTests

        let asyncFileSystem = AsyncFileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension AsyncFileSystemAPITests.CopyTests.CopyForwardingTests {

    @Test
    func `Copies a tree with contents and metadata`() async throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "link": .symlink(target: "file.txt"),
                "empty": [:],
                "sub": [
                    "nested.txt": .file(contents: "nested contents"),
                    "inner-link": .symlink(target: "../file.txt"),
                ],
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try await asyncFileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        // The copy reads the source, which pushes access times on volumes that maintain them.
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged.excluding(.accessTime))

    }


    @Test
    func `Copies a large file exactly across time slices`() async throws {

        // The content steps of this file are resumed across several executor jobs; the slice
        // boundaries must be invisible in the result.
        let src = try workspace.makeLargeFile(at: "src.bin", byteCount: CopyTests.multiSliceContentSize)
        let dst = workspace.path("dst.bin")
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try await asyncFileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test
    func `Forwards the choice to follow a source root link`() async throws {

        let srcTarget = try workspace.makeFile(at: "target", contents: "target contents")
        let src = try workspace.makeSymlink(at: "src-link", pointingTo: srcTarget)
        let dst = workspace.path("dst")
        let srcTargetSnapshot = try Support.ItemSnapshot.capture(at: srcTarget)

        try await asyncFileSystem.copyItem(at: src, to: dst, followSrcRootSymlink: true)

        // Without following, the destination would be a link, so the type check inside the
        // comparison is what proves `followSrcRootSymlink` was forwarded.
        try Support.expectItem(at: dst, matches: srcTargetSnapshot, using: .copiedItem)

    }


    @Test
    func `Forwards the existing-target option`() async throws {

        let src = try workspace.makeFile(at: "src", contents: "src contents")
        let dst = try workspace.makeFile(at: "dst", contents: "dst contents")
        let dstSnapshot = try Support.ItemSnapshot.capture(at: dst)

        try await asyncFileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        // Under the default `.overwrite` the destination would take the source contents. The
        // options reach the handler as one struct, so this one field proves they were forwarded.
        try Support.expectItem(at: dst, matches: dstSnapshot, using: .unchanged)

    }


    @Test
    func `Forwards the item callback for filtering and non-Sendable capture`() async throws {

        final class Collector {
            var visited: [FilePath] = []
        }

        let src = try workspace.makeFixture(
            at: "src",
            [
                "keep.txt": .file(contents: "keep"),
                "skip.tmp": .file(contents: "skip"),
                "ignored": [
                    "nested.txt": .file(contents: "nested"),
                ],
            ]
        )
        let dst = workspace.path("dst")
        let collector = Collector()

        try await asyncFileSystem.copyItem(at: src, to: dst) { item in
            collector.visited.append(item.relativePath)
            if item.name == "ignored" || item.name?.extension == "tmp" {
                return .skip
            }
            return .copy
        }

        #expect(collector.visited.first == "")
        #expect(!collector.visited.contains("ignored/nested.txt"))
        try Support.expectItemExistNoFollow(at: dst.appending("keep.txt"))
        try Support.expectItemNotExistNoFollow(at: dst.appending("skip.tmp"))
        try Support.expectItemNotExistNoFollow(at: dst.appending("ignored"))

    }


    @Test
    func `Forwards abort from the item callback without marking the copy cancelled`() async throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents"),
            ]
        )
        let dst = workspace.path("dst")

        let result = await asyncFileSystem.copyItem(
            at: src,
            to: dst,
            errorStrategy: .collectAndReturn
        ) { item in
            item.isRoot ? .copy : .abort
        }

        #expect(result.operationCancelled == false)
        #expect(result.itemErrors == nil)
        try Support.expectItemNotExistNoFollow(at: dst.appending("file.txt"))

    }

}
