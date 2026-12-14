#if canImport(WinSDK)

import SystemPackage
import Testing
import PlatformCLib
import SwiftFileSystem



extension FileSystemAPITests.RemovalTests {

    /// Entry kinds only Windows has.
    @Suite("Windows")
    struct RemovalWindowsTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.RemovalTests.RemovalWindowsTests {


    @Test
    func `Removes a junction without touching its target`() throws {

        let target = try workspace.makeFixture(
            at: "target",
            [
                "file": .file(contents: "target contents"),
                "nested": [
                    "file": .file(contents: "nested contents")
                ],
            ]
        )
        let root = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents")
            ]
        )
        try workspace.makeJunction(at: root.appending("junction"), pointingTo: target)
        let targetSnapshot = try Support.TreeSnapshot.capture(at: target)

        try fileSystem.removeItem(at: root)

        try Support.expectItemNotExistNoFollow(at: root)
        try Support.expectTree(at: target, matches: targetSnapshot, using: .unchanged)

    }


    // Opening such an entry without `FILE_OPEN_REPARSE_POINT` fails with `ERROR_CANT_ACCESS_FILE`, so the removal
    // deletes it as it is, as `DeleteFileW` and `RemoveDirectoryW` do.
    @Test
    func `Removes a file and a directory whose reparse tag no filter handles`() throws {

        let root = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents"),
                "subdirectory": [:],
            ]
        )
        let file = root.appending("file")
        let directory = root.appending("subdirectory")
        // The workspace's own removal through Foundation may not delete them.
        defer {
            _ = file.withPlatformString { DeleteFileW($0) }
            _ = directory.withPlatformString { RemoveDirectoryW($0) }
        }
        try Support.setUnhandledReparseTag(on: file)
        try Support.setUnhandledReparseTag(on: directory)

        try fileSystem.removeItem(at: root)

        try Support.expectItemNotExistNoFollow(at: root)

    }

}

#endif
