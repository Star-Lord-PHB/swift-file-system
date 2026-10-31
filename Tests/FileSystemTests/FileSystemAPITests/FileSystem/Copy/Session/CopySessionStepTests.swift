import Foundation
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of the copy session: one `copyStep()` advances one directory entry or one
    /// content block (on Windows, also of a named stream), and the state between steps is
    /// observable.
    @Suite("Session steps")
    struct CopySessionStepTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionStepTests {

    private func entryCount(of directory: FilePath) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: directory.string).count
    }


    @Test
    func `A small tree completes in one step per entry plus the file content steps`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "a.txt": .file(contents: "a contents"),
                "link": .symlink(target: "a.txt"),
                "sub": [
                    "b.txt": .file(contents: "b contents")
                ],
                "empty": [:],
            ]
        )
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false))
        // A file takes one step to register and then its content steps: one per block plus the
        // one that reads the end of the file.
        let stepsPerSmallFile = 3
        // After the root's own step above, every entry takes one step, a subdirectory another
        // when it is left, and the root one more when its enumeration ends.
        #expect(try CopyTests.stepToCompletion(&handler) == 2 * stepsPerSmallFile + 1 + 2 * 2 + 1)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        #expect(handler.errorCollector.errors.value == nil)
        // A step after completion changes nothing.
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    // `windowsPreserveExactDacl` changes how Windows creates the staged file and does nothing
    // elsewhere; the staging is the same either way.
    @Test(arguments: [false, true], [false, true])
    func `A root file is staged beside the target and filled one block per step`(
        exactDacl: Bool, targetExists: Bool
    ) throws {

        let chunk = CopyTests.contentCopyChunkSize
        let src = try workspace.makeLargeFile(at: "src.bin", byteCount: 2 * chunk + 1)
        let container = try workspace.makeDirectory(at: "container")
        let dst = container.appending("dst.bin")
        if targetExists {
            try workspace.makeFile(at: dst, contents: "existing contents")
        }
        let dstSnapshot = targetExists ? try Support.ItemSnapshot.capture(at: dst) : nil
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite, windowsPreserveExactDacl: exactDacl),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: false, hasItem: true))
        // The staged file appears with the registration, before any content step, and stays
        // the only extra entry.
        #expect(try entryCount(of: container) == (targetExists ? 2 : 1))
        #expect(handler.copyStep() == .paused)
        #expect(try entryCount(of: container) == (targetExists ? 2 : 1))
        // The target is untouched while the blocks go to the staged file.
        if let dstSnapshot {
            try Support.expectItem(at: dst, matches: dstSnapshot, using: .unchanged)
        } else {
            try Support.expectItemNotExistNoFollow(at: dst)
        }
        // Two more blocks, then the step that reads the end of the file and finishes.
        #expect(try CopyTests.stepToCompletion(&handler) == 3)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        #expect(try entryCount(of: container) == 1)
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)

    }

}
