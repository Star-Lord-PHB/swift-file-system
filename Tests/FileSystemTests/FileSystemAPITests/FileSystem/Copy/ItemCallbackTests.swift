import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Item callback")
    struct ItemCallbackTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.ItemCallbackTests {

    /// A deliberately non-`Sendable` box used to verify `onItem` accepts non-`Sendable` captures.
    private final class RecordedItems {
        var items: [RecursiveCopyItem] = []
    }


    @Test
    func `Reports root and descendant items with relative paths, names and types`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "link": .symlink(target: "file.txt"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents"),
                ],
            ]
        )
        let dst = workspace.path("dst")
        let recorded = RecordedItems()

        try fileSystem.copyItem(at: src, to: dst) { item in
            recorded.items.append(item)
            return .copy
        }

        let root = try #require(recorded.items.first)
        #expect(root.relativePath == "")
        #expect(root.type == .directory)
        #expect(root.isRoot == true)
        #expect(root.name == nil)

        let descendants = Dictionary(
            uniqueKeysWithValues: recorded.items.dropFirst().map { ($0.relativePath, $0.type.generalType) }
        )
        #expect(descendants == [
            "file.txt": .regular,
            "link": .symlink,
            "sub": .directory,
            "sub/nested.txt": .regular,
        ])
        for item in recorded.items.dropFirst() {
            #expect(item.isRoot == false)
            #expect(item.name == item.relativePath.lastComponent)
        }

    }


    @Test
    func `Reports single file and symlink roots accurately`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let fileSrc = try workspace.makeFile(at: "file.txt", contents: "hello")
        let fileDst = workspace.path("file-dst.txt")
        var fileItems = [] as [RecursiveCopyItem]

        try fileSystem.copyItem(at: fileSrc, to: fileDst) { item in
            fileItems.append(item)
            return .copy
        }
        #expect(fileItems.count == 1)
        #expect(fileItems.first?.relativePath == "")
        #expect(fileItems.first?.type == .regular)

        let targetDir = try workspace.makeFixture(
            at: "target-dir",
            ["inner.txt": .file(contents: "inner")]
        )
        let linkSrc = try workspace.makeSymlink(at: "dir-link", pointingTo: targetDir)

        var unfollowedItems = [] as [RecursiveCopyItem]
        try fileSystem.copyItem(
            at: linkSrc,
            to: workspace.path("link-dst"),
            followSrcRootSymlink: false
        ) { item in
            unfollowedItems.append(item)
            return .copy
        }
        #expect(unfollowedItems.count == 1)
        #expect(unfollowedItems.first?.relativePath == "")
        #expect(unfollowedItems.first?.type == .symlink)

        var followedItems = [] as [RecursiveCopyItem]
        try fileSystem.copyItem(
            at: linkSrc,
            to: workspace.path("followed-dst"),
            followSrcRootSymlink: true
        ) { item in
            followedItems.append(item)
            return .copy
        }
        #expect(followedItems.map(\.relativePath) == ["", "inner.txt"])
        #expect(followedItems.map(\.type.generalType) == [.directory, .regular])

    }


    @Test
    func `Missing root reports getSrcMetadata without calling onItem`() throws {

        let src = workspace.path("missing")
        let dst = workspace.path("dst")
        var called = false

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            errorStrategy: .collectAndReturn
        ) { _ in
            called = true
            return .copy
        }.makeItemErrorReport()

        #expect(called == false)
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .getSrcMetadata, .notFound)]
        )
        try Support.expectItemNotExistNoFollow(at: dst)

    }


    @Test
    func `Skipping the root leaves the destination untouched without errors`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents"),
                "sub": ["nested.txt": .file(contents: "nested")],
            ]
        )
        let dst = workspace.path("dst")
        var visited = [] as [RecursiveCopyItem]

        try fileSystem.copyItem(at: src, to: dst) { item in
            visited.append(item)
            return .skip
        }

        #expect(visited.count == 1)
        #expect(visited.first?.relativePath == "")
        #expect(visited.first?.type == .directory)
        try Support.expectItemNotExistNoFollow(at: dst)

    }


    @Test
    func `Skipping an unsupported root ends cleanly without reporting unsupported`() throws {

        #if canImport(WinSDK)
        let junctionTarget = try workspace.makeDirectory(at: "junction-target")
        let src = try workspace.makeJunction(at: "src-junction", pointingTo: junctionTarget)
        #else
        let src = try workspace.makeFifo(at: "src-fifo")
        #endif
        let dst = workspace.path("dst")
        var visited = [] as [RecursiveCopyItem]

        try fileSystem.copyItem(at: src, to: dst) { item in
            visited.append(item)
            return .skip
        }

        #expect(visited.count == 1)
        #expect(visited.first?.isRoot == true)
        try Support.expectItemNotExistNoFollow(at: dst)

    }


    @Test
    func `Skipping files and directories prunes skipped subtrees`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "keep.txt": .file(contents: "keep"),
                "drop.tmp": .file(contents: "drop"),
                "ignored-dir": [
                    "deep": [
                        "should-not-visit.txt": .file(contents: "nope"),
                    ],
                ],
                "kept-dir": [
                    "inside.txt": .file(contents: "inside"),
                    "skip-inside.tmp": .file(contents: "skip inside"),
                ],
            ]
        )
        let dst = workspace.path("dst")
        let keepSnapshot = try Support.ItemSnapshot.capture(at: src.appending("keep.txt"))
        let insideSnapshot = try Support.ItemSnapshot.capture(at: src.appending("kept-dir/inside.txt"))
        var visitedPaths = [] as [FilePath]

        try fileSystem.copyItem(at: src, to: dst) { item in
            visitedPaths.append(item.relativePath)
            if item.name == "ignored-dir" { return .skip }
            if item.name?.extension == "tmp" { return .skip }
            return .copy
        }

        #expect(!visitedPaths.contains("ignored-dir/deep"))
        #expect(!visitedPaths.contains("ignored-dir/deep/should-not-visit.txt"))

        try Support.expectItemNotExistNoFollow(at: dst.appending("drop.tmp"))
        try Support.expectItemNotExistNoFollow(at: dst.appending("ignored-dir"))
        try Support.expectItemNotExistNoFollow(at: dst.appending("kept-dir/skip-inside.tmp"))
        try Support.expectItem(at: dst.appending("keep.txt"), matches: keepSnapshot, using: .copiedItem)
        try Support.expectItem(at: dst.appending("kept-dir/inside.txt"), matches: insideSnapshot, using: .copiedItem)

    }


    @Test
    func `Skipping an unsupported entry in a directory reports no error`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "keep.txt": .file(contents: "keep"),
            ]
        )
        #if canImport(WinSDK)
        let junctionTarget = try workspace.makeDirectory(at: "junction-target")
        try workspace.makeJunction(at: src.appending("special"), pointingTo: junctionTarget)
        #else
        try workspace.makeFifo(at: src.appending("special"))
        #endif
        let dst = workspace.path("dst")

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            errorStrategy: .collectAndReturn
        ) { item in
            switch item.type {
                case .regular, .directory, .symlink: .copy
                default: .skip
            }
        }

        #expect(result.itemErrors == nil)
        #expect(result.operationCancelled == false)
        try Support.expectItemNotExistNoFollow(at: dst.appending("special"))
        try Support.expectItemExistNoFollow(at: dst.appending("keep.txt"))

    }


    @Test
    func `Skipping an unenterable subdirectory runs before opening it and reports no error`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "keep.txt": .file(contents: "keep"),
                "locked": [
                    "secret.txt": .file(contents: "secret"),
                ],
            ]
        )
        let locked = src.appending("locked")
        defer { CopyTests.restoreAccess(at: locked) }
        try CopyTests.makeUnenterable(at: locked)

        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst) { item in
            item.name == "locked" ? .skip : .copy
        }

        try Support.expectItemExistNoFollow(at: dst.appending("keep.txt"))
        try Support.expectItemNotExistNoFollow(at: dst.appending("locked"))

    }


    @Test
    func `Skipping the destination subdirectory inside the source avoids copy-into-itself error`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "keep.txt": .file(contents: "keep"),
            ]
        )
        let dst = src.appending("backup")

        try fileSystem.copyItem(at: src, to: dst) { item in
            item.relativePath == "backup" ? .skip : .copy
        }

        try Support.expectItemExistNoFollow(at: dst.appending("keep.txt"))
        try Support.expectItemNotExistNoFollow(at: dst.appending("backup"))

    }


    @Test
    func `Skipping an existing destination directory during merge leaves it unchanged`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "keep.txt": .file(contents: "src keep"),
                "sub": [
                    "new.txt": .file(contents: "from src"),
                ],
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "sub": [
                    "existing.txt": .file(contents: "dst existing"),
                ],
            ]
        )
        let subBefore = try Support.TreeSnapshot.capture(at: dst.appending("sub"))

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite)) { item in
            item.relativePath == "sub" ? .skip : .copy
        }

        try Support.expectItemExistNoFollow(at: dst.appending("keep.txt"))
        try Support.expectTree(at: dst.appending("sub"), matches: subBefore, using: .unchanged)

    }


    @Test
    func `Aborting at the root ends normally without touching the destination under every strategy`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            ["file.txt": .file(contents: "contents")]
        )
        let dstAbort = workspace.path("dst-abort")
        let dstThrow = workspace.path("dst-throw")
        let dstReturn = workspace.path("dst-return")
        let dstIgnore = workspace.path("dst-ignore")

        try fileSystem.copyItem(at: src, to: dstAbort, errorStrategy: .abortOnError) { _ in .abort }
        try fileSystem.copyItem(at: src, to: dstThrow, errorStrategy: .collectAndThrow) { _ in .abort }
        let result = fileSystem.copyItem(at: src, to: dstReturn, errorStrategy: .collectAndReturn) { _ in .abort }
        try fileSystem.copyItem(at: src, to: dstIgnore, errorStrategy: .ignoreAll) { _ in .abort }

        #expect(result.operationCancelled == false)
        #expect(result.itemErrors == nil)
        for dst in [dstAbort, dstThrow, dstReturn, dstIgnore] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    @Test
    func `Aborting on a file or directory entry stops early without marking cancelled`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "a.txt": .file(contents: "a"),
                "b.txt": .file(contents: "b"),
                "sub": [
                    "nested.txt": .file(contents: "nested"),
                ],
            ]
        )

        // Abort on the first file entry encountered.
        let dstFileAbort = workspace.path("dst-file-abort")
        var abortedFilePath: FilePath?
        var callsAfterFileAbort = 0
        let fileResult = fileSystem.copyItem(
            at: src,
            to: dstFileAbort,
            errorStrategy: .collectAndReturn
        ) { item in
            if abortedFilePath != nil {
                callsAfterFileAbort += 1
                return .copy
            }
            if !item.isRoot, item.type == .regular {
                abortedFilePath = item.relativePath
                return .abort
            }
            return .copy
        }
        #expect(abortedFilePath != nil)
        #expect(callsAfterFileAbort == 0)
        #expect(fileResult.operationCancelled == false)
        #expect(fileResult.itemErrors == nil)
        if let abortedFilePath {
            try Support.expectItemNotExistNoFollow(at: dstFileAbort.appending(abortedFilePath.components))
        }

        // Abort on the directory entry itself (before it is entered).
        let dstDirAbort = workspace.path("dst-dir-abort")
        var callsAfterDirAbort = 0
        var sawSub = false
        try fileSystem.copyItem(at: src, to: dstDirAbort) { item in
            if sawSub {
                callsAfterDirAbort += 1
                return .copy
            }
            if item.relativePath == "sub" {
                sawSub = true
                return .abort
            }
            return .copy
        }
        #expect(sawSub == true)
        #expect(callsAfterDirAbort == 0)
        try Support.expectItemNotExistNoFollow(at: dstDirAbort.appending("sub"))

    }


    @Test
    func `Aborting after a collected error keeps prior errors without marking cancelled`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "a.txt": .file(contents: "a"),
                "b.txt": .file(contents: "b"),
            ]
        )
        // Both destinations already hold directories at both names so whichever entry comes first
        // fails with `.isADirectory` under `.overwrite`, and the second entry aborts the copy.
        let dstReturn = try workspace.makeFixture(
            at: "dst-return",
            [
                "a.txt": [:],
                "b.txt": [:],
            ]
        )

        var fileCount = 0
        var firstFilePath: FilePath?
        let result = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        ) { item in
            guard !item.isRoot else { return .copy }
            fileCount += 1
            if fileCount == 1 {
                firstFilePath = item.relativePath
                return .copy
            }
            return .abort
        }

        let expectedFailed = try #require(firstFilePath)
        #expect(result.operationCancelled == false)
        try CopyTests.expectReport(
            result.makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dstReturn,
            errors: [(expectedFailed, .copyContents, .isADirectory)]
        )

        // Under collectAndThrow, the same sequence throws the collected error report with kind .unknown (not .cancelled).
        let dstThrow = try workspace.makeFixture(
            at: "dst-throw",
            [
                "a.txt": [:],
                "b.txt": [:],
            ]
        )
        var throwCount = 0
        var throwFirstFile: FilePath?
        let report = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(
                at: src,
                to: dstThrow,
                options: .init(existingTarget: .overwrite),
                errorStrategy: .collectAndThrow
            ) { item in
                guard !item.isRoot else { return .copy }
                throwCount += 1
                if throwCount == 1 {
                    throwFirstFile = item.relativePath
                    return .copy
                }
                return .abort
            }
        }
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dstThrow,
            errors: [(try #require(throwFirstFile), .copyContents, .isADirectory)]
        )

    }


    @Test
    func `Aborting inside a directory restores the source access time when preserveSrcAccessTime is true`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.bin": .file(contents: "contents"),
            ]
        )
        try Support.ageAccessTime(at: src)
        let srcBefore = try FileSystemTestSupport.ItemMetadata.Times.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(preserveSrcAccessTime: true)
        ) { item in
            item.isRoot ? .copy : .abort
        }

        let srcAfter = try FileSystemTestSupport.ItemMetadata.Times.capture(at: src)
        #expect(srcAfter.access == srcBefore.access)
        #expect(srcAfter.modification == srcBefore.modification)
        try Support.expectItemNotExistNoFollow(at: dst.appending("file.bin"))

    }

}
