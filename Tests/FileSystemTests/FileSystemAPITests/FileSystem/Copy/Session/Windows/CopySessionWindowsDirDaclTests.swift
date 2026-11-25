#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of the DACLs of the directories on the stack of a Windows copy session: an existing directory
    /// gets an entry widening its DACL while the copy is in it only when its DACL refuses the copy what it needs, and
    /// gets its DACL back, and a directory created with the placeholder gets its final DACL when the copy is
    /// cancelled.
    @Suite("Session directory DACL")
    struct CopySessionWindowsDirDaclTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        // The fixtures that add one entry keep the current user's full control from what the directory inherits,
        // which then does not depend on where the workspace is.
        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionWindowsDirDaclTests {

    /// Makes the source of the merges, `file.txt` and `sub/nested.txt`.
    private func makeSourceTree(sourceLocation: SourceLocation = #_sourceLocation) throws -> FilePath {
        try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ],
            sourceLocation: sourceLocation
        )
    }


    /// The DACL of the item at `path` with its protection and auto-inheritance.
    private func permissions(
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.ItemMetadata.Security.Permissions {
        try Support.ItemMetadata.captureSecurity(at: path, sourceLocation: sourceLocation).permissions
    }


    /// Asserts that `widened` is `original` with one more entry put first: an allow entry for the current user
    /// without inheritance flags. Its mask is left out, as the system may store the generic right the copy asks for
    /// mapped.
    private func expectWidened(
        _ widened: Support.WindowsAclSnapshot,
        comparedTo original: Support.WindowsAclSnapshot,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let user = try Support.currentUserIdentity(sourceLocation: sourceLocation).rawId
        let userSid = user.withUnsafePSid { sidPointer in
            Array(UnsafeRawBufferPointer(start: sidPointer, count: Int(GetLengthSid(sidPointer))))
        }
        #expect(widened.state == original.state, sourceLocation: sourceLocation)
        #expect(widened.revision == original.revision, sourceLocation: sourceLocation)
        #expect(Array(widened.aces.dropFirst()) == original.aces, sourceLocation: sourceLocation)
        let entry = try #require(widened.aces.first, sourceLocation: sourceLocation)
        #expect(entry.type == BYTE(ACCESS_ALLOWED_ACE_TYPE), sourceLocation: sourceLocation)
        #expect(entry.flags == 0, sourceLocation: sourceLocation)
        // The SID follows the header and the mask.
        #expect(Array(entry.bytes.dropFirst(8)) == userSid, sourceLocation: sourceLocation)
    }

}



// MARK: - Existing directories

extension FileSystemAPITests.CopyTests.CopySessionWindowsDirDaclTests {

    // `.skip` needs neither FILE_DELETE_CHILD nor FILE_WRITE_ATTRIBUTES, which are all that `modifyOnly` and `denyWA`
    // refuse. Authz skips the deny object entry of `objDenySelf` and may misjudge the callback entry, so the copy has
    // the kernel judge those DACLs before widening; the entry of `objDenyInheritOnly` applies only to what is created
    // in the directory.
    @Test(arguments: [
        (.modifyOnly, .overwrite, true),
        (.modifyOnly, .skip, false),
        (.denyWA, .overwrite, true),
        (.denyWA, .skip, false),
        (.objDenySelf, .overwrite, true),
        (.callbackAllowSelf, .overwrite, false),
        (.objDenyInheritOnly, .overwrite, false),
        (.readOnly, .skip, true),
    ] as [(CopyTests.ExistingDirectoryDaclFixture, FileOperationOptions.CopyTargetExistOption, Bool)])
    func `Entering an existing directory widens its DACL only when the copy needs more than it grants`(
        fixture: CopyTests.ExistingDirectoryDaclFixture,
        existingTarget: FileOperationOptions.CopyTargetExistOption,
        widened: Bool
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: dst.appending("sub"))
        }
        try CopyTests.installExistingDirectoryDaclFixture(fixture, at: dst)
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: existingTarget),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The first step enters the root.
        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false))
        let enteredDacl = try Support.captureWindowsSecuritySnapshot(at: dst, querying: .dacl).dacl
        if widened {
            try expectWidened(enteredDacl, comparedTo: dstSecurity.dacl)
        } else {
            Support.expectWindowsAcl(enteredDacl, matches: dstSecurity.dacl)
        }
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.errorCollector.errors.value == nil)
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)

    }


    // The counterpart of a directory whose DACL cannot be widened, which is reported for its extended attributes
    // (Metadata/Windows/ExtendedAttributeCopyTests).
    @Test
    func `Entering an existing directory that denies FILE_WRITE_EA widens its DACL to write the extended attributes of the source and puts it back`() throws {

        let src = try makeSourceTree()
        try Support.writeWindowsExtendedAttributes(["ALPHA": Data("value".utf8)], at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: dst.appending("sub"))
        }
        try CopyTests.installExistingDirectoryDaclFixture(.denyWEA, at: dst)
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The first step enters the root.
        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false))
        try expectWidened(
            try Support.captureWindowsSecuritySnapshot(at: dst, querying: .dacl).dacl,
            comparedTo: dstSecurity.dacl
        )
        try CopyTests.stepToCompletion(&handler)

        #expect(handler.errorCollector.errors.value == nil)
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == ["ALPHA": Data("value".utf8)])
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)

    }


    // Before widening, the copy opens the directory with what it needs whenever Authz finds that access insufficient
    // or may misjudge the DACL, as with these two fixtures. On a local volume the kernel checks the access before the
    // sharing: the open fails with a sharing violation when the DACL grants the access, which the copy takes for
    // access it has, and is denied otherwise.
    @Test(arguments: [
        (.callbackAllowSelf, false),
        (.plainDenySelf, true),
    ] as [(CopyTests.ExistingDirectoryDaclFixture, Bool)])
    func `An existing directory another handle holds without FILE_SHARE_WRITE is widened only when its DACL denies the copy`(
        fixture: CopyTests.ExistingDirectoryDaclFixture,
        widened: Bool
    ) throws {

        let src = try workspace.makeFixture(at: "src", ["sub": [:]])
        let dst = try workspace.makeDirectory(at: "dst")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: dst.appending("sub"))
        }
        try CopyTests.installExistingDirectoryDaclFixture(fixture, at: dst)
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)
        let holder = try CopyTests.holdWindowsItem(
            at: dst,
            access: DWORD(FILE_LIST_DIRECTORY),
            share: DWORD(FILE_SHARE_READ | FILE_SHARE_DELETE)
        )
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: .overwrite),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // The first step enters the root.
        #expect(handler.copyStep() == .paused)
        #expect(CopyTests.sessionState(of: handler) == .copying(hasDirectory: true, hasItem: false))
        let enteredDacl = try Support.captureWindowsSecuritySnapshot(at: dst, querying: .dacl).dacl
        if widened {
            try expectWidened(enteredDacl, comparedTo: dstSecurity.dacl)
        } else {
            Support.expectWindowsAcl(enteredDacl, matches: dstSecurity.dacl)
        }
        try CopyTests.stepToCompletion(&handler)
        holder.release()

        #expect(handler.errorCollector.errors.value == nil)
        try Support.expectItemExistNoFollow(at: dst.appending("sub"))
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)

    }

}



// MARK: - Placeholder-created directories

extension FileSystemAPITests.CopyTests.CopySessionWindowsDirDaclTests {

    // An explicit entry on a source directory makes the copy create its copy with the placeholder and write the final
    // DACL at its commit. The nested case has two such directories on the stack, the file being in `sub`.
    @Test(arguments: [false, true])
    func `Cancelling with a placeholder-created directory on the stack gives it the DACL a completed copy gives it`(
        nested: Bool
    ) throws {

        let src = try workspace.makeDirectory(at: "src")
        try Support.addWindowsDaclEntry(
            .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
            at: src
        )
        var placeholderDirectories = [""] as [FilePath]
        if nested {
            let sub = try workspace.makeDirectory(at: "src/sub")
            try Support.addWindowsDaclEntry(
                .init(permission: .init(rawValue: FILE_GENERIC_READ), trustee: .everyone),
                at: sub
            )
            placeholderDirectories.append("sub")
        }
        try workspace.makeFile(
            at: src.pushing(placeholderDirectories.last!).appending("file.txt"),
            contents: "contents"
        )
        let completed = workspace.path("completed")
        try fileSystem.copyItem(at: src, to: completed)
        let dst = workspace.path("dst")
        let token = CancellationToken()
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: token,
            errorStrategy: .collectAndReturn
        )

        // The file registration, with every directory above it on the stack and not yet committed.
        try CopyTests.step(&handler) {
            CopyTests.sessionState(of: $0) == .copying(hasDirectory: true, hasItem: true)
        }
        for directory in placeholderDirectories {
            try #require(
                try permissions(of: dst.pushing(directory)) != permissions(of: completed.pushing(directory)),
                "\(directory)"
            )
        }
        token.cancel()
        #expect(handler.copyStep() == .completed)
        #expect(CopyTests.sessionState(of: handler) == .ended(cancelled: true))
        #expect(handler.errorCollector.errors.value == nil)
        for directory in placeholderDirectories {
            #expect(
                try permissions(of: dst.pushing(directory)) == permissions(of: completed.pushing(directory)),
                "\(directory)"
            )
        }

    }

}

#endif
