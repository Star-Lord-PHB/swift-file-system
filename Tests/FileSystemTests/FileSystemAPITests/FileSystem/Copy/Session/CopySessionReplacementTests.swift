import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of a copy whose source or destination subdirectory is moved away, or replaced by
    /// a link, between two steps. The copy works through the handles it opened as it went: a
    /// subdirectory it has entered is followed wherever it is moved, and one it has not entered yet is
    /// opened by name relative to its parent, without following a link.
    @Suite("Session replaced directories")
    struct CopySessionReplacementTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: After the copy, every tree is checked once, before anything else lists a directory in it: on
// Windows each listing pushes the access time of the directory, and on Linux the first listing after a
// commit does, as the commit leaves the status change time after the access time it writes back.
extension FileSystemAPITests.CopyTests.CopySessionReplacementTests {

    /// Moves the directory at `path` to `moved` in the workspace and returns its new path, then puts a
    /// link to the directory at `target` in its place: a symbolic link, or on Windows a junction.
    @discardableResult
    private func replaceWithDirectoryLink(
        at path: FilePath,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let moved = workspace.path("moved")
        try FileManager.default.moveItem(atPath: path.string, toPath: moved.string)
        #if canImport(WinSDK)
        try workspace.makeJunction(at: path, pointingTo: target, sourceLocation: sourceLocation)
        #else
        try workspace.makeSymlink(at: path, pointingTo: target, sourceLocation: sourceLocation)
        #endif
        return moved
    }


    /// The errors reported when the commit of a directory the copy never entered opens its source by
    /// name and the open fails with `kind`. Windows opens it to list its named streams, Darwin for
    /// its extended attributes and for its ACL, and Linux, Android and FreeBSD for its extended
    /// attributes, each only when the options copy them (the ACL needs both `.permissions` and
    /// `.darwinACL`); the default options copy them all. The commit on OpenBSD does not open the
    /// source.
    private static func sourceOpenAtCommitReports(
        at path: FilePath,
        kind: PlatformErrorKind
    ) -> [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)] {
        #if canImport(WinSDK)
        [(path, .copyAlternateDataStreams, kind)]
        #elseif canImport(Darwin)
        [(path, .copyExtendedAttributes, kind), (path, .copyDarwinACL, kind)]
        #elseif os(Linux) || os(Android) || os(FreeBSD)
        [(path, .copyExtendedAttributes, kind)]
        #else
        []
        #endif
    }


    // Its contents cannot be copied once its source is gone, and its commit writes the metadata cached
    // when its parent listed it. The subdirectory has no named stream: on Windows writing one sets
    // ARCHIVE on the source, which a copy that cannot get the stream would lack.
    @Test
    func `A source subdirectory moved away before it is entered is reported for its contents, and its copy gets the metadata read when it was listed`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The step that makes the copy of the subdirectory enters it only in the next one.
        try CopyTests.step(&handler) { _ in
            try Support.itemExistsNoFollow(at: dst.appending("sub"))
        }
        try FileManager.default.moveItem(
            atPath: src.appending("sub").string,
            toPath: workspace.path("moved").string
        )
        try CopyTests.stepToCompletion(&handler)

        try CopyTests.expectReport(
            handler.reportResult().makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub", .copyContents, .notFound)]
                + Self.sourceOpenAtCommitReports(at: "sub", kind: .notFound)
        )
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        expectation.removeItem(at: "sub/inner.txt")
        try Support.expectTree(at: dst, matches: expectation)

    }


    @Test
    func `A source subdirectory moved away after it is entered is copied without a report`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "a.txt": .file(contents: "a contents"),
                    "b.txt": .file(contents: "b contents"),
                ]
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        let dstSub = dst.appending("sub")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // One entry of the subdirectory is copied, and the next is not registered yet.
        try CopyTests.step(&handler) { handler in
            try CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false)
                && Support.itemExistsNoFollow(at: dstSub)
                && CopyTests.entryCount(of: dstSub) == 1
        }
        try FileManager.default.moveItem(
            atPath: src.appending("sub").string,
            toPath: workspace.path("moved").string
        )
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.reportResult().makeItemErrorReport() == nil)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    #if canImport(Darwin)
    // The commit reads them through the descriptor the enumeration opened when it entered the
    // subdirectory.
    @Test
    func `The copy of a source subdirectory moved away after it is entered gets its extended attributes`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "a.txt": .file(contents: "a contents"),
                    "b.txt": .file(contents: "b contents"),
                ]
            ]
        )
        let attributeName = "com.example.session"
        let attributeValue = Array("sub value".utf8)
        try #require(
            src.appending("sub").withPlatformString {
                setxattr($0, attributeName, attributeValue, attributeValue.count, 0, XATTR_NOFOLLOW)
            } == 0
        )
        let dst = workspace.path("dst")
        let dstSub = dst.appending("sub")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // One entry of the subdirectory is copied, and the next is not registered yet.
        try CopyTests.step(&handler) { handler in
            try CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false)
                && Support.itemExistsNoFollow(at: dstSub)
                && CopyTests.entryCount(of: dstSub) == 1
        }
        try FileManager.default.moveItem(
            atPath: src.appending("sub").string,
            toPath: workspace.path("moved").string
        )
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.reportResult().makeItemErrorReport() == nil)
        let capacity = 64
        var value = [UInt8](repeating: 0, count: capacity)
        let length = dstSub.withPlatformString {
            getxattr($0, attributeName, &value, capacity, 0, XATTR_NOFOLLOW)
        }
        #expect(Array(value.prefix(max(length, 0))) == attributeValue)

    }
    #endif


    // On Windows the copy of the subdirectory can only be moved while no entry is open in it.
    @Test
    func `A destination subdirectory moved away after it is entered receives the rest of its entries, and the link put in its place and the link's target are left unchanged`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "a.txt": .file(contents: "a contents"),
                    "b.txt": .file(contents: "b contents"),
                ]
            ]
        )
        // Empty: on Windows the check of the destination tree lists the target through the junction.
        let outside = try workspace.makeDirectory(at: "outside")
        let outsideSnapshot = try Support.TreeSnapshot.capture(at: outside)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        // The subdirectory again on its own, for the copy that is moved away. It comes after the
        // snapshot of the whole source, whose entries under the subdirectory the expectation of the
        // destination drops, so that the reads of that snapshot do not leave this one behind.
        let srcSubSnapshot = try Support.TreeSnapshot.capture(at: src.appending("sub"))
        let dst = workspace.path("dst")
        let dstSub = dst.appending("sub")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // One entry of the subdirectory is copied, and the next is not registered yet.
        try CopyTests.step(&handler) { handler in
            try CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false)
                && Support.itemExistsNoFollow(at: dstSub)
                && CopyTests.entryCount(of: dstSub) == 1
        }
        let moved = try replaceWithDirectoryLink(at: dstSub, pointingTo: outside)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: dstSub)
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.reportResult().makeItemErrorReport() == nil)
        try Support.expectTree(at: outside, matches: outsideSnapshot, using: .unchanged)
        try Support.expectTree(at: moved, matches: srcSubSnapshot, using: .copiedItem)
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        for relativePath in srcSubSnapshot.descendants.keys {
            expectation.removeItem(at: FilePath("sub").appending(relativePath.components))
        }
        expectation.expectItem(at: "sub", matching: linkSnapshot, using: .unchanged)
        try Support.expectTree(at: dst, matches: expectation)

    }


    // The enumeration opens a subdirectory relative to its parent without following a link. POSIX then
    // fails to open the link as a directory, and so does the commit where it opens the source again;
    // Windows opens the link itself, which lists nothing, and leaves it without an error (see
    // `WindowsTraversalTests`).
    @Test
    func `A source subdirectory replaced by a link before it is entered does not copy the link's target`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let target = try workspace.makeFixture(
            at: "target",
            [
                "secret.txt": .file(contents: "secret contents")
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let targetSnapshot = try Support.TreeSnapshot.capture(at: target)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The step that makes the copy of the subdirectory enters it only in the next one.
        try CopyTests.step(&handler) { _ in
            try Support.itemExistsNoFollow(at: dst.appending("sub"))
        }
        try replaceWithDirectoryLink(at: src.appending("sub"), pointingTo: target)
        try CopyTests.stepToCompletion(&handler)

        let report = handler.reportResult().makeItemErrorReport()
        #if canImport(WinSDK)
        #expect(report == nil)
        #else
        #if os(Linux) || os(Android)
        // Before Linux 4.7 the trailing symlink fails with ELOOP ahead of the O_DIRECTORY check.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let kind = switch (version.majorVersion, version.minorVersion) {
            case (5..., _), (4, 7...): .notADirectory
            default: .pathResolutionFailed
        } as PlatformErrorKind
        #else
        let kind = PlatformErrorKind.notADirectory
        #endif
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub", .copyContents, kind)]
                + Self.sourceOpenAtCommitReports(at: "sub", kind: kind)
        )
        #endif
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        expectation.removeItem(at: "sub/inner.txt")
        try Support.expectTree(at: dst, matches: expectation)
        #expect(try CopyTests.entryCount(of: dst.appending("sub")) == 0)
        try Support.expectTree(at: target, matches: targetSnapshot, using: .unchanged)

    }


    /// What a source subdirectory is replaced by.
    enum SubdirectoryReplacement: String, CaseIterable {
        case directory
        case directoryLink
    }


    // The access time of the subdirectory is cached as its parent lists it, and goes back only to the
    // item it was cached from. A directory put in its place is entered and listed, and so is a junction
    // on Windows; POSIX fails to open a link as a directory and never enters it.
    @Test(arguments: SubdirectoryReplacement.allCases)
    func `A source subdirectory replaced before it is entered does not get the access time cached for the original`(
        replacement: SubdirectoryReplacement
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.bin": .file(contents: "inner contents")
                ]
            ]
        )
        let target = try workspace.makeDirectory(at: "target")
        let srcSub = src.appending("sub")
        // Aged, the access time of the original is one its replacement, made later, cannot have.
        try Support.ageAccessTime(at: srcSub)
        let originalBefore = try Times.capture(at: srcSub)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(preserveSrcAccessTime: true),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The step that makes the copy of the subdirectory enters it only in the next one.
        try CopyTests.step(&handler) { _ in
            try Support.itemExistsNoFollow(at: dst.appending("sub"))
        }
        switch replacement {
            case .directory:
                try FileManager.default.moveItem(atPath: srcSub.string, toPath: workspace.path("moved").string)
                try workspace.makeFixture(at: srcSub, ["other.bin": .file(contents: "other contents")])
            case .directoryLink:
                try replaceWithDirectoryLink(at: srcSub, pointingTo: target)
        }
        try CopyTests.stepToCompletion(&handler)

        #expect(try Times.capture(at: srcSub).access != originalBefore.access)

    }

}
