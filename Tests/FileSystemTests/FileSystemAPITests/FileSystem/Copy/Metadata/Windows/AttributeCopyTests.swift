#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Windows attributes")
    struct AttributeCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: The sparse attribute and the allocated size are not preserved by the copy and are
// deliberately not asserted. Named streams are copied under `windowsCopyAlternateDataStreams`
// and are not asserted here either.
extension FileSystemAPITests.CopyTests.AttributeCopyTests {

    @Test
    func `Copies file attributes`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try Support.addNativeWindowsAttributes(
            [.windows.isHidden, .windows.isNotContentIndexed],
            at: src
        )
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test
    func `Copies dir attributes`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents")
            ]
        )
        try Support.addNativeWindowsAttributes(
            [.windows.isHidden, .windows.isNotContentIndexed],
            at: src
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test
    func `A new directory whose inherited DACL denies FILE_WRITE_ATTRIBUTES gets its attributes and times`() throws {

        let parent = try workspace.makeDirectory(at: "parent")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let user = try Support.currentUserIdentity().rawId.string
        // 0x100 is FILE_WRITE_ATTRIBUTES.
        try CopyTests.restrictNewItems(
            inDirectoryAt: parent,
            to: "(D;OICIIO;0x100;;;\(user))(A;OICIIO;FA;;;\(user))"
        )
        // Not made by the workspace, which writes the times of what it makes and would need
        // FILE_WRITE_ATTRIBUTES for it.
        let probe = parent.appending("probe")
        try FileManager.default.createDirectory(atPath: probe.string, withIntermediateDirectories: false)
        try Support.requireAccessDenied(.writeAttributes, at: probe, followSymlink: false)
        let src = try workspace.makeDirectory(at: "src")
        try Support.addNativeWindowsAttributes([.windows.isHidden], at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = parent.appending("dst")

        // The handle that creates the directory asks for FILE_WRITE_ATTRIBUTES, which the creation
        // grants whatever entries the directory inherits, and the copy writes the times and the
        // attributes through it.
        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem.excluding(.permissions))

    }


    @Test
    func `Copies a READONLY file to a new destination`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        let dst = workspace.path("dst.txt")
        defer {
            Support.clearNativeWindowsAttributes(at: src)
            Support.clearNativeWindowsAttributes(at: dst)
        }
        try Support.addNativeWindowsAttributes([.windows.isReadOnly], at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        // Ordering sentinel: READONLY refuses every later write open of the temporary
        // file, so the copy writes it last, through the handle the file was created
        // with — a reordering that needs a fresh open makes this copy fail outright.
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)

    }
    
    
    @Test
    func `Copies a READONLY symlink to a new destination`() throws {
        
        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeSymlink(at: "lnk", pointingTo: "missing")
        let dst = workspace.path("dst")
        defer {
            Support.clearNativeWindowsAttributes(at: src)
            Support.clearNativeWindowsAttributes(at: dst)
        }
        try Support.addNativeWindowsAttributes([.windows.isReadOnly], at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        
        try fileSystem.copyItem(at: src, to: dst)
        
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        
    }


    @Test
    func `Overwrites an existing destination with a READONLY file`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        let dst = try workspace.makeFile(at: "dst.txt", contents: "old contents")
        defer {
            Support.clearNativeWindowsAttributes(at: src)
            Support.clearNativeWindowsAttributes(at: dst)
        }
        try Support.addNativeWindowsAttributes([.windows.isReadOnly], at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        // READONLY on the temporary file does not block the rename onto the existing
        // destination: replacing is decided by the parent directory's permissions.
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


}

#endif
