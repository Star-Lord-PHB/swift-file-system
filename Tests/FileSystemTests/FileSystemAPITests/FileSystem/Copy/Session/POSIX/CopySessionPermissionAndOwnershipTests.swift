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
    /// cancellation, or made unreadable while its entries are copied, is still written through the descriptor the copy
    /// holds to it.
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


    // Darwin and BSD commit a directory through the descriptor they opened for it before its entries, so all the
    // options are written there. Linux commits through a descriptor it opens for reading from its `O_PATH` one,
    // which an unreadable directory grants only to a process that bypasses permission checks; the inode flags need
    // such a descriptor, so the options there leave the attributes out.
    #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
    static let unreadableDirectoryCopyOptions = [.all, [.ownership]] as [FileOperationOptions.MetadataCopyOptions]
    #else
    static let unreadableDirectoryCopyOptions = [
        [.ownership, .permissions, .timestamps],
        [.ownership],
    ] as [FileOperationOptions.MetadataCopyOptions]
    #endif


    @Test(arguments: unreadableDirectoryCopyOptions)
    func `A new directory made unreadable while its entries are copied gets the group of its source, and its mode only when permissions are copied, without a report`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions
    ) throws {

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
        #if canImport(Darwin)
        // With all the options the source also has a flag and an extended attribute, so that the commit has them to
        // write: it writes the flags only when they differ from those of the copy.
        let attributeName = "com.example.session"
        let attributeValue = Array("src value".utf8)
        if metadataCopyOptions == .all {
            try #require(
                src.withPlatformString {
                    setxattr($0, attributeName, attributeValue, attributeValue.count, 0, XATTR_NOFOLLOW)
                } == 0
            )
            try #require(src.withPlatformString { lchflags($0, UInt32(UF_HIDDEN)) } == 0)
        }
        #endif
        let srcModification = try Times.capture(at: src).modification
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: metadataCopyOptions),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The staged copy of the file is in the directory. Without the read bit the directory can no longer be opened
        // for reading, and the file can still be renamed into it.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        let unreadablePermissions = FilePermissions(rawValue: 0o300)
        defer { _ = dst.withPlatformString { chmod($0, 0o755) } }
        try setPermissions(unreadablePermissions, at: dst)
        try CopyTests.stepToCompletion(&handler)

        let report = handler.reportResult().makeItemErrorReport()
        #expect(report == nil)
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.group == group)
        if metadataCopyOptions.contains(.permissions) {
            #expect(dstSecurity.permissions == srcPermissions)
        } else {
            #expect(dstSecurity.permissions == unreadablePermissions)
        }
        if metadataCopyOptions.contains(.timestamps) {
            #expect(try Times.capture(at: dst).modification == srcModification)
        }
        #if canImport(Darwin)
        if metadataCopyOptions == .all {
            #expect(try Support.ItemMetadata.captureAttributes(at: dst).values == .darwin(.isHidden))
            let capacity = 64
            var value = [UInt8](repeating: 0, count: capacity)
            let length = dst.withPlatformString {
                getxattr($0, attributeName, &value, capacity, 0, XATTR_NOFOLLOW)
            }
            #expect(Array(value.prefix(max(length, 0))) == attributeValue)
        }
        #endif

    }

}

#endif
