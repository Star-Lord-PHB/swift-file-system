import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// Cancellation takes effect at the next step: the copy ends with whatever the interrupted
    /// step left cleaned up, and nothing is reported as an item error. Every test sets the token
    /// between two steps, so the outcome does not depend on timing.
    @Suite("Session cancellation")
    struct CopySessionCancellationTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionCancellationTests {

    /// Takes the write access to the directory at `path` away, so that the copy has to extend its
    /// permissions to add entries to it. POSIX leaves the owner read and search permission;
    /// Windows installs a protected DACL that lets everyone only read and traverse it. The copy
    /// goes by the mode or the DACL, whether or not the process is bound by them.
    private func restrictToReading(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: FILE_GENERIC_READ | FILE_GENERIC_EXECUTE),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try Support.setProtectedNativeWindowsDacl(
            dacl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path.string)
        #endif
    }


    /// Gives full access to the directory at `path` again, so that the workspace can be removed;
    /// call from a `defer`.
    private func restoreFullAccess(at path: FilePath) {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try? Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: false)
        #else
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.string)
        #endif
    }


    @Test
    func `Cancelling before the first step ends the copy without creating the target`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        let dst = workspace.path("dst")
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.operationCancelled == true)
        // Cancellation is not an item error and does not go through the error strategy.
        #expect(handler.errorCollector.errors.value == nil)
        try Support.expectItemNotExistNoFollow(at: dst)
        // A step after the end changes nothing.
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))

    }


    @Test
    func `Cancelling with a file in progress keeps the existing target intact`() throws {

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
        let dstFileSnapshot = try Support.ItemSnapshot.capture(at: dst.appending("file.txt"))
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The root directory, then the file registration: the staged copy now exists beside
        // the target.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        // The target keeps its own state and the staged file is gone.
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .logicalContents)
        expectation.expectItem(at: "file.txt", matching: dstFileSnapshot, using: .unchanged)
        try Support.expectTree(at: dst, matches: expectation, allowingMissingItems: true)

    }


    @Test
    func `Cancelling with a file in progress restores the source directory access time`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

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
        try Support.ageAccessTime(at: src)
        let srcBefore = try Times.capture(at: src)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite, preserveSrcAccessTime: true),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // Enumerating the root pushes its access time before the file is registered.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        let srcAfter = try Times.capture(at: src)
        #expect(srcAfter.access == srcBefore.access)
        #expect(srcAfter.modification == srcBefore.modification)

    }


    @Test
    func `Cancelling between entries keeps the completed entries`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "a.txt": .file(contents: "a contents"),
                "b.txt": .file(contents: "b contents"),
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // Step until the first file, whichever the enumeration yields first, is complete.
        try CopyTests.step(&handler) { handler in
            try CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false)
                && CopyTests.entryCount(of: dst) == 1
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try CopyTests.entryCount(of: dst) == 1)
        try Support.expectTree(
            at: dst, matches: srcSnapshot, using: .logicalContents, allowingMissingItems: true
        )

    }


    @Test
    func `Cancelling with a directory on the stack keeps the directory`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        try CopyTests.step(&handler) { _ in
            try Support.itemExistsNoFollow(at: dst.appending("sub"))
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        // Directories are not rolled back; the one still on the stack stays, without contents
        // the source lacks.
        try Support.expectItemExistNoFollow(at: dst.appending("sub"))
        try Support.expectTree(
            at: dst, matches: srcSnapshot, using: .logicalContents, allowingMissingItems: true
        )

    }


    @Test
    func `Cancelling with a directory on the stack restores its source access time`() throws {

        try Support.requireAccessTimeUpdatesOnRead(in: workspace)

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let dst = workspace.path("dst")
        let srcSub = src.appending("sub")
        try Support.ageAccessTime(at: src)
        try Support.ageAccessTime(at: srcSub)
        let srcBefore = try Times.capture(at: src)
        let srcSubBefore = try Times.capture(at: srcSub)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // Registering the nested file means the subdirectory has been entered and enumerated, so
        // its access time has been pushed while it is still on the stack.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(try Times.capture(at: src).access == srcBefore.access)
        #expect(try Times.capture(at: srcSub).access == srcSubBefore.access)
        try Support.expectItemExistNoFollow(at: dst.appending("sub"))

    }


    // Permissions are not copied, so the directory is to end with its own on every platform:
    // POSIX would give it the mode of the source otherwise.
    @Test
    func `Cancelling a merge into a restricted directory restores its permissions`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        try restrictToReading(at: dst)
        defer { restoreFullAccess(at: dst) }
        let dstSnapshot = try Support.ItemSnapshot.capture(at: dst)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(
                existingTarget: .overwrite,
                metadataCopyOptions: .default.subtracting(.permissions)
            ),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The directory is on the stack while the temp item of the file is in it, and the copy
        // has extended its permissions to add the item.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        #expect(
            try Support.ItemSnapshot.capture(at: dst).metadata.security.permissions
                != dstSnapshot.metadata.security.permissions
        )
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try CopyTests.entryCount(of: dst) == 0)
        try Support.expectItem(at: dst, matches: dstSnapshot, using: .init(fields: .permissions))

    }


    @Test(arguments: [false, true])
    func `Cancelling mid-content removes the staged file and keeps the target as it was`(
        targetExists: Bool
    ) throws {

        let chunk = CopyTests.contentCopyChunkSize
        let src = try workspace.makeLargeFile(at: "src.bin", byteCount: 2 * chunk + 1)
        let container = try workspace.makeDirectory(at: "container")
        let dst = container.appending("dst.bin")
        if targetExists {
            try workspace.makeFile(at: dst, contents: "existing contents")
        }
        let dstSnapshot = targetExists ? try Support.ItemSnapshot.capture(at: dst) : nil
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The registration stages the copy beside the target; the next step fills one block.
        #expect(handler.copyStep() == .paused)
        #expect(handler.copyStep() == .paused)
        #expect(try CopyTests.entryCount(of: container) == (targetExists ? 2 : 1))
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        // The staged file is gone and the target keeps its own state.
        if let dstSnapshot {
            try Support.expectItem(at: dst, matches: dstSnapshot, using: .unchanged)
        } else {
            try Support.expectItemNotExistNoFollow(at: dst)
        }
        #expect(try CopyTests.entryCount(of: container) == (targetExists ? 1 : 0))

    }

}
