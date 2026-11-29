#if !canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("POSIX traversal errors")
    struct POSIXTraversalErrorTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.POSIXTraversalErrorTests {

    private func setPermissions(_ permissions: Int, at path: FilePath) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions],
            ofItemAtPath: path.string
        )
    }


    /// Restores permissions that would otherwise keep the workspace from being cleaned up.
    private func restoreDefaultDirectoryPermissions(at path: FilePath) {
        try? setPermissions(0o755, at: path)
    }


    @Test
    func `No-execute directory reports each child and copies the rest`() throws {

        try Support.requirePermissionChecksEnforced()

        let src = try workspace.makeFixture(
            at: "src",
            [
                "ok.txt": .file(contents: "ok"),
                "r-only": [
                    "inner": .file(contents: "inner contents")
                ],
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let rOnlyPath = src.appending("r-only")
        try setPermissions(0o444, at: rOnlyPath)
        defer { restoreDefaultDirectoryPermissions(at: rOnlyPath) }

        let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()

        // Restore the copied directory's mode (it received the restricted source mode, which
        // is excluded from comparison below) so the exact-tree sweep can enumerate it.
        restoreDefaultDirectoryPermissions(at: dst.appending("r-only"))

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            // The child's type still comes from the directory entry, so the failure surfaces
            // when its contents cannot be opened.
            errors: [("r-only/inner", .copyContents, .permissionDenied)]
        )
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        expectation.removeItem(at: "r-only/inner")
        // The directory is copied with its current restricted mode, which the earlier
        // snapshot cannot match.
        try expectation.updatePolicies(["r-only": .copiedItem.excluding(.permissions)])
        try Support.expectTree(at: dst, matches: expectation)

    }

}

#endif
