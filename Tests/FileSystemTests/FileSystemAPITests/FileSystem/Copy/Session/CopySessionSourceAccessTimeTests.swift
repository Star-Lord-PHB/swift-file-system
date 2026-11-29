import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of which source items a copy that preserves the source access time writes
    /// the cached access time back to, and at which exits: only the items it has read, on every
    /// exit once it has read them. Each test moves the access time of a source away from the
    /// cached value between two steps, so the outcome shows whether the copy wrote it back,
    /// whether or not its reads move it, and needs no volume probe.
    @Suite("Session source access time")
    struct CopySessionSourceAccessTimeTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionSourceAccessTimeTests {

    /// Moves the access time of the item at `path`, without following a link, to a day before
    /// `cached`, and returns it.
    private func moveAccessTime(
        at path: FilePath,
        awayFrom cached: FileSystemTestSupport.ItemMetadata.Timestamp,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FileSystemTestSupport.ItemMetadata.Timestamp {
        let moved = cached.adding(seconds: -86_400)
        try Support.writeTimes(
            creation: nil,
            access: moved,
            modification: nil,
            at: path,
            sourceLocation: sourceLocation
        )
        return moved
    }


    /// How the copy of a source file ends.
    enum FileExit: String, CaseIterable {
        /// Cancelled after the step that registers the file, before its first content step.
        case cancelBeforeFirstContentStep
        /// Cancelled after the first content step.
        case cancelAfterFirstContentStep
        case completion
    }


    /// Whether the copy of a source file has read it when it ends by `exit`: POSIX reads it from
    /// its first content step, and Windows from the open of its data in the step that registers
    /// it.
    private static func copyHasReadSource(before exit: FileExit) -> Bool {
        #if canImport(WinSDK)
        true
        #else
        exit != .cancelBeforeFirstContentStep
        #endif
    }


    @Test(arguments: FileExit.allCases)
    func `A source file whose access time moves during its copy gets the cached one back only once the copy has read it`(
        exit: FileExit
    ) throws {

        let src = try workspace.makeFile(at: "src.bin", contents: "src contents")
        let dst = workspace.path("dst.bin")
        let before = try Times.capture(at: src)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The step that registers the file caches its times. The file takes a single block, which
        // the first content step reads; the next step reads its end.
        try #require(handler.copyStep() == .paused)
        if exit == .cancelAfterFirstContentStep {
            try #require(handler.copyStep() == .paused)
        }
        let moved = try moveAccessTime(at: src, awayFrom: before.access)
        if exit == .completion {
            try CopyTests.stepToCompletion(&handler)
        } else {
            token.cancel()
            #expect(handler.copyStep() == .completed)
        }
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: exit != .completion))
        #expect(handler.errorCollector.errors.value == nil)
        let expected = Self.copyHasReadSource(before: exit) ? before.access : moved
        #expect(try Times.capture(at: src).access == expected)

    }


    // The copy of a directory is made in the step that pushes the directory, which is entered only
    // in a later step: the root by the enumeration, which opens it when it is first read, and a
    // subdirectory in the step after the one that lists it.
    @Test(arguments: ["", "sub"] as [String])
    func `Cancelling before a source directory is entered does not write its cached access time back`(
        directory: String
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.bin": .file(contents: "inner contents")
                ]
            ]
        )
        let srcDirectory = src.appending(directory)
        let dst = workspace.path("dst")
        let before = try Times.capture(at: srcDirectory)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        try CopyTests.step(&handler) { _ in
            try Support.itemExistsNoFollow(at: dst.appending(directory))
        }
        let moved = try moveAccessTime(at: srcDirectory, awayFrom: before.access)
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try Times.capture(at: srcDirectory).access == moved)

    }


    // The copy of a directory caches its times in the step that makes it, the root's in the first
    // step and a subdirectory's as its parent lists it, and fails to enter it in a later step.
    @Test(arguments: ["", "sub"] as [String])
    func `A source directory that cannot be entered does not get its cached access time written back`(
        directory: String
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.bin": .file(contents: "inner contents")
                ]
            ]
        )
        let srcDirectory = src.appending(directory)
        let dst = workspace.path("dst")
        defer {
            CopyTests.restoreAccess(at: srcDirectory)
            CopyTests.restoreAccess(at: dst.appending(directory))
        }
        // Before the times are captured: on Windows writing the DACL of a directory pushes its
        // access time.
        try CopyTests.makeUnenterable(at: srcDirectory)
        let before = try Times.capture(at: srcDirectory)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.step(&handler) { _ in
            try Support.itemExistsNoFollow(at: dst.appending(directory))
        }
        let moved = try moveAccessTime(at: srcDirectory, awayFrom: before.access)
        try CopyTests.stepToCompletion(&handler)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        #expect(try Times.capture(at: srcDirectory).access == moved)

    }

}
