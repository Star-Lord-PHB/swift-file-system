#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// `posixSemanticRename(to:relativeTo:replace:)`, the `FileRenameInfoEx` rename with
    /// `FILE_RENAME_FLAG_POSIX_SEMANTICS` that moves and the copy take on volumes with POSIX rename
    /// semantics, such as the NTFS test volume. Every case runs with the destination given by its path,
    /// as moves give it, and as a name relative to a handle of its parent, as the copy gives it when it
    /// renames a temporary item into place. The parent handle carries only FILE_READ_ATTRIBUTES and
    /// SYNCHRONIZE, so the relative rename takes no right from it. Renaming onto the item's own path
    /// without replacing is left out: build 26100 reports the name as existing, while the Windows
    /// Server 2022 kernel the CI container runs succeeds and changes nothing.
    @Suite("Rename with POSIX semantics")
    struct PosixRenameTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.PosixRenameTests {

    enum SourceKind: String, CaseIterable {
        case file
        case directory
    }


    enum TargetKind: String, CaseIterable {
        case file
        case directorySymlink
        case danglingDirectorySymlink
        case junction
        case emptyDirectory
        case nonEmptyDirectory
    }


    /// How the rename receives its destination.
    enum Destination: String, CaseIterable {
        case path
        case relativeToParent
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
    /// one file. The dangling link is a directory symbolic link whose target directory is gone.
    private func makeExistingTarget(_ kind: TargetKind) throws -> FilePath {
        try workspace.makeDirectory(at: "container")
        let dst = workspace.path("container/dst")
        switch kind {
            case .file:
                try workspace.makeFile(at: "container/dst", contents: "existing contents")
            case .directorySymlink:
                try workspace.makeSymlink(at: "container/dst", pointingTo: makeLinkTarget())
            case .danglingDirectorySymlink:
                let target = try workspace.makeDirectory(at: "gone-target")
                try workspace.makeSymlink(at: "container/dst", pointingTo: target)
                try FileManager.default.removeItem(atPath: target.string)
            case .junction:
                try workspace.makeJunction(at: dst, pointingTo: makeLinkTarget())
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


    /// Renames the item open as `srcHandle` to `dst`, given as `destination` says: by its path, or as
    /// its last component relative to a handle of its parent that carries attribute access alone.
    private func rename(
        _ srcHandle: borrowing UnsafeSystemHandle,
        to dst: FilePath,
        replace: Bool,
        through destination: Destination
    ) throws(LowLevelError) {
        switch destination {
            case .path:
                try srcHandle.posixSemanticRename(to: dst, replace: replace)
            case .relativeToParent:
                let parent = try UnsafeSystemHandle.open(
                    at: dst.removingLastComponent(),
                    openOptions: .init(
                        access: .none,
                        creation: .never,
                        platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                        windowsExtraAccess: [.readAttributes]
                    )
                )
                // The parent handle closes on its way out of scope: once it lent its unowned view, it
                // cannot be consumed by an explicit close.
                try srcHandle.posixSemanticRename(
                    to: FilePath(root: nil, [dst.lastComponent!]),
                    relativeTo: parent.unownedHandle(),
                    replace: replace
                )
        }
    }


    @Test(arguments: SourceKind.allCases, Destination.allCases)
    func `Rename to a free name moves the item`(kind: SourceKind, destination: Destination) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try rename(srcHandle, to: dst, replace: false, through: destination)
        try srcHandle.close()

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .unchanged)
        try expectation.updatePolicies(["": .movedItem])
        try Support.expectTree(at: dst, matches: expectation)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    @Test(arguments: [
        (.file, .file, .path), (.file, .file, .relativeToParent),
        (.file, .directorySymlink, .path), (.file, .directorySymlink, .relativeToParent),
        (.file, .junction, .path), (.file, .junction, .relativeToParent),
        (.file, .emptyDirectory, .path), (.file, .emptyDirectory, .relativeToParent),
        (.file, .nonEmptyDirectory, .path), (.file, .nonEmptyDirectory, .relativeToParent),
        (.directory, .file, .path), (.directory, .file, .relativeToParent),
        (.directory, .directorySymlink, .path), (.directory, .directorySymlink, .relativeToParent),
        (.directory, .junction, .path), (.directory, .junction, .relativeToParent),
        (.directory, .emptyDirectory, .path), (.directory, .emptyDirectory, .relativeToParent),
        (.directory, .nonEmptyDirectory, .path), (.directory, .nonEmptyDirectory, .relativeToParent),
    ] as [(SourceKind, TargetKind, Destination)])
    func `Without replace an existing destination reports it exists and changes nothing`(
        sourceKind: SourceKind,
        targetKind: TargetKind,
        destination: Destination
    ) throws {

        let src = try makeSource(sourceKind)
        let dst = try makeExistingTarget(targetKind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try rename(srcHandle, to: dst, replace: false, through: destination)
        }
        try srcHandle.close()

        #expect(error?.kind == .alreadyExists)
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(
            at: workspace.path("container"),
            matches: containerSnapshot,
            using: .unchanged
        )

    }


    @Test(arguments: Destination.allCases)
    func `A file replaces a file`(destination: Destination) throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(.file)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try rename(srcHandle, to: dst, replace: true, through: destination)
        try srcHandle.close()

        try Support.expectItem(at: dst, matches: srcSnapshot, using: replacedItemPolicy)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    // The link entry itself goes, in the same call; the directory it points to is never touched.
    @Test(arguments: [.directorySymlink, .junction] as [TargetKind], Destination.allCases)
    func `A file replaces a directory link and leaves its target intact`(
        kind: TargetKind,
        destination: Destination
    ) throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(kind)
        let linkTarget = workspace.path("link-target")
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let linkTargetSnapshot = try Support.TreeSnapshot.capture(at: linkTarget)

        let srcHandle = try openSource(at: src)
        try rename(srcHandle, to: dst, replace: true, through: destination)
        try srcHandle.close()

        try Support.expectItem(at: dst, matches: srcSnapshot, using: replacedItemPolicy)
        try Support.expectItemNotExistNoFollow(at: src)
        try Support.expectTree(at: linkTarget, matches: linkTargetSnapshot, using: .unchanged)

    }


    @Test(arguments: Destination.allCases)
    func `A file replaces a dangling directory link`(destination: Destination) throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(.danglingDirectorySymlink)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try rename(srcHandle, to: dst, replace: true, through: destination)
        try srcHandle.close()

        try Support.expectItem(at: dst, matches: srcSnapshot, using: replacedItemPolicy)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    @Test(arguments: [.emptyDirectory, .nonEmptyDirectory] as [TargetKind], Destination.allCases)
    func `A file onto a directory reports the ambiguous kind`(
        kind: TargetKind,
        destination: Destination
    ) throws {

        let src = try makeSource(.file)
        let dst = try makeExistingTarget(kind)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try rename(srcHandle, to: dst, replace: true, through: destination)
        }
        try srcHandle.close()

        #expect(error?.kind == .windows.permissionDeniedOrIsADirectory)
        try Support.expectItem(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(
            at: workspace.path("container"),
            matches: containerSnapshot,
            using: .unchanged
        )

    }


    @Test(arguments: Destination.allCases)
    func `A directory replaces an empty directory`(destination: Destination) throws {

        let src = try makeSource(.directory)
        let dst = try makeExistingTarget(.emptyDirectory)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try rename(srcHandle, to: dst, replace: true, through: destination)
        try srcHandle.close()

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .unchanged)
        try expectation.updatePolicies(["": replacedItemPolicy])
        try Support.expectTree(at: dst, matches: expectation)
        try Support.expectItemNotExistNoFollow(at: src)

    }


    @Test(arguments: Destination.allCases)
    func `A directory onto a non-empty directory fails and does not merge`(
        destination: Destination
    ) throws {

        let src = try makeSource(.directory)
        let dst = try makeExistingTarget(.nonEmptyDirectory)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try rename(srcHandle, to: dst, replace: true, through: destination)
        }
        try srcHandle.close()

        #expect(error?.kind == .notEmptyDirectory)
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(
            at: workspace.path("container"),
            matches: containerSnapshot,
            using: .unchanged
        )

    }


    // A directory replaces only a directory; a directory link, dangling or not, is not one.
    @Test(
        arguments: [.file, .directorySymlink, .danglingDirectorySymlink, .junction] as [TargetKind],
                   Destination.allCases
    )
    func `A directory onto a non-directory fails`(kind: TargetKind, destination: Destination) throws {

        let src = try makeSource(.directory)
        let dst = try makeExistingTarget(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let containerSnapshot = try Support.TreeSnapshot.capture(at: workspace.path("container"))

        let srcHandle = try openSource(at: src)
        let error = #expect(throws: LowLevelError.self) {
            try rename(srcHandle, to: dst, replace: true, through: destination)
        }
        try srcHandle.close()

        #expect(error?.kind == .notADirectory)
        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)
        try Support.expectTree(
            at: workspace.path("container"),
            matches: containerSnapshot,
            using: .unchanged
        )

    }


    @Test(arguments: SourceKind.allCases, Destination.allCases)
    func `Renaming onto its own path with replace changes nothing`(
        kind: SourceKind,
        destination: Destination
    ) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let srcHandle = try openSource(at: src)
        try rename(srcHandle, to: src, replace: true, through: destination)
        try srcHandle.close()

        try Support.expectTree(at: src, matches: srcSnapshot, using: .unchanged)

    }

}

#endif
