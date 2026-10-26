#if canImport(WinSDK)

import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// `rename(to:replace:)`, the classic `FileRenameInfo` rename that moves fall back to on volumes
    /// without POSIX rename semantics. The method does not check the volume itself, so it is called
    /// directly here; moves on the test volume take the POSIX-semantics path instead.
    @Suite("Rename without POSIX semantics")
    struct RenameTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.RenameTests {

    enum SourceKind: String, CaseIterable {
        case file
        case directory
    }


    enum TargetKind: String, CaseIterable {
        case file
        case directorySymlink
        case junction
        case emptyDirectory
        case nonEmptyDirectory
    }


    /// Policy for an item that replaced an existing entry: NTFS file-name tunneling can give it
    /// the replaced entry's creation time.
    private var replacedItemPolicy: Support.ItemComparisonPolicy {
        .movedItem.excluding(.creationTime)
    }


    /// Creates the source item at `src`.
    private func makeSource(_ kind: SourceKind) throws -> FilePath {
        switch kind {
            case .file:
                return try workspace.makeFile(at: "src", contents: "source contents")
            case .directory:
                return try workspace.makeFixture(at: "src", ["file": .file(contents: "source file contents")])
        }
    }


    /// Creates the destination item at `container/dst`; links point to `link-target`, which holds
    /// one file.
    private func makeExistingTarget(_ kind: TargetKind) throws -> FilePath {
        try workspace.makeDirectory(at: "container")
        let dst = workspace.path("container/dst")
        switch kind {
            case .file:
                try workspace.makeFile(at: "container/dst", contents: "existing contents")
            case .directorySymlink:
                try workspace.makeSymlink(at: "container/dst", pointingTo: makeLinkTarget())
            case .junction:
                try Support.makeWindowsJunction(at: dst, pointingTo: makeLinkTarget())
            case .emptyDirectory:
                try workspace.makeDirectory(at: "container/dst")
            case .nonEmptyDirectory:
                try workspace.makeFile(at: "container/dst/other", contents: "other contents")
        }
        return dst
    }


    private func makeLinkTarget() throws -> FilePath {
        try workspace.makeFixture(at: "link-target", ["child": .file(contents: "link target contents")])
    }


    /// Opens the item at `src` the way moves open their source.
    private func openSource(at src: FilePath) throws(LowLevelError) -> UnsafeSystemHandle {
        try UnsafeSystemHandle.open(
            at: src,
            openOptions: .init(
                access: .none,
                creation: .never,
                followSymlink: false,
                platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                windowsExtraAccess: [.delete, .readAttributes],
                windowsShareMode: [.read, .write, .delete]
            )
        )
    }


    @Test(arguments: SourceKind.allCases)
    func `Rename to a free name moves the item`(kind: SourceKind) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try srcHandle.rename(to: dst, replace: false)
        try srcHandle.close()

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .unchanged)
        try expectation.updatePolicies(["": .movedItem])
        try Support.expectTree(at: dst, matches: expectation)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    @Test(arguments: SourceKind.allCases, TargetKind.allCases)
    func `Without replace an existing destination fails and changes nothing`(
        sourceKind: SourceKind,
        targetKind: TargetKind
    ) throws {

        let src = try makeSource(sourceKind)
        let dst = try makeExistingTarget(targetKind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try srcHandle.rename(to: dst, replace: false)
        }
        try srcHandle.close()

        #expect(error?.kind == .alreadyExists)
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(at: workspace.path("container"), matches: containerSnapshot, using: .unchanged)

    }


    @Test
    func `A file replaces a file`() throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(.file)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try srcHandle.rename(to: dst, replace: true)
        try srcHandle.close()

        try Support.expectItem(at: dst, matches: srcSnapshot, using: replacedItemPolicy)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    // `FileRenameInfo` refuses to replace a directory-attributed entry, so the link entry is
    // deleted first; the directory it points to is never touched.
    @Test(arguments: [.directorySymlink, .junction] as [TargetKind])
    func `A file replaces a directory link and leaves its target intact`(kind: TargetKind) throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(kind)
        let linkTarget = workspace.path("link-target")
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let linkTargetSnapshot = try Support.TreeSnapshot.capture(at: linkTarget)

        let srcHandle = try openSource(at: src)
        try srcHandle.rename(to: dst, replace: true)
        try srcHandle.close()

        try Support.expectItem(at: dst, matches: srcSnapshot, using: replacedItemPolicy)
        try Support.expectItemNotExistNoFollow(at: src)
        try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)

    }


    @Test(arguments: [.emptyDirectory, .nonEmptyDirectory] as [TargetKind])
    func `A file onto a directory reports the ambiguous kind`(kind: TargetKind) throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(kind)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try srcHandle.rename(to: dst, replace: true)
        }
        try srcHandle.close()

        #expect(error?.kind == .windows.permissionDeniedOrIsADirectory)
        try Support.expectItem(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(at: workspace.path("container"), matches: containerSnapshot, using: .unchanged)

    }


    @Test
    func `A directory replaces an empty directory`() throws {

        let src = try makeSource(.directory)
        let dst = try makeExistingTarget(.emptyDirectory)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try srcHandle.rename(to: dst, replace: true)
        try srcHandle.close()

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .unchanged)
        try expectation.updatePolicies(["": replacedItemPolicy])
        try Support.expectTree(at: dst, matches: expectation)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    @Test
    func `A directory onto a non-empty directory fails and does not merge`() throws {

        let src = try makeSource(.directory)
        let dst = try makeExistingTarget(.nonEmptyDirectory)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try srcHandle.rename(to: dst, replace: true)
        }
        try srcHandle.close()

        #expect(error?.kind == .notEmptyDirectory)
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(at: workspace.path("container"), matches: containerSnapshot, using: .unchanged)

    }


    // Only an empty directory is deleted for a directory source; a link entry is not replaced.
    @Test(arguments: [.file, .directorySymlink, .junction] as [TargetKind])
    func `A directory onto a non-directory fails`(kind: TargetKind) throws {

        let src = try makeSource(.directory)
        let dst = try makeExistingTarget(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try srcHandle.rename(to: dst, replace: true)
        }
        try srcHandle.close()

        #expect(error?.kind == .notADirectory)
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(at: workspace.path("container"), matches: containerSnapshot, using: .unchanged)

    }


    @Test(arguments: SourceKind.allCases)
    func `Renaming onto its own path changes nothing`(kind: SourceKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try srcHandle.rename(to: src, replace: true)
        try srcHandle.close()

        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)

    }

}

#endif
