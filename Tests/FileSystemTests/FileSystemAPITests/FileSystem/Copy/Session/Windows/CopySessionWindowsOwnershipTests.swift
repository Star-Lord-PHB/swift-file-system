#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of the Windows copy session for the owner and group of a new directory, which its commit
    /// writes after its entries and its named streams, through the handle that created the directory: a cancellation
    /// or an abort before then leaves the directory the identity it was created with, and a DACL denying
    /// `WRITE_OWNER` installed after its creation does not keep the commit from writing them.
    @Suite("Session ownership")
    struct CopySessionWindowsOwnershipTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        // Writing a group through a new open takes WRITE_OWNER, which only the DACL gives: the workspace grants it to
        // the current user rather than relying on what it inherits where it is.
        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionWindowsOwnershipTests {

    private func security(
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.ItemMetadata.Security {
        try Support.ItemMetadata.captureSecurity(at: path, sourceLocation: sourceLocation)
    }


    /// Moves the item at `path` to another group of the process than the one it has, and requires it to read back.
    private func moveToAnotherGroup(_ path: FilePath, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let group = try Support.requireReplacementGroup(
            excluding: security(of: path, sourceLocation: sourceLocation).group.rawId,
            sourceLocation: sourceLocation
        )
        try fileSystem.setOwner(forItemAt: path, owner: nil, group: group, followSymlink: false)
        try #require(try security(of: path, sourceLocation: sourceLocation).group == group, sourceLocation: sourceLocation)
    }


    /// Installs on the directory at `path` a protected DACL that denies everyone `access` on the directory itself and
    /// allows everything else, requiring that it takes.
    private func denyEveryone(
        _ access: WindowsAccessMask,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let dacl = WindowsRawAcl(entries: [
            .init(permission: access, accessMode: .denyAccess, trustee: .everyone),
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ])
        try Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: false, sourceLocation: sourceLocation)
        try Support.requireAccessDenied(access, at: path, followSymlink: false, sourceLocation: sourceLocation)
    }

}



extension FileSystemAPITests.CopyTests.CopySessionWindowsOwnershipTests {

    @Test(arguments: [[.ownership], .all] as [FileOperationOptions.MetadataCopyOptions])
    func `Cancelling with a new directory on the stack leaves it its default group`(
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "a.txt": .file(contents: "a contents"),
                "b.txt": .file(contents: "b contents"),
            ]
        )
        if metadata == .all {
            // An explicit entry makes the copy create the directory with the placeholder
            try Support.addWindowsDaclEntry(
                .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
                at: src
            )
        }
        try moveToAnotherGroup(src)
        let defaultGroup = try CopyTests.defaultIdentity(in: workspace.root).group
        let dst = workspace.path("dst")
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: metadata),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The root directory, then the registration of its first file
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)

        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try security(of: dst).group == defaultGroup)

    }


    @Test
    func `Cancelling while the named streams of a new directory are copied leaves it its default group`() throws {

        let streamContents = Support.Workspace.largeFileBlock(index: 0, length: CopyTests.contentCopyChunkSize)
            + Support.Workspace.largeFileBlock(index: 1, length: 1)
        let src = try workspace.makeDirectory(at: "src")
        try Support.writeWindowsAlternateDataStream("data", contents: streamContents, at: src)
        try moveToAnotherGroup(src)
        let defaultGroup = try CopyTests.defaultIdentity(in: workspace.root).group
        let dst = workspace.path("dst")
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: .all),
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The first step creates the directory, a later one the first block of its stream
        #expect(handler.copyStep() == .paused)
        try CopyTests.step(&handler) { _ in
            try Support.captureWindowsAlternateDataStreamSizes(at: dst)["data"] != nil
        }
        #expect(handler.copyStep() == .paused)
        #expect(
            try Support.captureWindowsAlternateDataStreamSizes(at: dst)["data"]
                == Int64(CopyTests.contentCopyChunkSize)
        )
        token.cancel()
        #expect(handler.copyStep() == .completed)

        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        #expect(try security(of: dst).group == defaultGroup)

    }


    @Test
    func `A new directory denied WRITE_OWNER after its creation takes the group of its source without a report`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try moveToAnotherGroup(src)
        let group = try security(of: src).group
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: .all),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The first step creates the directory. The DACL installed then denies WRITE_OWNER to any new open of it, not
        // to the handle that created it, through which the commit writes
        #expect(handler.copyStep() == .paused)
        try denyEveryone(.writeOwner, at: dst)
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.errorCollector.errors.value == nil)
        #expect(try security(of: dst).group == group)

    }


    @Test
    func `An abort at the named stream of a new directory leaves it its default group`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try Support.writeWindowsAlternateDataStream("data", contents: Data("stream contents".utf8), at: src)
        try moveToAnotherGroup(src)
        let defaultGroup = try CopyTests.defaultIdentity(in: workspace.root).group
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(metadataCopyOptions: .all),
            cancellationToken: .init(),
            errorStrategy: .abortOnError
        )

        // The commit copies the named streams before the owner and group. Creating a stream is a new open of the
        // directory, denied FILE_WRITE_DATA once the first step has created it
        #expect(handler.copyStep() == .paused)
        try denyEveryone(.writeData, at: dst)
        try CopyTests.stepToCompletion(&handler)

        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: false))
        let itemErrors = handler.errorCollector.errors.value
        #expect(itemErrors?.count == 1)
        #expect(itemErrors?.first.operation == .copyAlternateDataStreams)
        #expect(itemErrors?.first.kind == .permissionDenied)
        #expect(try security(of: dst).group == defaultGroup)

    }

}

#endif
