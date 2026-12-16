#if !canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension RecursiveSequenceAPITests.ErrorHandlingTests {

    @Suite("POSIX traversal errors")
    struct POSIXTraversalErrorTests {

        typealias Support = RecursiveSequenceAPITests.Support
        typealias TraversalLog = RecursiveSequenceAPITests.ErrorHandlingTests.TraversalLog

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension RecursiveSequenceAPITests.ErrorHandlingTests.POSIXTraversalErrorTests {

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

}



extension RecursiveSequenceAPITests.ErrorHandlingTests.POSIXTraversalErrorTests {

    @Test
    func `Unreadable subdirectory reports a sub-tree error and siblings are still visited`() throws {

        try Support.requirePermissionChecksEnforced()

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "a-file": .file(contents: "a"),
                "locked": [
                    "inner": .file(contents: "inner contents")
                ],
                "z-file": .file(contents: "z")
            ]
        )
        let lockedPath = path.appending("locked")
        try setPermissions(0o000, at: lockedPath)
        defer { restoreDefaultDirectoryPermissions(at: lockedPath) }

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let elements = try sequence.map(\.self)
        let log = TraversalLog(elements: elements)

        #expect(log.entries.map(\.path).contains("a-file"))
        #expect(log.entries.map(\.path).contains("z-file"))
        #expect(log.entries.map(\.path).contains("locked"))
        #expect(!log.entries.map(\.path).contains("locked/inner"))
        try #require(log.subTreeErrors.count == 1)
        #expect(log.subTreeErrors[0].path == "locked")
        #expect(log.subTreeErrors[0].error.kind == .permissionDenied)
        #expect(log.cleanLeavingDirectories.isEmpty)
        #expect(log.leavingDirectoryErrors.isEmpty)
        #expect(log.entryErrors.isEmpty)

    }


    @Test
    func `Entries of a readable no-search directory are listed with their directory-entry kinds`() throws {

        try Support.requirePermissionChecksEnforced()

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "read-only": [
                    "inner": .file(contents: "inner contents")
                ]
            ]
        )
        let readOnlyPath = path.appending("read-only")
        try setPermissions(0o444, at: readOnlyPath)
        defer { restoreDefaultDirectoryPermissions(at: readOnlyPath) }

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let elements = try sequence.map(\.self)
        let log = TraversalLog(elements: elements)

        #expect(log.entries.map(\.path) == ["read-only", "read-only/inner"])
        #expect(log.entries.map(\.type.generalType) == [.directory, .regular])
        #expect(log.entryErrors.isEmpty)
        #expect(log.cleanLeavingDirectories == ["read-only"])
        #expect(log.leavingDirectoryErrors.isEmpty)
        #expect(log.subTreeErrors.isEmpty)

    }


    @Test
    func `Recursive sequence reports an unreadable root and ends`() throws {

        try Support.requirePermissionChecksEnforced()

        let path = try workspace.makeDirectory(at: "locked-root")
        try setPermissions(0o000, at: path)
        defer { restoreDefaultDirectoryPermissions(at: path) }

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        var iterator = sequence.makeIterator()

        let error = #expect(throws: PlatformError.self) {
            _ = try iterator.next()
        }
        #expect(error?.kind == .permissionDenied)
        #expect(try iterator.next() == nil)

    }



    // Skipping the directory keeps the iterator from trying to open it, so the failure it would have reported
    // never happens: the outcome is the traversal with the directory's region, here its sub-tree error, removed.
    @Test
    func `Skipping descendants of an unreadable directory reports no sub-tree error`() throws {

        try Support.requirePermissionChecksEnforced()

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "a-file": .file(contents: "a"),
                "locked": [
                    "inner": .file(contents: "inner contents")
                ],
                "z-file": .file(contents: "z")
            ]
        )
        let lockedPath = path.appending("locked")
        try setPermissions(0o000, at: lockedPath)
        defer { restoreDefaultDirectoryPermissions(at: lockedPath) }

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let baseline = try RecursiveSequenceAPITests.run(sequence)
        let expected = try baseline.removingRegion(of: "locked")

        let elements = try RecursiveSequenceAPITests.run(
            sequence,
            triggers: [.init(after: .entry("locked", .directory), .skipDescendants)]
        )

        #expect(baseline.contains(.subTreeError("locked", .permissionDenied)))
        #expect(elements == expected)

    }


    // The traversal opens a subdirectory relative to its parent without following a symbolic link, and a directory
    // open cannot open the link itself. Windows opens a junction in its place as a directory instead; see
    // `WindowsTraversalTests`.
    @Test
    func `Directory replaced by a symbolic link after its entry reports a sub-tree error without listing the link's target`() throws {

        let outside = try workspace.makeFixture(at: "outside", ["secret": .file(contents: "secret")])
        let path = try workspace.makeFixture(at: "directory", ["sub": ["inner": .file(contents: "inner")]])
        let subPath = path.appending("sub")

        var iterator = DirectoryEntryRecursiveSequence(dirAt: path).makeIterator()
        let first = try #require(try iterator.next())
        guard case .entry(let entry) = first, entry.path == "sub", entry.type == .directory else {
            Issue.record("Expected the entry of the directory first, got \(first)")
            return
        }

        // The iterator opens the directory on the next call: replace it with a link before that
        try FileManager.default.removeItem(atPath: subPath.string)
        try workspace.makeSymlink(at: subPath, pointingTo: outside)

        var rest = [DirectoryEntryRecursiveSequenceElement]()
        while let element = try iterator.next() {
            rest.append(element)
        }
        let log = TraversalLog(elements: rest)

        #if os(Linux) || os(Android)
        // Before Linux 4.7 the trailing symlink fails with ELOOP ahead of the O_DIRECTORY check.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let expectedKind = switch (version.majorVersion, version.minorVersion) {
            case (5..., _), (4, 7...): .notADirectory
            default: .pathResolutionFailed
        } as PlatformErrorKind
        #else
        let expectedKind = PlatformErrorKind.notADirectory
        #endif

        try #require(log.subTreeErrors.count == 1, "Expected one sub-tree error, got \(rest)")
        #expect(log.subTreeErrors[0].path == "sub")
        #expect(log.subTreeErrors[0].error.kind == expectedKind)
        #expect(log.entries.isEmpty)
        #expect(log.cleanLeavingDirectories.isEmpty)
        #expect(log.leavingDirectoryErrors.isEmpty)
        #expect(log.entryErrors.isEmpty)

    }

}

#endif
