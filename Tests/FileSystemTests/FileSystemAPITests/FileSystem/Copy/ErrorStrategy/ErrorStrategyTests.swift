import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Error strategy")
    struct ErrorStrategyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.ErrorStrategyTests {

    /// The per-item failures produced by merging the mismatch fixtures.
    private var mismatchErrors: [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)] {
        [("clash-dir", .copyContents, .notADirectory), ("clash-file", .copyContents, .isADirectory)]
    }


    /// Source tree for the shared mismatch scenario. "clash-dir" carries children so the
    /// report proves that a failed directory yields one single error for its whole subtree.
    private func makeMismatchSrc() throws -> FilePath {
        try workspace.makeFixture(
            at: "src",
            [
                "ok.txt": .file(contents: "src ok"),
                "sub": [
                    "inner.txt": .file(contents: "src inner")
                ],
                "clash-dir": [
                    "child-a.txt": .file(contents: "src child a"),
                    "child-b.txt": .file(contents: "src child b"),
                ],
                "clash-file": .file(contents: "src clash"),
            ]
        )
    }


    /// Destination tree whose merge with the mismatch source fails at "clash-dir"
    /// (directory over file) and "clash-file" (file over directory).
    private func makeMismatchDst(at relativePath: String) throws -> FilePath {
        try workspace.makeFixture(
            at: relativePath,
            [
                "keep.txt": .file(contents: "dst keep"),
                "clash-dir": .file(contents: "dst clash-dir"),
                "clash-file": [
                    "child.txt": .file(contents: "dst child")
                ],
            ]
        )
    }


    /// The tree expected after a non-aborting merge of the mismatch fixtures: everything
    /// copied except the two mismatched items, which keep their destination state.
    private func partialMergeExpectation(
        srcSnapshot: Support.TreeSnapshot,
        dstSnapshot: Support.TreeSnapshot
    ) throws -> Support.TreeExpectation {
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies(["": CopyTests.overwrittenExistingDirPolicy])
        expectation.removeItem(at: "clash-dir/child-a.txt")
        expectation.removeItem(at: "clash-dir/child-b.txt")
        try expectation.add(
            from: dstSnapshot,
            items: [
                "keep.txt": .unchanged,
                "clash-dir": .unchanged,
                "clash-file": .unchanged,
                "clash-file/child.txt": .unchanged,
            ]
        )
        return expectation
    }


    /// Source tree for the scenarios where the copy cannot enter the root or "locked", which has an
    /// entry of its own.
    private func makeLockedSrc() throws -> FilePath {
        try workspace.makeFixture(
            at: "src",
            [
                "a-file": .file(contents: "a"),
                "locked": [
                    "inner": .file(contents: "inner contents")
                ],
                "z-file": .file(contents: "z"),
            ]
        )
    }


    /// The tree expected after copying the locked source to a new destination when the copy cannot
    /// enter `directory`: everything but the entries of the directory, whose copy has the restricted
    /// permissions of its source.
    private func unenteredDirectoryExpectation(
        srcSnapshot: Support.TreeSnapshot,
        directory: FilePath
    ) throws -> Support.TreeExpectation {
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        for path in expectation.descendants.keys
        where path != directory && path.starts(with: directory) {
            expectation.removeItem(at: path)
        }
        try expectation.updatePolicies([directory: CopyTests.unenterableDirectoryPolicy])
        return expectation
    }


    /// Keeps the copy from reading the contents of the file at `path`, cancelling the test where the
    /// process is not bound by what keeps it out: POSIX takes every permission away, and Windows
    /// installs a protected DACL that denies everyone reading its data and allows everything else.
    private func makeUnreadable(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(permission: .readData, accessMode: .denyAccess, trustee: .everyone),
            .init(permission: .genericAll, trustee: .everyone),
        ])
        try Support.setProtectedNativeWindowsDacl(
            dacl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(
            .readData,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        #else
        try Support.requirePermissionChecksEnforced(sourceLocation: sourceLocation)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path.string)
        #endif
    }


    /// Gives the file at `path` back the access `makeUnreadable(at:)` takes away; call from a `defer`
    /// registered before the denial.
    private func restoreReadAccess(at path: FilePath) {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(permission: .genericAll, trustee: .everyone)
        ])
        try? Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: false)
        #else
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path.string)
        #endif
    }


    @Test
    func `Abort on error stops at the first failure`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "clash": [
                        "child.txt": .file(contents: "src child")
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
        let clashSnapshot = try Support.ItemSnapshot.capture(at: dst.appending("sub/clash"))

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(existingTarget: .overwrite),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .notADirectory)
        // The one place the operation is asserted: its paths must be the copy roots joined
        // with the failing item's relative path.
        #expect(
            error?.operation == .copy(
                srcPath: src.appending("sub/clash"),
                dstPath: dst.appending("sub/clash")
            )
        )
        try Support.expectItem(at: dst.appending("sub/clash"), matches: clashSnapshot, using: .unchanged)

    }


    @Test
    func `Collect and return describes an error-free copy`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let result = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn)

        #expect(result.srcRootPath == src)
        #expect(result.dstRootPath == dst)
        #expect(result.itemErrors == nil)
        #expect(result.operationCancelled == false)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test
    func `Collect and return reports every failure and copies the rest`() throws {

        let src = try makeMismatchSrc()
        let dst = try makeMismatchDst(at: "dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: mismatchErrors)
        try Support.expectTree(
            at: dst,
            matches: partialMergeExpectation(srcSnapshot: srcSnapshot, dstSnapshot: dstSnapshot)
        )

    }


    @Test
    func `Collect and throw is the default and reports every failure`() throws {

        let src = try makeMismatchSrc()
        let dst = try makeMismatchDst(at: "dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        let report = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))
        }

        // Pinned to the same expectations as `.collectAndReturn`: the two strategies share
        // the collection and only differ in how the report is delivered.
        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: mismatchErrors)
        try Support.expectTree(
            at: dst,
            matches: partialMergeExpectation(srcSnapshot: srcSnapshot, dstSnapshot: dstSnapshot)
        )

    }


    @Test
    func `Ignore all copies the rest silently`() throws {

        let src = try makeMismatchSrc()
        let dst = try makeMismatchDst(at: "dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .ignoreAll
        )

        try Support.expectTree(
            at: dst,
            matches: partialMergeExpectation(srcSnapshot: srcSnapshot, dstSnapshot: dstSnapshot)
        )

    }


    @Test
    func `Collect and throw ignoring copyContents copies the rest without throwing`() throws {

        let src = try makeMismatchSrc()
        let dst = try makeMismatchDst(at: "dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndThrow(ignoringErrorsOf: .copyContents)
        )

        try Support.expectTree(
            at: dst,
            matches: partialMergeExpectation(srcSnapshot: srcSnapshot, dstSnapshot: dstSnapshot)
        )

    }


    @Test
    func `Abort on error ignoring copyContents copies the rest without throwing`() throws {

        let src = try makeMismatchSrc()
        let dst = try makeMismatchDst(at: "dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .abortOnError(ignoringErrorsOf: .copyContents)
        )

        try Support.expectTree(
            at: dst,
            matches: partialMergeExpectation(srcSnapshot: srcSnapshot, dstSnapshot: dstSnapshot)
        )

    }


    @Test
    func `A directory keeps its source times despite failed children`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "clash": [
                        "child.txt": .file(contents: "src child")
                    ],
                    "good.txt": .file(contents: "src good"),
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
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub/clash", .copyContents, .notADirectory)]
        )
        // The directory's committed metadata claims completeness even though a child failed
        try Support.expectItem(
            at: dst.appending("sub"),
            matches: try #require(srcSnapshot["sub"]),
            using: CopyTests.overwrittenExistingDirPolicy
        )
        try Support.expectItem(
            at: dst.appending("sub/good.txt"),
            matches: try #require(srcSnapshot["sub/good.txt"]),
            using: .copiedItem
        )
        try Support.expectItem(
            at: dst.appending("sub/clash"),
            matches: try #require(dstSnapshot["sub/clash"]),
            using: .unchanged
        )

    }


    @Test(arguments: ["", "locked"] as [FilePath])
    func `A source directory that cannot be entered is reported and its copy still gets its metadata`(
        directory: FilePath
    ) throws {

        let src = try makeLockedSrc()
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        defer {
            CopyTests.restoreAccess(at: src.appending(directory.components))
            CopyTests.restoreAccess(at: dst.appending(directory.components))
        }
        try CopyTests.makeUnenterable(at: src.appending(directory.components))

        let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()
        // The copy of the directory takes its restricted permissions, which keep the tree below
        // from being read
        CopyTests.restoreAccess(at: dst.appending(directory.components))

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: CopyTests.unenterableDirectoryErrors(at: directory, committed: true)
        )
        // Only the entries of the directory are missing
        try Support.expectTree(
            at: dst,
            matches: unenteredDirectoryExpectation(srcSnapshot: srcSnapshot, directory: directory)
        )

    }


    // Which metadata steps fail besides the contents of the directory differs by platform; see
    // `CopyTests.unenterableDirectoryErrors(at:committed:)`
    @Test(arguments: ["", "locked"] as [FilePath])
    func `Collect and return ignoring metadata reports nothing but the denied contents of a source directory that cannot be entered`(
        directory: FilePath
    ) throws {

        let src = try makeLockedSrc()
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        defer {
            CopyTests.restoreAccess(at: src.appending(directory.components))
            CopyTests.restoreAccess(at: dst.appending(directory.components))
        }
        try CopyTests.makeUnenterable(at: src.appending(directory.components))

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            errorStrategy: .collectAndReturn(ignoringErrorsOf: .metadata)
        ).makeItemErrorReport()
        // The copy of the directory takes its restricted permissions, which keep the tree below
        // from being read
        CopyTests.restoreAccess(at: dst.appending(directory.components))

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [(directory, .copyContents, .permissionDenied)]
        )
        try Support.expectTree(
            at: dst,
            matches: unenteredDirectoryExpectation(srcSnapshot: srcSnapshot, directory: directory)
        )

    }


    @Test(arguments: ["", "locked"] as [FilePath])
    func `Collect and throw ignoring metadata reports nothing but the denied contents of a source directory that cannot be entered`(
        directory: FilePath
    ) throws {

        let src = try makeLockedSrc()
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        defer {
            CopyTests.restoreAccess(at: src.appending(directory.components))
            CopyTests.restoreAccess(at: dst.appending(directory.components))
        }
        try CopyTests.makeUnenterable(at: src.appending(directory.components))

        let report = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                errorStrategy: .collectAndThrow(ignoringErrorsOf: .metadata)
            )
        }
        // The copy of the directory takes its restricted permissions, which keep the tree below
        // from being read
        CopyTests.restoreAccess(at: dst.appending(directory.components))

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [(directory, .copyContents, .permissionDenied)]
        )
        try Support.expectTree(
            at: dst,
            matches: unenteredDirectoryExpectation(srcSnapshot: srcSnapshot, directory: directory)
        )

    }


    @Test(arguments: ["", "locked"] as [FilePath])
    func `A source directory that cannot be entered is reported when skipped into an existing directory, which it leaves unchanged`(
        directory: FilePath
    ) throws {

        let src = try makeLockedSrc()
        let dst = try workspace.makeFixture(at: "dst", ["locked": [:]])
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)
        defer { CopyTests.restoreAccess(at: src.appending(directory.components)) }
        try CopyTests.makeUnenterable(at: src.appending(directory.components))
        try Support.waitForFileTimeClock(toPassChangesIn: dstSnapshot)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .skip),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        // A directory skipped into has no metadata of its own to commit
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: CopyTests.unenterableDirectoryErrors(at: directory, committed: false)
        )
        var expectation = Support.TreeExpectation(matching: dstSnapshot, using: .unchanged)
        if !directory.isEmpty {
            // The files beside the directory are copied in, which moves the times of the destination
            try expectation.updatePolicies([
                "": .unchanged.excluding([.accessTime, .modificationTime, .statusChangeTime])
            ])
            try expectation.add(from: srcSnapshot, items: ["a-file": .copiedItem, "z-file": .copiedItem])
        }
        try Support.expectTree(at: dst, matches: expectation)

    }


    @Test(arguments: ["", "locked"] as [FilePath])
    func `A source file that cannot be read is reported for its contents and is not copied`(
        file: FilePath
    ) throws {

        let src = if file.isEmpty {
            try workspace.makeFile(at: "src", contents: "src contents")
        } else {
            try workspace.makeFixture(
                at: "src",
                [
                    "a-file": .file(contents: "a"),
                    "locked": .file(contents: "locked contents"),
                    "z-file": .file(contents: "z"),
                ]
            )
        }
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        defer { restoreReadAccess(at: src.appending(file.components)) }
        try makeUnreadable(at: src.appending(file.components))

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [(file, .copyContents, .permissionDenied)]
        )
        if file.isEmpty {
            try Support.expectItemNotExistNoFollow(at: dst)
        } else {
            var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
            expectation.removeItem(at: file)
            try Support.expectTree(at: dst, matches: expectation)
        }

    }

}



#if !canImport(WinSDK)
extension FileSystemAPITests.CopyTests.ErrorStrategyTests {

    @Test
    func `Fifo entries are reported as unsupported and skipped`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "ok.txt": .file(contents: "src ok")
            ]
        )
        try workspace.makeFifo(at: src.appending("fifo"))
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("fifo", .copyContents, .unsupported)]
        )
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        expectation.removeItem(at: "fifo")
        try Support.expectTree(at: dst, matches: expectation)

    }

}
#endif



#if canImport(WinSDK)
extension FileSystemAPITests.CopyTests.ErrorStrategyTests {

    @Test
    func `Junction entries are reported as unsupported and skipped`() throws {

        let junctionTarget = try workspace.makeFixture(
            at: "junction-target",
            [
                "loot.txt": .file(contents: "target contents")
            ]
        )
        let src = try workspace.makeFixture(
            at: "src",
            [
                "ok.txt": .file(contents: "src ok")
            ]
        )
        try workspace.makeJunction(at: src.appending("junction"), pointingTo: junctionTarget)
        let dst = workspace.path("dst")
        // The tree capture follows the junction like a directory; drop it and its
        // followed contents from the expectation below.
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("junction", .copyContents, .unsupported)]
        )
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        expectation.removeItem(at: "junction")
        expectation.removeItem(at: "junction/loot.txt")
        try Support.expectTree(at: dst, matches: expectation)

    }


    @Test
    func `Collect and throw ignoring copyPermissions copies without throwing a file denying READ_CONTROL, which the default strategy reports for its denied permissions`() throws {

        let src = try workspace.makeFile(at: "src", contents: "contents")
        // Captured before the DACL, as the snapshot reads the security descriptor
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        // A protected DACL granting the owner, through OWNER RIGHTS in place of its implicit rights,
        // and the current user everything it takes to read and copy the file but READ_CONTROL. It is
        // not restored: the workspace removes the file through the FILE_DELETE_CHILD of its parent.
        let rights = WindowsAccessMask(rawValue: 0x100089)
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsOwnerRightsDacl(ownerRights: rights, currentUserRights: rights),
            at: src,
            followSymlink: false
        )
        try Support.requireAccessDenied(.readControl, at: src, followSymlink: false)
        let dst = workspace.path("dst")
        let dstDefault = workspace.path("dst-default")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            errorStrategy: .collectAndThrow(ignoringErrorsOf: .copyPermissions)
        )

        // As in "Windows ownership copy", the copy is compared without the security descriptor of
        // its source, which it could not read
        try Support.expectItem(
            at: dst,
            matches: srcSnapshot,
            using: .copiedItem.excluding([.permissions, .ownership])
        )
        // The default strategy throws for the same file
        let report = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: dstDefault)
        }
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dstDefault,
            errors: [("", .copyPermissions, .permissionDenied)]
        )

    }

}
#endif
