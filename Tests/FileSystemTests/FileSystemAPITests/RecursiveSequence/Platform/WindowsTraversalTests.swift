#if canImport(WinSDK)

import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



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

    // NOTE: POSIX still opens each subdirectory by its full path and follows a symbolic link that has replaced it,
    // listing the link's target, until it opens subdirectories relative to the parent's descriptor as well.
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

}

#endif
