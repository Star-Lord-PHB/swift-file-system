import Foundation
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// An abort raised inside a file step cleans up the same way as one raised in a directory
    /// step: the staged file goes, the source file it read gets its access time back, and so do
    /// the source directories still on the stack.
    @Suite("Session abort")
    struct CopySessionAbortTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionAbortTests {

    /// Replaces the file at `path` with a non-empty directory, so that renaming the staged copy
    /// onto it fails inside the file step, and returns snapshots of the two new items.
    private func replaceWithDirectory(
        at path: FilePath
    ) throws -> (directory: Support.ItemSnapshot, child: Support.ItemSnapshot) {
        try FileManager.default.removeItem(atPath: path.string)
        let child = try workspace.makeFile(at: path.appending("child.txt"), contents: "dst child")
        return (
            directory: try Support.ItemSnapshot.capture(at: path),
            child: try Support.ItemSnapshot.capture(at: child)
        )
    }


    @Test
    func `An abort from the file step removes the staged file and reports the item`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst contents")
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: .init(),
            errorStrategy: .abortOnError
        )

        // The root directory, then the file registration: the staged copy exists beside the target.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        let replaced = try replaceWithDirectory(at: dst.appending("file.txt"))
        // One content block, then the end-of-file step whose rename fails.
        #expect(try CopyTests.stepToCompletion(&handler) == 2)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        let itemErrors = handler.errorCollector.errors.value
        #expect(itemErrors?.count == 1)
        #expect(itemErrors?.first.itemRelativePath == "file.txt")
        #expect(itemErrors?.first.operation == .copyContents)
        #if canImport(WinSDK)
        #expect(itemErrors?.first.kind == .windows.permissionDeniedOrIsADirectory)
        #else
        #expect(itemErrors?.first.kind == .isADirectory)
        #endif
        // The destination holds the replaced target and nothing the source lacks: the staged
        // file is gone.
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .logicalContents)
        expectation.expectItem(at: "file.txt", matching: replaced.directory, using: .logicalContents)
        expectation.expectItem(
            at: "file.txt/child.txt", matching: replaced.child, using: .logicalContents
        )
        try Support.expectTree(at: dst, matches: expectation, allowingMissingItems: true)

    }


    #if canImport(WinSDK)
    // The staged file takes the attributes of its source before it is renamed, and a READONLY
    // file refuses a plain deletion.
    @Test
    func `An abort from the file step removes a read-only staged file`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        let srcFile = src.appending("file.txt")
        defer { Support.clearNativeWindowsAttributes(at: srcFile) }
        try Support.addNativeWindowsAttributes([.windows.isReadOnly], at: srcFile)
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst contents")
            ]
        )
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: .init(),
            errorStrategy: .abortOnError
        )

        // The root directory, then the file registration: the staged copy exists beside the target.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        _ = try replaceWithDirectory(at: dst.appending("file.txt"))
        try CopyTests.stepToCompletion(&handler)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        let itemErrors = handler.errorCollector.errors.value
        #expect(itemErrors?.count == 1)
        #expect(itemErrors?.first.itemRelativePath == "file.txt")
        #expect(itemErrors?.first.operation == .copyContents)
        #expect(itemErrors?.first.kind == .windows.permissionDeniedOrIsADirectory)
        // The directory that replaced the target is all that is left: the staged file is gone.
        #expect(try CopyTests.entryCount(of: dst) == 1)

    }
    #endif


    @Test
    func `An abort from the file step restores the access times of the source file and its directory`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        // Not a .txt file, which the Windows search indexer reads soon after it is made.
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.bin": .file(contents: "src contents")
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.bin": .file(contents: "dst contents")
            ]
        )
        try Support.ageAccessTime(at: src)
        let srcBefore = try Times.capture(at: src)
        let srcFile = src.appending("file.bin")
        let srcFileBefore = try Times.capture(at: srcFile)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite, preserveSrcAccessTime: true),
            cancellationToken: .init(),
            errorStrategy: .abortOnError
        )

        // Enumerating the root pushes its access time before the file is registered.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        // The registration cached the times of the file. Moved away from them, its access time
        // shows whether the abort writes them back, whether or not the reads of the copy move it.
        try Support.writeTimes(
            creation: nil,
            access: srcFileBefore.access.adding(seconds: -86_400),
            modification: nil,
            at: srcFile
        )
        _ = try replaceWithDirectory(at: dst.appending("file.bin"))
        try CopyTests.stepToCompletion(&handler)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        let srcAfter = try Times.capture(at: src)
        #expect(srcAfter.access == srcBefore.access)
        #expect(srcAfter.modification == srcBefore.modification)
        #expect(try Times.capture(at: srcFile).access == srcFileBefore.access)

    }

}
