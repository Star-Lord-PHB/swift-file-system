#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileHandleAPITests.DirectoryTests {

    @Suite("Windows listing")
    struct WindowsListingTests {

        typealias Support = FileHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileHandleAPITests.DirectoryTests.WindowsListingTests {

    private func denyListing(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let entries = [
            WindowsExplicitAccess(
                permission: .listDirectory,
                accessMode: .denyAccess,
                trustee: .everyone
            ),
            WindowsExplicitAccess(permission: .genericAll, trustee: .everyone)
        ]
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: true,
            sourceLocation: sourceLocation
        )
    }


    private func restoreFullAccess(at path: FilePath) {
        let entries = [
            WindowsExplicitAccess(permission: .genericAll, trustee: .everyone)
        ]
        try? Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: true
        )
    }

}



extension FileHandleAPITests.DirectoryTests.WindowsListingTests {

    @Test
    func `List-denied directory open fails`() throws {

        let path = try workspace.makeDirectory(at: "locked")
        try denyListing(at: path)
        defer { restoreFullAccess(at: path) }
        try Support.requireListingDenied(at: path)

        let error = #expect(throws: PlatformError.self) {
            _ = try DirectoryHandle(forDirAt: path)
        }

        #expect(error?.kind == .permissionDenied)

    }


    @Test
    func `Listing a directory list-denied after open fails once and ends`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents")
            ]
        )
        let handle = try DirectoryHandle(forDirAt: path)
        try denyListing(at: path)
        defer { restoreFullAccess(at: path) }
        try Support.requireListingDenied(at: path)

        // Each listing reopens the directory through the handle (`reOpenForDir()`, over
        // `NtCreateFileWrapped`), which runs a fresh access check, so a deny ACE installed after
        // open is observed even though the handle itself stays valid.
        let error = #expect(throws: PlatformError.self) {
            _ = try handle.entries()
        }
        #expect(error?.kind == .permissionDenied)

        let sequence = handle.entrySequence()
        var iterator = sequence.makeIterator()
        let firstError = #expect(throws: PlatformError.self) {
            _ = try iterator.next()
        }
        #expect(firstError?.kind == .permissionDenied)
        #expect(try iterator.next() == nil)
        #expect(iterator.ended == true)

    }


    @Test
    func `Open handle outlives directory rename`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents")
            ]
        )
        let movedPath = workspace.path("moved")
        let handle = try DirectoryHandle(forDirAt: path)

        try FileManager.default.moveItem(atPath: path.string, toPath: movedPath.string)

        // The listing reopens the directory through the handle rather than through the origin path,
        // so it keeps working after the rename, the same as the POSIX listing suite.
        try #require(!FileManager.default.fileExists(atPath: path.string))
        let entries = try handle.entries()
        #expect(entries.map(\.name) == ["file"])

        try handle.close()

    }


    // A listing reads the type this way for an entry without its reparse tag, which the links made here have.
    @Test
    func `Type read by a name relative to the directory is the one of the link itself`() throws {

        let path = try workspace.makeFixture(at: "directory", ["target": [:], "file": .file(contents: "contents")])
        try workspace.makeSymlink(at: "directory/directory link", pointingTo: "target")
        try workspace.makeSymlink(at: "directory/file link", pointingTo: "file")
        try workspace.makeJunction(at: "directory/junction", pointingTo: path.appending("target"))
        let handle = try UnsafeSystemHandle.openDir(at: path)

        let types = try ["target", "file", "directory link", "file link", "junction"].map { name in
            try InternalFS.getInfo(forDescendantAt: FilePath(name), inDir: handle.unownedHandle(), followSymlink: false).type.generalType
        }

        #expect(types == [.directory, .regular, .symlink, .symlink, .unknown])

        try handle.close()

    }


    @Test
    func `Listed types have the details of the reparse points`() throws {

        let path = try workspace.makeFixture(at: "directory", ["target": [:], "file": .file(contents: "contents")])
        try workspace.makeSymlink(at: "directory/directory link", pointingTo: "target")
        try workspace.makeSymlink(at: "directory/file link", pointingTo: "file")
        try workspace.makeJunction(at: "directory/junction", pointingTo: path.appending("target"))

        let entries = try DirectoryHandle(forDirAt: path).entries()
        let types = Dictionary(uniqueKeysWithValues: entries.map { ($0.name.string, $0.type) })

        #expect(Set(types.keys) == ["target", "file", "directory link", "file link", "junction"])
        for (name, type) in types {
            #expect(try type == FileSystem().info(ofItemAt: path.appending(name), followSymlink: false).type, "\(name)")
        }
        #expect(types["target"] == FileKind(.directory))
        #expect(types["file"] == FileKind(.regular))
        #expect(types["directory link"]?.windowsReparseTag == .symlink)
        #expect(types["directory link"]?.isWindowsDirectorySymlink == true)
        #expect(types["file link"]?.windowsReparseTag == .symlink)
        #expect(types["file link"]?.isWindowsDirectorySymlink == false)
        #expect(types["junction"]?.isJunction == true)

    }


    @Test
    func `Link listed without its reparse tag has the type of the link`() throws {

        for link in try Support.requireLinksListedWithoutTag() {

            let expectedType = try FileSystem().info(ofItemAt: link, followSymlink: false).type
            try #require(expectedType != .directory)

            let entries = try DirectoryHandle(forDirAt: link.removingLastComponent()).entries()
            let entry = try #require(entries.first { $0.name == link.lastComponent })

            #expect(entry.type == expectedType, "\(link)")

        }

    }

}

#endif
