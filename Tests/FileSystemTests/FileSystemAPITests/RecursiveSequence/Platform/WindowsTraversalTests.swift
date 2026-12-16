#if canImport(WinSDK)

import Foundation
import SystemPackage
import Testing
import SwiftFileSystem
import PlatformCLib



extension RecursiveSequenceAPITests {

    /// The Windows traversal opens a subdirectory listed as a plain directory by its name relative to its parent's
    /// handle, without resolving a reparse point at that name.
    @Suite("Windows traversal")
    struct WindowsTraversalTests {

        typealias Support = RecursiveSequenceAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension RecursiveSequenceAPITests.WindowsTraversalTests {

    // A POSIX directory open cannot open a symbolic link itself, so a link in place of the directory reports a sub-tree
    // error there instead; see `POSIXTraversalErrorTests`.
    @Test
    func `Directory replaced by a junction after its entry is left without listing the junction's target`() throws {

        let outside = try workspace.makeFixture(at: "outside", ["secret": .file(contents: "secret")])
        let path = try workspace.makeFixture(at: "directory", ["sub": ["inner": .file(contents: "inner")]])
        let subPath = path.appending("sub")

        var iterator = DirectoryEntryRecursiveSequence(dirAt: path).makeIterator()
        let first = try #require(try iterator.next())
        guard case .entry(let entry) = first, entry.path == "sub", entry.type == .directory else {
            Issue.record("Expected the entry of the directory first, got \(first)")
            return
        }

        // The iterator opens the directory on the next call: replace it with a junction before that
        try FileManager.default.removeItem(atPath: subPath.string)
        try workspace.makeJunction(at: subPath, pointingTo: outside)

        var rest = [DirectoryEntryRecursiveSequenceElement]()
        while let element = try iterator.next() {
            rest.append(element)
        }

        try #require(rest.count == 1, "Expected only the leaving marker, got \(rest)")
        guard case .leavingDir(let leftPath, nil) = rest[0] else {
            Issue.record("Expected a clean leaving marker, got \(rest[0])")
            return
        }
        #expect(leftPath == "sub")

    }


    // The filter that owns the tag lists the contents of such a directory, so it is entered without
    // `FILE_OPEN_REPARSE_POINT`. No filter handles the tag here, so this fails with `ERROR_CANT_ACCESS_FILE`.
    @Test
    func `Directory whose reparse tag is not a name surrogate is entered through the filter of the tag`() throws {

        let path = try workspace.makeFixture(at: "directory", ["sub": [:]])
        let subPath = path.appending("sub")
        // The workspace's own removal through Foundation may not delete it.
        defer { _ = subPath.withPlatformString { RemoveDirectoryW($0) } }
        try Support.setUnhandledReparseTag(on: subPath)

        let elements = try DirectoryEntryRecursiveSequence(dirAt: path).map(\.self)

        try #require(elements.count == 2)
        guard case .entry(let entry) = elements[0], case .subTreeError(let errorPath, let error) = elements[1] else {
            Issue.record("Expected an entry and a sub-tree error, got \(elements)")
            return
        }
        #expect(entry.path == "sub")
        #expect(entry.type == .directory)
        #expect(entry.type.windowsReparseTag?.rawValue == 0x1234)
        #expect(errorPath == "sub")
        #expect(error.systemCode?.rawValue == DWORD(ERROR_CANT_ACCESS_FILE))

    }


    @Test
    func `Link listed without its reparse tag has the type of the link and is not entered`() throws {

        for link in try Support.requireLinksListedWithoutTag() {

            let name = try #require(link.lastComponent)
            let expectedType = try FileSystem().info(ofItemAt: link, followSymlink: false).type
            try #require(expectedType != .directory)

            var iterator = DirectoryEntryRecursiveSequence(dirAt: link.removingLastComponent()).makeIterator()
            var element = try iterator.next()
            while let current = element, current.path != FilePath(root: nil, components: name) {
                iterator.skipDescendants()
                element = try iterator.next()
            }

            guard case .entry(let entry)? = element, entry.type == expectedType else {
                // Advancing here could list the contents of the link, see `requireLinksListedWithoutTag`
                Issue.record("Expected \(link) to be listed as \(expectedType), got \(String(describing: element))")
                continue
            }
            let following = try iterator.next()
            #expect(following?.path.components.first != name, "\(link)")

        }

    }

}

#endif
