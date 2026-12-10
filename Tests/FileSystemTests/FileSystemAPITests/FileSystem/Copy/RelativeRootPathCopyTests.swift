import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// Roots given as paths relative to the working directory. The working directory belongs to the
    /// whole process, so these copies run in the child process of an exit test, which changes it
    /// without affecting the tests running alongside.
    @Suite("Relative root paths")
    struct RelativeRootPathCopyTests {

        typealias Support = FileSystemAPITests.Support

    }

}



// swift-testing has no exit tests on iOS, tvOS, watchOS, visionOS, Android or WASI.
#if !(os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Android) || os(WASI))
extension FileSystemAPITests.CopyTests.RelativeRootPathCopyTests {

    // A destination root named by a single component has no parent in its path: the items the copy
    // makes next to it, such as the temp file or link that is renamed into place, and on Windows
    // the parent directory whose access and DACL the creation consults, are found through the
    // working directory.
    @Test
    func `Copies a file, a directory and a link to destinations named by a single component`() async throws {

        // The child process runs with the same token, so where a link cannot be copied the test is
        // cancelled here.
        try Support.requireSymlinkCopyAvailable(in: Support.Workspace())

        await #expect(processExitsWith: .success) {
            do {

                // The child process makes the sources in a workspace of its own and makes it the working directory.
                let workspace = try Support.Workspace(name: "Copies to single-component destinations")
                // Runs last: on Windows the working directory cannot be removed.
                defer { try? workspace.cleanup() }

                let srcFile = try workspace.makeFile(at: "src-file", contents: "file contents")
                let srcDir = try workspace.makeFixture(
                    at: "src-dir",
                    [
                        "file.txt": .file(contents: "nested contents"),
                        "sub": [
                            "deep.txt": .file(contents: "deep contents")
                        ],
                    ]
                )
                let srcLink = try workspace.makeSymlink(at: "src-link", pointingTo: "src-file")
                let snapshots = [
                    "dst-file": try Support.TreeSnapshot.capture(at: srcFile),
                    "dst-dir": try Support.TreeSnapshot.capture(at: srcDir),
                    "dst-link": try Support.TreeSnapshot.capture(at: srcLink),
                ]

                let originalDirectory = FileManager.default.currentDirectoryPath
                try #require(FileManager.default.changeCurrentDirectoryPath(workspace.root.string))
                defer { _ = FileManager.default.changeCurrentDirectoryPath(originalDirectory) }

                let fileSystem = FileSystem()
                try fileSystem.copyItem(at: srcFile, to: "dst-file")
                try fileSystem.copyItem(at: srcDir, to: "dst-dir")
                try fileSystem.copyItem(at: srcLink, to: "dst-link")

                for (name, snapshot) in snapshots {
                    try Support.expectTree(at: workspace.path(name), matches: snapshot, using: .copiedItem)
                }

            } catch is ExpectationFailedError {
                // The failed `#require` has recorded its issue already.
            } catch {
                Issue.record(error)
            }
        }

    }

}
#endif
