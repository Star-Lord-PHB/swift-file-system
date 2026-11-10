#if !canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// The owner, group and mode of the items of a copy between its steps. Until its metadata is written, a new item
    /// has no bits beyond the mode it is created with, and an existing directory keeps its own. A directory left by a
    /// cancellation, or that cannot be opened at its commit, is written by path.
    @Suite("Session permissions and ownership")
    struct CopySessionPermissionAndOwnershipTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests
        typealias Times = FileSystemTestSupport.ItemMetadata.Times

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionPermissionAndOwnershipTests {

    private func permissions(of path: FilePath) throws -> FilePermissions {
        try Support.ItemMetadata.captureSecurity(at: path).permissions
    }


    /// Gives the item at `path` the mode `permissions` and requires it to read back: the kernel may drop a set-group-ID
    /// bit the process may not set and still succeed.
    private func setPermissions(
        _ permissions: FilePermissions,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try #require(path.withPlatformString { chmod($0, permissions.rawValue) } == 0, sourceLocation: sourceLocation)
        try #require(try self.permissions(of: path) == permissions, sourceLocation: sourceLocation)
    }


    /// Gives the item at `path` the group `group`, keeping its owner. On Darwin this clears the set-ID bits of a
    /// directory, so it goes before the mode.
    private func setGroup(
        _ group: PlatformIdentity,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try #require(path.withPlatformString { lchown($0, .max, group.rawId) } == 0, sourceLocation: sourceLocation)
    }


    // The creation mode before the umask, which can only take bits away: the owner bits of the source with the
    // ownership as well, the permission bits of the source with the permissions alone, the default without them.
    @Test(arguments: [
        (.all, .init(rawValue: 0o700)),
        (.default, .init(rawValue: 0o777)),
        ([.ownership], .init(rawValue: 0o644)),
    ] as [(FileOperationOptions.MetadataCopyOptions, FilePermissions)])
    func `A temp file has no bits beyond its creation mode until its metadata is copied`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions,
        creationPermissions: FilePermissions
    ) throws {

        // One byte more than a content step copies, so the copy is still in its content after the first block.
        let src = try workspace.makeLargeFile(at: "src.bin", byteCount: CopyTests.contentCopyChunkSize + 1)
        try setPermissions(.init(rawValue: 0o6777), at: src)
        let container = try workspace.makeDirectory(at: "container")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: container.appending("dst.bin"),
            options: .init(metadataCopyOptions: metadataCopyOptions),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The registration stages the copy beside the target, and the next step fills its first block.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: false, hasItem: true)
        }
        try #require(handler.copyStep() == .paused)
        let entries = try FileManager.default.contentsOfDirectory(atPath: container.string)
        try #require(entries.count == 1)
        #expect(try permissions(of: container.appending(entries[0])).isSubset(of: creationPermissions))

    }


    // The mode of the mkdir before the umask: the owner bits alone with the ownership as well, the permission bits of
    // the source and the owner bits with the permissions alone, the default without them.
    @Test(arguments: [
        (.all, .init(rawValue: 0o700)),
        (.default, .init(rawValue: 0o775)),
        ([.ownership], .init(rawValue: 0o755)),
    ] as [(FileOperationOptions.MetadataCopyOptions, FilePermissions)])
    func `A new directory has no bits beyond its creation mode while its entries are copied`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions,
        creationPermissions: FilePermissions
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        try setPermissions(.init(rawValue: 0o2775), at: src)
        let dst = workspace.path("dst")
        // The kernel may also give a new directory the set-group-ID bit of its parent
        let inheritedBits = try CopyTests.inheritedSetGIDBit(in: workspace.root)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: metadataCopyOptions),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The directory is on the stack while the staged copy of its file is in it.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        #expect(try permissions(of: dst).isSubset(of: creationPermissions.union(inheritedBits)))

    }


    @Test
    func `A merged directory keeps its own mode while its entries are copied`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        try setPermissions(.init(rawValue: 0o700), at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        let existingPermissions = FilePermissions(rawValue: 0o755)
        try setPermissions(existingPermissions, at: dst)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: .all),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The directory is on the stack while the staged copy of its file is in it.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        #expect(try permissions(of: dst) == existingPermissions)

    }


    // On Darwin a chown after the mode would clear the set-group-ID bit of the directory.
    @Test
    func `Cancelling with a new directory on the stack gives it its group and then its mode`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        // The copy is made beside the source, so it starts with the group the source has now.
        let group = try Support.requireReplacementGroup(
            excluding: try Support.ItemMetadata.captureSecurity(at: src).group.rawId
        )
        try setGroup(group, at: src)
        let srcPermissions = FilePermissions(rawValue: 0o2775)
        try setPermissions(srcPermissions, at: src)
        let dst = workspace.path("dst")
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: .all),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.group == group)
        #expect(dstSecurity.permissions == srcPermissions)

    }


    @Test
    func `Cancelling over a merged read-only directory without permissions takes back only the added owner bits`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        let dstGroup = try Support.ItemMetadata.captureSecurity(at: dst).group
        // The group the directory would get if the ownership were written.
        try setGroup(try Support.requireReplacementGroup(excluding: dstGroup.rawId), at: src)
        let existingPermissions = FilePermissions(rawValue: 0o555)
        defer { _ = dst.withPlatformString { chmod($0, 0o755) } }
        try setPermissions(existingPermissions, at: dst)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: [.ownership]),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The staged copy of the file is in the directory, which got the owner write bit for it.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        try #require(try permissions(of: dst).contains(.ownerWrite))
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.permissions == existingPermissions)
        #expect(dstSecurity.group == dstGroup)

    }


    // Nothing has touched the directory yet, so a chmod or chown is all that could move its status change time. A
    // coarse clock may hide such a write, but never make one up.
    @Test(
        arguments: [[.permissions], [.permissions, .ownership], [.ownership]] as [FileOperationOptions.MetadataCopyOptions]
    )
    func `Cancelling over a merged directory with the ownership and mode of its source writes nothing`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let src = try workspace.makeDirectory(at: "src")
        let dst = try workspace.makeDirectory(at: "dst")
        // With a set-group-ID bit, the mode to write depends on whose set-ID bits it takes.
        let mode = FilePermissions(rawValue: 0o2775)
        try setPermissions(mode, at: src)
        try setPermissions(mode, at: dst)
        // Made side by side, so they have the same owner and group.
        let srcOwnership = try Support.ItemMetadata.captureSecurity(at: src).ownership
        try #require(try Support.ItemMetadata.captureSecurity(at: dst).ownership == srcOwnership)
        let dstTimes = try Times.capture(at: dst)
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: metadataCopyOptions),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The directory has been entered, and no entry copied into it.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: false)
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(try Times.capture(at: dst).statusChange == dstTimes.statusChange)

    }


    // With the permissions, the commit goes on by path, the owner and group included. Without them, only the owner
    // bits added on entry are taken back, and none were: the directory was made with them.
    @Test(arguments: [.all, [.ownership]] as [FileOperationOptions.MetadataCopyOptions])
    func `A directory that cannot be opened at its commit is reported once and gets the group and mode of its source only when permissions are copied`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions
    ) throws {

        try Support.requirePermissionChecksEnforced()
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src contents")
            ]
        )
        // The copy is made beside the source, so it starts with the group the source has now.
        let group = try Support.requireReplacementGroup(
            excluding: try Support.ItemMetadata.captureSecurity(at: src).group.rawId
        )
        try setGroup(group, at: src)
        let srcPermissions = FilePermissions(rawValue: 0o2775)
        try setPermissions(srcPermissions, at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: metadataCopyOptions),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The staged copy of the file is in the directory. Without the read bit the directory cannot be opened, and
        // the file can still be renamed into it.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        let unreadablePermissions = FilePermissions(rawValue: 0o300)
        defer { _ = dst.withPlatformString { chmod($0, 0o755) } }
        try setPermissions(unreadablePermissions, at: dst)
        let dstGroup = try Support.ItemMetadata.captureSecurity(at: dst).group
        try CopyTests.stepToCompletion(&handler)

        let report = handler.reportResult().makeItemErrorReport()
        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyMetadata, .permissionDenied)])
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        if metadataCopyOptions.contains(.permissions) {
            #expect(dstSecurity.group == group)
            #expect(dstSecurity.permissions == srcPermissions)
        } else {
            #expect(dstSecurity.group == dstGroup)
            #expect(dstSecurity.permissions == unreadablePermissions)
        }

    }

}

#endif
