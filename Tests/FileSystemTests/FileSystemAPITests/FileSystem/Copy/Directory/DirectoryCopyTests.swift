import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Directory")
    struct DirectoryCopyTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.DirectoryCopyTests {

    @Test
    func `Copies a tree with contents and metadata`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "link": .symlink(target: "file.txt"),
                "dangling": .symlink(target: "missing"),
                "empty": [:],
                "sub": [
                    "nested.txt": .file(contents: "nested contents"),
                    "inner-link": .symlink(target: "../file.txt"),
                ],
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        // The copy reads the source, which pushes access times on volumes that maintain them.
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged.excluding(.accessTime))

    }


    @Test
    func `Copies an empty directory`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test
    func `Copies a deeply nested tree`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "l1": [
                    "l2": [
                        "l3": [
                            "l4": [
                                "leaf.txt": .file(contents: "leaf contents")
                            ]
                        ]
                    ]
                ]
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    // The sibling carries the name a lossy `String` conversion would produce, so copying its
    // contents instead cannot go unnoticed. The snapshot is taken under the plain name the
    // snapshot helpers can reach, before the rename, so only logical contents are compared.
    @Test
    func `Copies a directory whose name is not valid Unicode`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)
        let name = Support.nonUnicodeName("src")
        try workspace.makeFixture(
            at: FilePath(root: nil, [Support.nameAfterLossyStringConversion(of: name)]),
            ["other.txt": .file(contents: "other contents")]
        )
        let staging = try workspace.makeFixture(
            at: "staging",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: staging)
        let src = try workspace.renameNatively("staging", to: name)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)

    }


    @Test(arguments: [.overwrite, .skip, .error] as [FileOperationOptions.CopyTargetExistOption])
    func `Copies to a missing destination regardless of existing-target option`(
        option: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: option))

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }

}


#if !canImport(WinSDK)
extension FileSystemAPITests.CopyTests.DirectoryCopyTests {

    private func setPermissions(_ permissions: Int, at path: FilePath) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions],
            ofItemAtPath: path.string
        )
    }


    @Test
    func `Copies a read-only source tree with exact final modes`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = workspace.path("dst")
        try setPermissions(0o500, at: src.appending("sub"))
        try setPermissions(0o500, at: src)
        // The copied directories end up read-only as well; restore everything so the
        // workspace can be cleaned up even when an assertion fails.
        defer {
            for path in [src, src.appending("sub"), dst, dst.appending("sub")] {
                try? setPermissions(0o755, at: path)
            }
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let inheritedBit = try FileSystemAPITests.CopyTests.inheritedSetGIDBit(in: workspace.root)

        try fileSystem.copyItem(at: src, to: dst)

        // NOTE: When running as root the read-only modes do not restrict the copy, but the
        // exact final modes below are still asserted. Populating the destination relies on
        // the temporary u+rwx window; the committed modes must match the source exactly,
        // except that the new directories also keep the set-GID bit they inherit.
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies([
            "": .copiedItem.excluding(.permissions),
            "sub": .copiedItem.excluding(.permissions),
        ])
        try Support.expectTree(at: dst, matches: expectation)
        let dirPermissions = FilePermissions(rawValue: 0o500).union(inheritedBit)
        #expect(try Support.ItemMetadata.captureSecurity(at: dst).permissions == dirPermissions)
        #expect(try Support.ItemMetadata.captureSecurity(at: dst.appending("sub")).permissions == dirPermissions)

    }

}
#endif
