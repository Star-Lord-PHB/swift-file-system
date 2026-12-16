#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// The owner and group the copy gives directories with ``FileOperationOptions/MetadataCopyOptions/ownership``:
    /// whole trees, new directories under a parent whose inheritable entries grant no `WRITE_OWNER` or no
    /// `READ_CONTROL`, a system directory whose owner may not be assigned, the existing directories of `.overwrite`
    /// and `.skip`, and an abort.
    @Suite("Windows directory ownership copy")
    struct DirOwnershipCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        // Writing an owner or group through a new open takes WRITE_OWNER, which only the DACL gives: the workspace
        // grants it to the current user rather than relying on what it inherits where it is.
        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



// NOTE: A new directory keeps the handle that creates it for its metadata, and the creation grants that handle the
// WRITE_OWNER it asks for whatever DACL the directory inherits, unless an OWNER RIGHTS entry in that DACL does not
// grant it: then the creation silently drops it. The cases that need it withheld install a parent whose inheritable
// entry grants OWNER RIGHTS Modify; those granting the current user Modify show that a new directory has WRITE_OWNER
// that no later open of it gets. Owners other than the default one come from `requireAssignableOwner`, which a plain
// user has none of.
extension FileSystemAPITests.CopyTests.DirOwnershipCopyTests {

    enum NewDirSource: String, CaseIterable {
        /// Only inherited entries: created naturally.
        case plain
        /// An explicit entry: `.all` creates the copy with the placeholder.
        case explicitEntry
        /// A named stream: the metadata is written at the deferred commit.
        case alternateDataStream
    }


    enum ExistingDir: String, CaseIterable {
        case unrestricted
        /// Everyone may only read it, so the copy relaxes its DACL to add entries and puts it back.
        case readOnly
        /// Unrestricted, and the source has a named stream: the metadata is written at the deferred commit.
        case unrestrictedWithSourceStream
    }


    private func security(
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.ItemMetadata.Security {
        try Support.ItemMetadata.captureSecurity(at: path, sourceLocation: sourceLocation)
    }


    /// Gives the item at `path` itself `owner` and `group`, leaving out what is `nil`, and requires them to read back.
    private func setOwnership(
        owner: PlatformIdentity? = nil,
        group: PlatformIdentity?,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try fileSystem.setOwner(forItemAt: path, owner: owner, group: group, followSymlink: false)
        let ownership = try security(of: path, sourceLocation: sourceLocation).ownership
        if let owner {
            try #require(ownership.owner == owner, sourceLocation: sourceLocation)
        }
        if let group {
            try #require(ownership.group == group, sourceLocation: sourceLocation)
        }
    }


    /// Moves the items at `paths` to one group of the process other than the one the first has, and returns it.
    private func moveToAnotherGroup(
        _ paths: FilePath...,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> PlatformIdentity {
        let group = try Support.requireReplacementGroup(
            excluding: security(of: paths[0], sourceLocation: sourceLocation).group.rawId,
            sourceLocation: sourceLocation
        )
        for path in paths {
            try setOwnership(group: group, at: path, sourceLocation: sourceLocation)
        }
        return group
    }


    /// Makes `parent` a directory whose new items inherit only an entry granting Modify to `trustee`, a SID in SDDL,
    /// and a probe directory in it, requiring that the probe cannot be opened for WRITE_OWNER. Restore the parent
    /// with `restoreEveryoneFullAccess(at:)`.
    private func makeParentWithoutWriteOwner(
        grantingModifyTo trustee: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (parent: FilePath, probe: FilePath) {
        let parent = try workspace.makeDirectory(at: "parent", sourceLocation: sourceLocation)
        try CopyTests.restrictNewItems(
            inDirectoryAt: parent,
            to: "(A;OICIIO;\(CopyTests.windowsModifyRights);;;\(trustee))",
            sourceLocation: sourceLocation
        )
        let probe = try workspace.makeDirectory(at: parent.appending("probe"), sourceLocation: sourceLocation)
        try Support.requireAccessDenied(.writeOwner, at: probe, followSymlink: false, sourceLocation: sourceLocation)
        return (parent, probe)
    }


    private func addExplicitEntry(at path: FilePath, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try Support.addWindowsDaclEntry(
            .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
            at: path,
            sourceLocation: sourceLocation
        )
    }


    /// Installs a protected DACL letting everyone only read and traverse the directory at `path` and the items later
    /// created in it. Its owner keeps the implicit right to change the DACL back.
    private func restrictToReading(at path: FilePath, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(fromSddl: "D:P(A;OICI;0x1200a9;;;WD)", sourceLocation: sourceLocation),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }

}



// MARK: - New directories

extension FileSystemAPITests.CopyTests.DirOwnershipCopyTests {

    @Test
    func `A tree takes the group of its source`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        _ = try moveToAnotherGroup(
            src,
            src.appending("file.txt"),
            src.appending("sub"),
            src.appending("sub/nested.txt")
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test(arguments: [
        ([.ownership], .plain),
        (.all, .explicitEntry),
        (.all, .alternateDataStream),
    ] as [(FileOperationOptions.MetadataCopyOptions, NewDirSource)])
    func `A new directory takes the owner and group of its source`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        source: NewDirSource
    ) throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let src = try workspace.makeDirectory(at: "src")
        let file = try workspace.makeFile(at: src.appending("file.txt"), contents: "contents")
        switch source {
            case .plain: break
            case .explicitEntry: try addExplicitEntry(at: src)
            case .alternateDataStream: try Support.writeWindowsAlternateDataStream("stream", contents: Data([1, 2, 3]), at: src)
        }
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(owner: owner, group: group, at: src)
        try setOwnership(owner: owner, group: group, at: file)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: metadata))

        for copy in [dst, dst.appending("file.txt")] {
            let ownership = try security(of: copy).ownership
            #expect(ownership.owner == owner, "\(copy)")
            #expect(ownership.group == group, "\(copy)")
        }
        if source == .alternateDataStream {
            #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == ["stream": Data([1, 2, 3])])
        }

    }


    @Test(arguments: [
        ([.ownership], .plain),
        (.all, .explicitEntry),
        (.all, .alternateDataStream),
    ] as [(FileOperationOptions.MetadataCopyOptions, NewDirSource)])
    func `A new directory takes the group of its source under a parent whose inheritable entry grants only Modify`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        source: NewDirSource
    ) throws {

        let user = try Support.currentUserIdentity().rawId.string
        let (parent, _) = try makeParentWithoutWriteOwner(grantingModifyTo: user)
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let src = try workspace.makeDirectory(at: "src")
        let file = try workspace.makeFile(at: src.appending("file.txt"), contents: "contents")
        switch source {
            case .plain: break
            case .explicitEntry: try addExplicitEntry(at: src)
            case .alternateDataStream: try Support.writeWindowsAlternateDataStream("stream", contents: Data([1, 2, 3]), at: src)
        }
        let group = try moveToAnotherGroup(src, file)
        let dst = parent.appending("dst")

        // No OWNER RIGHTS entry withholds WRITE_OWNER from the handles that create the directory and the file, whatever
        // else their DACL grants
        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        for copy in [dst, dst.appending("file.txt")] {
            #expect(try security(of: copy).group == group, "\(copy)")
        }
        if source == .alternateDataStream {
            #expect(try Support.captureWindowsAlternateDataStreams(at: dst) == ["stream": Data([1, 2, 3])])
        }

    }


    @Test
    func `A new directory whose source has the default owner and group is copied without a report under a parent granting no WRITE_OWNER`() throws {

        let (parent, probe) = try makeParentWithoutWriteOwner(grantingModifyTo: "OW")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let src = try workspace.makeDirectory(at: "src")
        try #require(try security(of: src).ownership == security(of: probe).ownership)
        let dst = parent.appending("dst")

        // An identity equal to the source's is not written, and needs no WRITE_OWNER
        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: [.ownership]))

        #expect(try security(of: dst).ownership == security(of: src).ownership)

    }


    @Test
    func `A new directory whose inherited DACL grants it no READ_CONTROL takes the group of its source`() throws {

        let parent = try workspace.makeDirectory(at: "parent")
        // Modify without READ_CONTROL, plus WRITE_DAC and WRITE_OWNER; OWNER RIGHTS takes the owner's implicit
        // READ_CONTROL away
        try CopyTests.restrictNewItems(inDirectoryAt: parent, to: "(A;OICIIO;0x1d01bf;;;OW)")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try workspace.makeDirectory(at: parent.appending("probe"))
        try Support.requireAccessDenied(.readControl, at: probe, followSymlink: false)
        let src = try workspace.makeDirectory(at: "src")
        let group = try moveToAnotherGroup(src)
        let dst = parent.appending("dst")

        // The handle that creates the directory keeps the READ_CONTROL no later open of it gets, and the copy reads the
        // current security descriptor through it
        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.ownership]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        // The copy does not let its group be read until its DACL, which WRITE_DAC still changes, grants READ_CONTROL
        CopyTests.restoreEveryoneFullAccess(at: dst)
        #expect(try security(of: dst).group == group)

    }


    @Test
    func `A directory whose owner may not be assigned is reported for its ownership at each item`() throws {

        let src = try CopyTests.requireReadableItemOfAnotherUser(among: CopyTests.windowsSystemDirectoryCandidates)
        let relativePaths = try FileManager.default.subpathsOfDirectory(atPath: src.string).map { FilePath($0) }
        try Support.requireOwnerNotAssignable(ofItemsAt: [src] + relativePaths.map { src.pushing($0) }, in: workspace)
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.ownership]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        let itemPaths = [FilePath("")] + relativePaths
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: itemPaths.map { ($0, .copyOwnership, .unknown) }
        )
        let invalidOwnerCode = SystemErrorCode(rawValue: .init(ERROR_INVALID_OWNER))
        #expect(
            report?.errors.map(\.systemCode)
                == Array(repeating: invalidOwnerCode, count: itemPaths.count) as [SystemErrorCode?]
        )
        for path in itemPaths {
            #expect(
                try security(of: dst.pushing(path)).group == security(of: src.pushing(path)).group,
                "\(path)"
            )
        }

    }

}



// MARK: - Existing directories

extension FileSystemAPITests.CopyTests.DirOwnershipCopyTests {

    @Test(arguments: [[.ownership], .all] as [FileOperationOptions.MetadataCopyOptions], ExistingDir.allCases)
    func `Merging into an existing directory leaves its security descriptor unchanged`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        existing: ExistingDir
    ) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents"),
                "sub": [:],
            ]
        )
        if existing == .unrestrictedWithSourceStream {
            try Support.writeWindowsAlternateDataStream("stream", contents: Data([1, 2, 3]), at: src)
        }
        _ = try moveToAnotherGroup(src, src.appending("file.txt"), src.appending("sub"))
        let dst = try workspace.makeDirectory(at: "dst")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        if existing == .readOnly {
            try restrictToReading(at: dst)
            try restrictToReading(at: reference)
        }
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: metadata)
        )

        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)
        // In a read-only directory the new items get their DACL from it, not from their source
        let newItemPolicy = metadata == .all
            ? Support.ItemComparisonPolicy.copiedItem.excluding(existing == .readOnly ? .permissions : [])
            : Support.ItemComparisonPolicy(fields: [.logicalContents, .ownership])
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: newItemPolicy)
        try expectation.updatePolicies([
            "": metadata == .all ? CopyTests.overwrittenExistingDirPolicy : .logicalContents
        ])
        try Support.expectTree(at: dst, matches: expectation)
        if existing == .readOnly {
            // Without .permissions too, a directory created in the relaxed directory gets what it inherits once
            // the DACL is put back
            try fileSystem.copyItem(
                at: src,
                to: reference,
                options: .init(existingTarget: .overwrite, metadataCopyOptions: [])
            )
            let actual = try security(of: dst.appending("sub")).permissions
            let expected = try security(of: reference.appending("sub")).permissions
            Support.expectWindowsAcl(actual.dacl, matches: expected.dacl)
            #expect(actual.isProtected == expected.isProtected)
            #expect(actual.isAutoInherited == expected.isAutoInherited)
        }

    }


    @Test
    func `A directory skipped as an existing target keeps its security descriptor`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let file = try workspace.makeFile(at: src.appending("file.txt"), contents: "contents")
        _ = try moveToAnotherGroup(src, file)
        let dst = try workspace.makeDirectory(at: "dst")
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .skip, metadataCopyOptions: .all)
        )

        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)
        // Adding an entry moves the times of the directory
        var expectation = Support.TreeExpectation(
            matching: dstSnapshot,
            using: .unchanged.excluding([.accessTime, .modificationTime, .statusChangeTime])
        )
        try expectation.add(from: srcSnapshot, items: ["file.txt": .copiedItem])
        try Support.expectTree(at: dst, matches: expectation)

    }


    // The source grants the owner and the current user everything it takes to read and copy it but READ_CONTROL,
    // through OWNER RIGHTS in place of the owner's implicit rights. Its DACL is not restored: the workspace removes it
    // through the FILE_DELETE_CHILD of its parent.
    @Test(arguments: [
        ([.ownership], [.copyOwnership], .overwrite),
        ([.ownership], [.copyOwnership], .skip),
        (.all, [.copyPermissions, .copyOwnership], .overwrite),
        (.all, [.copyPermissions, .copyOwnership], .skip),
    ] as [(
        FileOperationOptions.MetadataCopyOptions,
        [RecursiveCopyResult.ItemOperation],
        FileOperationOptions.CopyTargetExistOption
    )])
    func `A merged or skipped directory whose source denies READ_CONTROL is reported for each selected security option and keeps its security descriptor`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        operations: [RecursiveCopyResult.ItemOperation],
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try workspace.makeDirectory(at: "src")
        let rights = WindowsAccessMask(rawValue: 0x100089)
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsOwnerRightsDacl(ownerRights: rights, currentUserRights: rights),
            at: src,
            followSymlink: false
        )
        try Support.requireAccessDenied(.readControl, at: src, followSymlink: false)
        let dst = try workspace.makeDirectory(at: "dst")
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: operations.map { ("", $0, .permissionDenied) }
        )
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)

    }

}



// MARK: - Abort

extension FileSystemAPITests.CopyTests.DirOwnershipCopyTests {

    // Without .permissions the directory is created naturally under the parent, and its creation drops the
    // WRITE_OWNER that the OWNER RIGHTS entry it inherits does not grant. The file keeps its default identity, which
    // the copy does not write: in another group, the copy would abort at the file already. The error names the root
    // of the copy whichever item it comes from.
    @Test
    func `An abort on the ownership of a directory keeps the directory without its attributes`() throws {

        let (parent, probe) = try makeParentWithoutWriteOwner(grantingModifyTo: "OW")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let src = try workspace.makeDirectory(at: "src")
        try workspace.makeFile(at: src.appending("file.txt"), contents: "contents")
        _ = try moveToAnotherGroup(src)
        try Support.addNativeWindowsAttributes(.windows(.isHidden), at: src)
        let dst = parent.appending("dst")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(metadataCopyOptions: [.ownership, .attributes]),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .permissionDenied)
        #expect(error?.systemCode == .accessDenied)
        #expect(try security(of: dst).group == security(of: probe).group)
        let attributes = try Support.ItemMetadata.captureAttributes(at: dst).values
        #expect(!attributes.contains(.windows(.isHidden)))
        #expect(try String(contentsOfFile: dst.appending("file.txt").string, encoding: .utf8) == "contents")

    }

}

#endif
