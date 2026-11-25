import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension RecursiveSequenceAPITests.ErrorHandlingTests {

    // The entry is a directory when it is listed, and the traversal opens it on the next call; a file in its place by
    // then is a directory the traversal cannot enter.
    @Test
    func `Directory replaced by a file after its entry reports a not-a-directory sub-tree error`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "sub": [
                    "inner": .file(contents: "inner contents")
                ]
            ]
        )
        let subPath = path.appending("sub")

        var iterator = DirectoryEntryRecursiveSequence(dirAt: path).makeIterator()
        let first = try #require(try iterator.next())
        guard case .entry(let entry) = first, entry.path == "sub", entry.type == .directory else {
            Issue.record("Expected the entry of the directory first, got \(first)")
            return
        }

        try FileManager.default.removeItem(atPath: subPath.string)
        try workspace.makeFile(at: subPath, contents: "now a file")

        var rest = [DirectoryEntryRecursiveSequenceElement]()
        while let element = try iterator.next() {
            rest.append(element)
        }
        let log = TraversalLog(elements: rest)

        try #require(log.subTreeErrors.count == 1, "Expected one sub-tree error, got \(rest)")
        #expect(log.subTreeErrors[0].path == "sub")
        #expect(log.subTreeErrors[0].error.kind == .notADirectory)
        #expect(log.entries.isEmpty)
        #expect(log.cleanLeavingDirectories.isEmpty)
        #expect(log.leavingDirectoryErrors.isEmpty)
        #expect(log.entryErrors.isEmpty)

    }


    // The same one level down: the traversal opens the nested directory relative to its parent's handle. The error
    // names the nested path, and the parent is still left cleanly. The parent holds nothing else, since the order in
    // which siblings are listed differs between file systems.
    @Test
    func `A nested directory replaced by a file after its entry reports a not-a-directory sub-tree error at its path`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "outer": [
                    "sub": [
                        "inner": .file(contents: "inner contents")
                    ]
                ]
            ]
        )
        let subPath = path.appending("outer/sub")

        var iterator = DirectoryEntryRecursiveSequence(dirAt: path).makeIterator()
        let first = try #require(try iterator.next())
        guard case .entry(let outer) = first, outer.path == "outer", outer.type == .directory else {
            Issue.record("Expected the entry of the outer directory first, got \(first)")
            return
        }
        let second = try #require(try iterator.next())
        guard case .entry(let sub) = second, sub.path == "outer/sub", sub.type == .directory else {
            Issue.record("Expected the entry of the nested directory next, got \(second)")
            return
        }

        try FileManager.default.removeItem(atPath: subPath.string)
        try workspace.makeFile(at: subPath, contents: "now a file")

        var rest = [DirectoryEntryRecursiveSequenceElement]()
        while let element = try iterator.next() {
            rest.append(element)
        }
        let log = TraversalLog(elements: rest)

        try #require(log.subTreeErrors.count == 1, "Expected one sub-tree error, got \(rest)")
        #expect(log.subTreeErrors[0].path == "outer/sub")
        #expect(log.subTreeErrors[0].error.kind == .notADirectory)
        #expect(log.cleanLeavingDirectories == ["outer"])
        #expect(log.entries.isEmpty)
        #expect(log.leavingDirectoryErrors.isEmpty)
        #expect(log.entryErrors.isEmpty)

    }

}
