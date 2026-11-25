import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Directory merge")
    struct DirectoryMergeTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.DirectoryMergeTests {

    /// The kind of the existing item in place of a directory of the source.
    enum TargetKind: String, CaseIterable {
        case file
        case symlink
        case danglingSymlink
        case directorySymlink
    }


    /// Policy for a retained destination directory that gained children during the merge.
    ///
    /// Creating entries updates the directory's modification and status-change times (and its
    /// access time on some platforms) even though nothing is copied onto the directory itself.
    private var retainedGainingDirPolicy: Support.ItemComparisonPolicy {
        .unchanged.excluding([.accessTime, .modificationTime, .statusChangeTime])
    }


    /// Creates the existing item of `kind` at `itemPath`, and returns the target of a link that has one, which the copy
    /// has to leave as it is: a file at `link-target`, or a directory there with an entry of its own; `nil` for the
    /// other kinds. The entry is no `.txt`, which the Windows Search indexer reads and so moves the access time of.
    private func makeExistingTarget(_ kind: TargetKind, at itemPath: FilePath) throws -> FilePath? {
        switch kind {
            case .file:
                try workspace.makeFile(at: itemPath, contents: "existing contents")
                return nil
            case .symlink:
                let linkTarget = try workspace.makeFile(at: "link-target", contents: "target contents")
                try workspace.makeSymlink(at: itemPath, pointingTo: linkTarget)
                return linkTarget
            case .danglingSymlink:
                try workspace.makeSymlink(at: itemPath, pointingTo: workspace.path("missing"))
                return nil
            case .directorySymlink:
                let linkTarget = try workspace.makeFixture(
                    at: "link-target",
                    [
                        "inside.bin": .file(contents: "target contents")
                    ]
                )
                try workspace.makeSymlink(at: itemPath, pointingTo: linkTarget)
                return linkTarget
        }
    }


    /// Expects `container` to be unchanged, except for its own access time. The copy probes the existing destination
    /// by creating a directory in its place (`NtCreateFile` with `FILE_CREATE`), which fails. On Windows a create
    /// whose disposition is not `FILE_OPEN` can update the access time of the parent directory whatever its outcome,
    /// and whether it does depends on the volume: on the test machine it does on C:, where `%TEMP%` is, and not on D:.
    private func expectContainerUnchanged(
        at container: FilePath,
        matching snapshot: Support.TreeSnapshot,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var expectation = Support.TreeExpectation(matching: snapshot, using: .unchanged)
        try expectation.updatePolicies(["": .unchanged.excluding(.accessTime)], sourceLocation: sourceLocation)
        try Support.expectTree(at: container, matches: expectation, sourceLocation: sourceLocation)
    }


    @Test
    func `Overwrite merges into an existing directory`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file"),
                "link": .symlink(target: "file.txt"),
                "a": [
                    "nested.txt": .file(contents: "src nested"),
                    "new.txt": .file(contents: "src new"),
                ],
                "c": [
                    "inner.txt": .file(contents: "src inner")
                ],
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst file"),
                "link": .symlink(target: "keep.txt"),
                "keep.txt": .file(contents: "dst keep"),
                "a": [
                    "nested.txt": .file(contents: "dst nested"),
                    "keep.txt": .file(contents: "dst a keep"),
                ],
                "b": [
                    "extra.txt": .file(contents: "dst extra")
                ],
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies([
            "": CopyTests.overwrittenExistingDirPolicy,
            "a": CopyTests.overwrittenExistingDirPolicy,
        ])
        try expectation.add(
            from: dstSnapshot,
            items: [
                "keep.txt": .unchanged,
                "a/keep.txt": .unchanged,
                "b": .unchanged,
                "b/extra.txt": .unchanged,
            ]
        )
        try Support.expectTree(at: dst, matches: expectation)

    }


    @Test
    func `Skip preserves existing items and copies new ones`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file"),
                "link": .symlink(target: "file.txt"),
                "a": [
                    "nested.txt": .file(contents: "src nested"),
                    "new.txt": .file(contents: "src new"),
                ],
                "c": [
                    "inner.txt": .file(contents: "src inner")
                ],
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst file"),
                "link": .symlink(target: "keep.txt"),
                "keep.txt": .file(contents: "dst keep"),
                "a": [
                    "nested.txt": .file(contents: "dst nested"),
                    "keep.txt": .file(contents: "dst a keep"),
                ],
                "b": [
                    "extra.txt": .file(contents: "dst extra")
                ],
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        var expectation = Support.TreeExpectation(matching: dstSnapshot, using: .unchanged)
        try expectation.updatePolicies([
            "": retainedGainingDirPolicy,
            "a": retainedGainingDirPolicy,
        ])
        try expectation.add(
            from: srcSnapshot,
            items: [
                "a/new.txt": .copiedItem,
                "c": .copiedItem,
                "c/inner.txt": .copiedItem,
            ]
        )
        try Support.expectTree(at: dst, matches: expectation)

    }


    @Test(arguments: TargetKind.allCases)
    func `Skip skips a subtree whose destination is a non-directory`(kind: TargetKind) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "child.txt": .file(contents: "src child")
                ],
                "sibling.txt": .file(contents: "src sibling"),
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        let linkTarget = try makeExistingTarget(kind, at: dst.appending("sub"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)
        let linkTargetSnapshot = try linkTarget.map { try Support.TreeSnapshot.capture(at: $0) }

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        var expectation = Support.TreeExpectation(matching: dstSnapshot, using: .unchanged)
        try expectation.updatePolicies(["": retainedGainingDirPolicy])
        try expectation.add(from: srcSnapshot, items: ["sibling.txt": .copiedItem])
        try Support.expectTree(at: dst, matches: expectation)
        if let linkTarget, let linkTargetSnapshot {
            try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)
        }

    }


    // The item in the way is checked within the tree, from the one snapshot of the destination: a second snapshot or
    // comparison of it would read its contents again, which moves its access time.
    @Test(arguments: TargetKind.allCases)
    func `Merge reports a directory whose destination is a non-directory and leaves that item unchanged`(
        kind: TargetKind
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "child.txt": .file(contents: "src child")
                ]
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        let linkTarget = try makeExistingTarget(kind, at: dst.appending("sub"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)
        let linkTargetSnapshot = try linkTarget.map { try Support.TreeSnapshot.capture(at: $0) }

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("sub", .copyContents, .notADirectory)])
        var expectation = Support.TreeExpectation(matching: dstSnapshot, using: .unchanged)
        expectation.expectRoot(matching: srcSnapshot.root, using: CopyTests.overwrittenExistingDirPolicy)
        try Support.expectTree(at: dst, matches: expectation)
        if let linkTarget, let linkTargetSnapshot {
            try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)
        }

    }


    @Test
    func `Merge fails when a file replaces a directory`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": .file(contents: "src file")
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "sub": [
                    "child.txt": .file(contents: "dst child")
                ]
            ]
        )
        let mismatchSnapshot = try Support.TreeSnapshot.capture(at: dst.appending("sub"))

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(existingTarget: .overwrite),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .isADirectory)
        try Support.expectTree(at: dst.appending("sub"), matches: mismatchSnapshot, using: .unchanged)

    }


    @Test(arguments: TargetKind.allCases)
    func `Overwrite onto a non-directory fails`(kind: TargetKind) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let container = workspace.path("container")
        let dst = container.appending("dst")
        let linkTarget = try makeExistingTarget(kind, at: dst)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: container)
        let linkTargetSnapshot = try linkTarget.map { try Support.TreeSnapshot.capture(at: $0) }

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(existingTarget: .overwrite),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .notADirectory)
        try expectContainerUnchanged(at: container, matching: containerSnapshot)
        if let linkTarget, let linkTargetSnapshot {
            try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)
        }

    }


    @Test(arguments: TargetKind.allCases)
    func `Skip leaves a non-directory target unchanged`(kind: TargetKind) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let container = workspace.path("container")
        let dst = container.appending("dst")
        let linkTarget = try makeExistingTarget(kind, at: dst)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: container)
        let linkTargetSnapshot = try linkTarget.map { try Support.TreeSnapshot.capture(at: $0) }

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        try expectContainerUnchanged(at: container, matching: containerSnapshot)
        if let linkTarget, let linkTargetSnapshot {
            try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)
        }

    }


    @Test(arguments: TargetKind.allCases)
    func `Existing-target error fails and changes nothing`(kind: TargetKind) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let container = workspace.path("container")
        let dst = container.appending("dst")
        let linkTarget = try makeExistingTarget(kind, at: dst)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: container)
        let linkTargetSnapshot = try linkTarget.map { try Support.TreeSnapshot.capture(at: $0) }

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(existingTarget: .error),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .alreadyExists)
        try expectContainerUnchanged(at: container, matching: containerSnapshot)
        if let linkTarget, let linkTargetSnapshot {
            try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)
        }

    }

}



#if !canImport(WinSDK)
extension FileSystemAPITests.CopyTests.DirectoryMergeTests {

    private func setPermissions(_ permissions: Int, at path: FilePath) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions],
            ofItemAtPath: path.string
        )
    }


    @Test
    func `Overwrite writes into a restricted existing directory`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(0o500, at: dst)
        // A failed copy would leave the directory unwritable and break workspace cleanup.
        defer { try? setPermissions(0o755, at: dst) }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        // NOTE: When running as root (Linux test container) the restriction itself is not
        // enforced, but the final-metadata assertions below still apply.
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies(["": CopyTests.overwrittenExistingDirPolicy])
        try Support.expectTree(at: dst, matches: expectation)

    }

}
#endif
