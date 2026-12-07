#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// The owner and group the copy gives files and links with ``FileOperationOptions/MetadataCopyOptions/ownership``,
    /// what it reports, and how the owner it writes gets along with the DACL: the OWNER RIGHTS entries a new owner
    /// would turn inherit-only, the CREATOR OWNER and CREATOR GROUP entries, the exact DACL, and the DACL that cannot
    /// be computed. Those cases cover directories as well.
    @Suite("Windows ownership copy")
    struct OwnershipCopyTests {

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



// NOTE: Owners another than the default one come from `requireAssignableOwner`, which a plain user has none of, so
// the cases writing an owner cancel for normal-user and run in a container (Administrators, an owner group) or for an
// elevated user (the user itself). Groups take any SID with WRITE_OWNER, so the cases writing only a group run
// everywhere. The cases relying on a DACL denying some right cancel for a token with backup or restore privileges.
extension FileSystemAPITests.CopyTests.OwnershipCopyTests {

    enum ForeignSource: String, CaseIterable {
        case systemFile
        case fileInAnotherGroup
    }


    enum ItemKind: String, CaseIterable {
        case file
        case directory
    }


    enum LinkKind: String, CaseIterable {
        case fileLink
        case directoryLink
    }


    enum FatVolumeSide: String, CaseIterable {
        case destination
        case source
    }


    enum FileOrLinkKind: String, CaseIterable {
        case file
        case fileLink
        case directoryLink
    }


    /// Where the copy of a file or link stops at an existing target, having read no more of its source
    /// than its basic info.
    enum ExistingTargetExit: String, CaseIterable {
        /// `.skip` leaves an existing file as it is.
        case skippedFile
        /// `.error` refuses to replace an existing file.
        case refusedFile
        /// `.overwrite` does not replace an existing directory.
        case directoryNotReplaced

        var existingTarget: FileOperationOptions.CopyTargetExistOption {
            switch self {
                case .skippedFile: .skip
                case .refusedFile: .error
                case .directoryNotReplaced: .overwrite
            }
        }

        /// The kind of the error reported for the contents of the item, `nil` when none is.
        var reportedKind: PlatformErrorKind? {
            switch self {
                case .skippedFile: nil
                case .refusedFile: .alreadyExists
                case .directoryNotReplaced: .isADirectory
            }
        }
    }


    /// The SID of OWNER RIGHTS (`S-1-3-4`) as it is stored in an ACE.
    private static let ownerRightsSidBytes: [UInt8] = [1, 1, 0, 0, 0, 0, 0, 3, 4, 0, 0, 0]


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


    /// Moves the item at `path` to another group of the process than the one it has, and returns that group.
    private func moveToAnotherGroup(
        _ path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> PlatformIdentity {
        let group = try Support.requireReplacementGroup(
            excluding: security(of: path, sourceLocation: sourceLocation).group.rawId,
            sourceLocation: sourceLocation
        )
        try setOwnership(group: group, at: path, sourceLocation: sourceLocation)
        return group
    }


    private func makeItem(_ kind: ItemKind, at relativePath: FilePath) throws -> FilePath {
        switch kind {
            case .file: try workspace.makeFile(at: relativePath, contents: "contents")
            case .directory: try workspace.makeDirectory(at: relativePath)
        }
    }


    /// Makes a file at `path`, or a link there to a file or directory made at `target`.
    private func makeFileOrLink(_ kind: FileOrLinkKind, at path: FilePath) throws -> FilePath {
        let target: FilePath
        switch kind {
            case .file: return try workspace.makeFile(at: path, contents: "contents")
            case .fileLink: target = try workspace.makeFile(at: "target", contents: "contents")
            case .directoryLink: target = try workspace.makeDirectory(at: "target")
        }
        return try workspace.makeSymlink(at: path, pointingTo: target)
    }


    /// Takes READ_CONTROL away from the item at `path` itself, cancelling the test where the token is
    /// not bound by the DACL that does it: a protected one granting the owner, through OWNER RIGHTS in
    /// place of its implicit rights, and the current user everything it takes to read and copy the item
    /// but READ_CONTROL. The DACL is not restored: the workspace removes the item through the
    /// FILE_DELETE_CHILD of its parent.
    private func denyReadControl(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let rights = WindowsAccessMask(rawValue: 0x100089)
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsOwnerRightsDacl(
                ownerRights: rights,
                currentUserRights: rights,
                sourceLocation: sourceLocation
            ),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(
            .readControl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    private func sidBytes(of sid: WindowsSid) -> [UInt8] {
        sid.withUnsafePSid { sidPointer in
            Array(UnsafeRawBufferPointer(start: sidPointer, count: Int(GetLengthSid(sidPointer))))
        }
    }


    /// The allow and deny entries of the DACL of the item at `path` whose SID is `sid`, a SID stored right after the
    /// access mask in those ACE types.
    private func daclEntries(
        of path: FilePath,
        withSid sid: [UInt8],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [Support.WindowsAceSnapshot] {
        try security(of: path, sourceLocation: sourceLocation).permissions.dacl.aces.filter { ace in
            (ace.type == BYTE(ACCESS_ALLOWED_ACE_TYPE) || ace.type == BYTE(ACCESS_DENIED_ACE_TYPE))
                && ace.bytes.count >= 8 + sid.count
                && Array(ace.bytes[8 ..< 8 + sid.count]) == sid
        }
    }


    private func ownerRightsEntries(
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [Support.WindowsAceSnapshot] {
        try daclEntries(of: path, withSid: Self.ownerRightsSidBytes, sourceLocation: sourceLocation)
    }


    /// The SIDs of the allow entries of the DACL of the item at `path` granting `right`.
    private func sidsOfEntries(
        of path: FilePath,
        granting right: DWORD,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [[UInt8]] {
        try security(of: path, sourceLocation: sourceLocation).permissions.dacl.aces.compactMap { ace in
            guard ace.type == BYTE(ACCESS_ALLOWED_ACE_TYPE), ace.bytes.count > 8 else { return nil }
            let aceMask = ace.bytes[4 ..< 8].reversed().reduce(DWORD(0)) { $0 << 8 | DWORD($1) }
            return aceMask & right != 0 ? Array(ace.bytes[8...]) : nil
        }
    }


    /// Cancels the test unless the item at `path` is on a volume that stores no security descriptors.
    private func requireVolumeWithoutSecurityDescriptors(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(FILE_READ_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS),
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }
        var flags = DWORD(0)
        try #require(
            GetVolumeInformationByHandleW(handle, nil, 0, nil, nil, &flags, nil, 0),
            sourceLocation: sourceLocation
        )
        if flags & DWORD(FILE_PERSISTENT_ACLS) != 0 {
            try Test.cancel("\(path) is on a volume that stores security descriptors", sourceLocation: sourceLocation)
        }
    }


    private var invalidOwnerCode: SystemErrorCode {
        SystemErrorCode(rawValue: .init(ERROR_INVALID_OWNER))
    }

}



// MARK: - Files and links

extension FileSystemAPITests.CopyTests.OwnershipCopyTests {

    @Test(arguments: ForeignSource.allCases)
    func `Without the ownership option a copy has the owner and group of a new item`(source: ForeignSource) throws {

        let src: FilePath
        switch source {
            case .systemFile:
                src = try CopyTests.requireReadableItemOfAnotherUser(among: CopyTests.windowsSystemFileCandidates)
            case .fileInAnotherGroup:
                src = try workspace.makeFile(at: "src", contents: "contents")
                _ = try moveToAnotherGroup(src)
        }
        let dst = workspace.path("dst")
        let expected = try CopyTests.defaultIdentity(in: workspace.root)

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try security(of: dst).ownership == expected)

    }


    @Test(arguments: [false, true])
    func `Ownership alone leaves the DACL of a copy as it is without that option`(exactDacl: Bool) throws {

        let src = try workspace.makeFile(at: "src", contents: "contents")
        let group = try moveToAnotherGroup(src)
        let user = try Support.currentUserIdentity().rawId.string
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(fromSddl: "D:P(A;;FA;;;\(user))(A;;0x1200a9;;;BU)"),
            at: src,
            followSymlink: false
        )
        let withoutOwnership = workspace.path("without-ownership")
        let withOwnership = workspace.path("with-ownership")

        try fileSystem.copyItem(
            at: src,
            to: withoutOwnership,
            options: .init(metadataCopyOptions: [], windowsPreserveExactDacl: exactDacl)
        )
        try fileSystem.copyItem(
            at: src,
            to: withOwnership,
            options: .init(metadataCopyOptions: [.ownership], windowsPreserveExactDacl: exactDacl)
        )

        // Without .permissions the exact option has no effect, and the security descriptor read for the owner and
        // group is no DACL to write
        let expected = try security(of: withoutOwnership).permissions
        let actual = try security(of: withOwnership)
        Support.expectWindowsAcl(actual.permissions.dacl, matches: expected.dacl)
        #expect(actual.permissions.isProtected == expected.isProtected)
        #expect(actual.permissions.isAutoInherited == expected.isAutoInherited)
        #expect(actual.group == group)

    }


    @Test
    func `A file replacing an existing target takes the group of its source`() throws {

        let src = try workspace.makeFile(at: "src", contents: "contents")
        let group = try moveToAnotherGroup(src)
        let dst = try workspace.makeFile(at: "dst", contents: "existing contents")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: [.ownership])
        )

        #expect(try security(of: dst).group == group)
        #expect(try String(contentsOfFile: dst.string, encoding: .utf8) == "contents")

    }


    @Test(arguments: LinkKind.allCases)
    func `A copied link takes the group of the link, not of its target`(kind: LinkKind) throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let target = switch kind {
            case .fileLink: try workspace.makeFile(at: "target", contents: "contents")
            case .directoryLink: try workspace.makeDirectory(at: "target")
        }
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        // The target keeps the group a new item gets
        let linkGroup = try moveToAnotherGroup(link)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: link, to: dst, options: .init(metadataCopyOptions: .all))

        #expect(try security(of: dst).group == linkGroup)

    }


    @Test(arguments: ItemKind.allCases)
    func `A link copied through to its target takes the group of the target`(kind: ItemKind) throws {

        let target = try makeItem(kind, at: "target")
        let targetGroup = try moveToAnotherGroup(target)
        // The link keeps the group a new item gets
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: link,
            to: dst,
            followSrcRootSymlink: true,
            options: .init(metadataCopyOptions: .all)
        )

        #expect(try security(of: dst).group == targetGroup)

    }


    @Test(arguments: [[.ownership], .all] as [FileOperationOptions.MetadataCopyOptions], [false, true])
    func `An item takes the owner and group of its source`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        isLink: Bool
    ) throws {

        if isLink {
            try Support.requireSymlinkCopyAvailable(in: workspace)
        }
        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let src = if isLink {
            try workspace.makeSymlink(at: "src", pointingTo: workspace.makeFile(at: "target", contents: "contents"))
        } else {
            try workspace.makeFile(at: "src", contents: "contents")
        }
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(owner: owner, group: group, at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: metadata))

        let ownership = try security(of: dst).ownership
        #expect(ownership.owner == owner)
        #expect(ownership.group == group)

    }


    @Test(arguments: [false, true])
    func `An owner the process may not assign is reported for its ownership and the group is still copied`(
        exactDacl: Bool
    ) throws {

        let src = try CopyTests.requireReadableItemOfAnotherUser(among: CopyTests.windowsSystemFileCandidates)
        try Support.requireOwnerNotAssignable(ofItemAt: src, in: workspace)
        let srcSecurity = try security(of: src)
        let dst = workspace.path("dst")
        let defaultOwner = try CopyTests.defaultIdentity(in: workspace.root).owner
        // The exact DACL is always the final one of the copy, written along with the group once the owner is left out
        let options = exactDacl
            ? FileOperationOptions.CopyItemOptions(metadataCopyOptions: .all, windowsPreserveExactDacl: true)
            : FileOperationOptions.CopyItemOptions(metadataCopyOptions: [.ownership])

        let report = fileSystem.copyItem(at: src, to: dst, options: options, errorStrategy: .collectAndReturn)
            .makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .unknown)])
        #expect(report?.errors.map(\.systemCode) == [invalidOwnerCode] as [SystemErrorCode?])
        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.owner == defaultOwner)
        #expect(dstSecurity.group == srcSecurity.group)
        if exactDacl {
            Support.expectWindowsAcl(dstSecurity.permissions.dacl, matches: srcSecurity.permissions.dacl)
        }

    }


    @Test
    func `Aborting on the ownership of a file leaves no target`() throws {

        let src = try CopyTests.requireReadableItemOfAnotherUser(among: CopyTests.windowsSystemFileCandidates)
        try Support.requireOwnerNotAssignable(ofItemAt: src, in: workspace)
        let parent = try workspace.makeDirectory(at: "parent")
        let dst = parent.appending("dst")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(metadataCopyOptions: .all),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .unknown)
        #expect(error?.systemCode == invalidOwnerCode)
        #expect(try CopyTests.entryCount(of: parent) == 0)

    }


    @Test(arguments: [
        ([.ownership], [.copyOwnership], false),
        ([.ownership], [.copyOwnership], true),
        (.all, [.copyPermissions, .copyOwnership], false),
        (.all, [.copyPermissions, .copyOwnership], true),
    ] as [(FileOperationOptions.MetadataCopyOptions, [RecursiveCopyResult.ItemOperation], Bool)])
    func `A source denying READ_CONTROL is reported for each selected security option`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        operations: [RecursiveCopyResult.ItemOperation],
        isInCopiedDirectory: Bool
    ) throws {

        // The root of the copy is opened by its path, an item inside a copied directory relative to its parent; the
        // security descriptor is read through that handle either way
        let parent = try isInCopiedDirectory ? workspace.makeDirectory(at: "src") : workspace.root
        let file = try workspace.makeFile(at: parent.appending("file"), contents: "contents")
        try denyReadControl(at: file)
        let src = isInCopiedDirectory ? parent : file
        let dst = workspace.path("dst")
        let reportedPath: FilePath = isInCopiedDirectory ? "file" : ""

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: operations.map { (reportedPath, $0, .permissionDenied) }
        )
        let copy = isInCopiedDirectory ? dst.appending("file") : dst
        #expect(try security(of: copy).ownership == CopyTests.defaultIdentity(in: workspace.root))

    }


    // The copy stops at the target before it reads the security descriptor of the source or creates
    // anything: a link source is made, never copied
    @Test(arguments: FileOrLinkKind.allCases, ExistingTargetExit.allCases)
    func `A file or link denying READ_CONTROL that is not copied onto an existing target is reported for nothing but that target and leaves it unchanged`(
        kind: FileOrLinkKind,
        exit: ExistingTargetExit
    ) throws {

        let src = try makeFileOrLink(kind, at: "src")
        try denyReadControl(at: src)
        let dst = if exit == .directoryNotReplaced {
            try workspace.makeDirectory(at: "dst")
        } else {
            try workspace.makeFile(at: "dst", contents: "existing contents")
        }
        let dstSnapshot = try Support.ItemSnapshot.capture(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: exit.existingTarget, metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        if let errorKind = exit.reportedKind {
            try CopyTests.expectReport(
                report,
                srcRoot: src,
                dstRoot: dst,
                errors: [("", .copyContents, errorKind)]
            )
        } else {
            #expect(report == nil)
        }
        try Support.expectItem(at: dst, matches: dstSnapshot, using: .unchanged)

    }


    // `.error` already stops at the existing root of the destination. Merged with `.overwrite`, the root
    // takes the times and attributes of the source root
    @Test(
        arguments: FileOrLinkKind.allCases,
        [.skippedFile, .directoryNotReplaced] as [ExistingTargetExit]
    )
    func `A file or link in a copied directory denying READ_CONTROL that is not copied onto an existing target is reported for nothing but that target and leaves it unchanged`(
        kind: FileOrLinkKind,
        exit: ExistingTargetExit
    ) throws {

        let src = try workspace.makeDirectory(at: "src")
        let item = try makeFileOrLink(kind, at: src.appending("item"))
        try denyReadControl(at: item)
        let dst = try workspace.makeDirectory(at: "dst")
        if exit == .directoryNotReplaced {
            try workspace.makeDirectory(at: dst.appending("item"))
        } else {
            try workspace.makeFile(at: dst.appending("item"), contents: "existing contents")
        }
        let srcRootSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: exit.existingTarget, metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        if let errorKind = exit.reportedKind {
            try CopyTests.expectReport(
                report,
                srcRoot: src,
                dstRoot: dst,
                errors: [("item", .copyContents, errorKind)]
            )
        } else {
            #expect(report == nil)
        }
        var expectation = Support.TreeExpectation(matching: dstSnapshot, using: .unchanged)
        if exit == .directoryNotReplaced {
            expectation.expectRoot(
                matching: srcRootSnapshot,
                using: CopyTests.overwrittenExistingDirPolicy
            )
        }
        try Support.expectTree(at: dst, matches: expectation)

    }


    // Once its target lets the copy go on, it reads the security descriptor of the source
    @Test(arguments: FileOrLinkKind.allCases)
    func `A file or link replacing an existing file whose source denies READ_CONTROL is reported for its permissions and ownership`(
        kind: FileOrLinkKind
    ) throws {

        if kind != .file {
            try Support.requireSymlinkCopyAvailable(in: workspace)
        }
        let src = try makeFileOrLink(kind, at: "src")
        // Captured before the DACL, as the snapshot reads the security descriptor
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        try denyReadControl(at: src)
        let dst = try workspace.makeFile(at: "dst", contents: "existing contents")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyPermissions, .permissionDenied), ("", .copyOwnership, .permissionDenied)]
        )
        // A directory link is also compared without its access time, as installing the DACL on it
        // lists it after the snapshot, which moves its access time.
        try Support.expectItem(
            at: dst,
            matches: srcSnapshot,
            using: .copiedItem.excluding(
                kind == .directoryLink
                    ? [.permissions, .ownership, .accessTime]
                    : [.permissions, .ownership]
            )
        )
        #expect(try security(of: dst).ownership == CopyTests.defaultIdentity(in: workspace.root))

    }

}



// MARK: - Owner and DACL

extension FileSystemAPITests.CopyTests.OwnershipCopyTests {

    @Test(arguments: [[.ownership], .all] as [FileOperationOptions.MetadataCopyOptions], ItemKind.allCases)
    func `OWNER RIGHTS entries an item inherits keep their inheritance after its owner is copied`(
        metadata: FileOperationOptions.MetadataCopyOptions,
        kind: ItemKind
    ) throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let parent = try workspace.makeDirectory(at: "parent")
        try CopyTests.restrictNewItems(inDirectoryAt: parent, to: "(A;OICIIO;FA;;;OW)")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try makeItem(kind, at: parent.appending("probe"))
        // An explicit entry makes .all create the copy with the placeholder and write the final DACL along with the
        // owner; .ownership alone creates it naturally and writes its current DACL back along with the owner
        let src = try makeItem(kind, at: "src")
        try Support.addWindowsDaclEntry(
            .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
            at: src
        )
        try setOwnership(owner: owner, group: nil, at: src)
        let dst = parent.appending("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: metadata))

        #expect(try security(of: dst).owner == owner)
        // A file inherits the entry as ID, a directory as OICIID; written apart from the owner, it would be IO
        #expect(try ownerRightsEntries(of: dst) == ownerRightsEntries(of: probe))
        if metadata == [.ownership] {
            let dstPermissions = try security(of: dst).permissions
            let probePermissions = try security(of: probe).permissions
            Support.expectWindowsAcl(dstPermissions.dacl, matches: probePermissions.dacl)
            #expect(dstPermissions.isProtected == probePermissions.isProtected)
            #expect(dstPermissions.isAutoInherited == probePermissions.isAutoInherited)
        }

    }


    @Test
    func `A deny OWNER RIGHTS entry a file inherits keeps its inheritance after its owner is copied`() throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let user = try Support.currentUserIdentity().rawId.string
        let parent = try workspace.makeDirectory(at: "parent")
        // Only the execution of files is denied, which neither the copy nor the cleanup needs. With an OWNER RIGHTS
        // entry the owner has no implicit rights, so the current user is granted everything
        try CopyTests.restrictNewItems(inDirectoryAt: parent, to: "(D;OIIO;0x20;;;OW)(A;OICIIO;FA;;;\(user))")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try workspace.makeFile(at: parent.appending("probe"), contents: "probe")
        let src = try workspace.makeFile(at: "src", contents: "contents")
        try setOwnership(owner: owner, group: nil, at: src)
        let dst = parent.appending("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: [.ownership]))

        #expect(try security(of: dst).owner == owner)
        #expect(try ownerRightsEntries(of: dst) == ownerRightsEntries(of: probe))

    }


    @Test(arguments: ItemKind.allCases)
    func `Exact DACL copying with ownership gives an item the owner, group and DACL of its source`(
        kind: ItemKind
    ) throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let src = try makeItem(kind, at: "src")
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        // The owner first: written after the DACL, it would turn the OWNER RIGHTS entry inherit-only
        try setOwnership(owner: owner, group: group, at: src)
        let user = try Support.currentUserIdentity().rawId.string
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(fromSddl: "D:P(A;;FA;;;OW)(A;;FA;;;\(user))"),
            at: src,
            followSymlink: false
        )
        try #require(try ownerRightsEntries(of: src).map(\.flags) == [0])
        let dst = workspace.path("dst")
        let members = [.owner, .group, .dacl] as FileOperationOptions.WindowsSecurityInfoMembers

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all, windowsPreserveExactDacl: true)
        )

        #expect(
            try Support.windowsSddlString(ofItemAt: dst, querying: members)
                == Support.windowsSddlString(ofItemAt: src, querying: members)
        )

    }


    @Test(arguments: ItemKind.allCases)
    func `An item under an OWNER RIGHTS entry without WRITE_OWNER keeps its default group and is reported for its ownership`(
        kind: ItemKind
    ) throws {

        let parent = try workspace.makeDirectory(at: "parent")
        // Modify, without WRITE_OWNER: the creation handle of the copy silently loses the WRITE_OWNER it asks for
        try CopyTests.restrictNewItems(inDirectoryAt: parent, to: "(A;OICIIO;\(CopyTests.windowsModifyRights);;;OW)")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try makeItem(kind, at: parent.appending("probe"))
        try Support.requireAccessDenied(.writeOwner, at: probe, followSymlink: false)
        // As a directory, the source has no entries: one in another group would be reported as well
        let src = try makeItem(kind, at: "src")
        _ = try moveToAnotherGroup(src)
        let dst = parent.appending("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.ownership]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        #expect(try security(of: dst).group == security(of: probe).group)

    }


    @Test(arguments: LinkKind.allCases)
    func `A link under an OWNER RIGHTS entry without WRITE_OWNER keeps its default group and is reported for its ownership`(
        kind: LinkKind
    ) throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let target = switch kind {
            case .fileLink: try workspace.makeFile(at: "target", contents: "contents")
            case .directoryLink: try workspace.makeDirectory(at: "target")
        }
        let parent = try workspace.makeDirectory(at: "parent")
        // Modify, without WRITE_OWNER: the copy makes the link from a temporary file or directory, whose creation
        // handle silently loses the WRITE_OWNER it asks for
        try CopyTests.restrictNewItems(inDirectoryAt: parent, to: "(A;OICIIO;\(CopyTests.windowsModifyRights);;;OW)")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try workspace.makeSymlink(at: parent.appending("probe"), pointingTo: target)
        try Support.requireAccessDenied(.writeOwner, at: probe, followSymlink: false)
        let src = try workspace.makeSymlink(at: "src", pointingTo: target)
        _ = try moveToAnotherGroup(src)
        let dst = parent.appending("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.ownership]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        #expect(try security(of: dst).group == security(of: probe).group)

    }


    @Test(arguments: LinkKind.allCases)
    func `A link under a parent whose inheritable entry grants only Modify takes the group of its source`(
        kind: LinkKind
    ) throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let target = switch kind {
            case .fileLink: try workspace.makeFile(at: "target", contents: "contents")
            case .directoryLink: try workspace.makeDirectory(at: "target")
        }
        let parent = try workspace.makeDirectory(at: "parent")
        let user = try Support.currentUserIdentity().rawId.string
        try CopyTests.restrictNewItems(
            inDirectoryAt: parent,
            to: "(A;OICIIO;\(CopyTests.windowsModifyRights);;;\(user))"
        )
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try workspace.makeSymlink(at: parent.appending("probe"), pointingTo: target)
        try Support.requireAccessDenied(.writeOwner, at: probe, followSymlink: false)
        let src = try workspace.makeSymlink(at: "src", pointingTo: target)
        let group = try moveToAnotherGroup(src)
        let dst = parent.appending("dst")

        // Without an OWNER RIGHTS entry, the handle that creates the temporary item of the link gets the WRITE_OWNER
        // no later open of the link gets
        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.ownership]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst).group == group)

    }


    @Test(arguments: ItemKind.allCases)
    func `An item under an OWNER RIGHTS entry without WRITE_DAC keeps its default owner, takes the group of its source and is reported for its ownership`(
        kind: ItemKind
    ) throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let parent = try workspace.makeDirectory(at: "parent")
        // Modify and WRITE_OWNER, without WRITE_DAC: the owner cannot go without its DACL, the group can
        try CopyTests.restrictNewItems(inDirectoryAt: parent, to: "(A;OICIIO;0x1b01bf;;;OW)")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let probe = try makeItem(kind, at: parent.appending("probe"))
        try Support.requireAccessDenied(.writeDAC, at: probe, followSymlink: false)
        let src = try makeItem(kind, at: "src")
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(owner: owner, group: group, at: src)
        let dst = parent.appending("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.ownership]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        let dstSecurity = try security(of: dst)
        #expect(try dstSecurity.owner == security(of: probe).owner)
        #expect(dstSecurity.group == group)
        #expect(try ownerRightsEntries(of: dst) == ownerRightsEntries(of: probe))

    }


    @Test(arguments: [[.ownership], .all] as [FileOperationOptions.MetadataCopyOptions])
    func `CREATOR OWNER and CREATOR GROUP entries of the destination name the copier, not the source`(
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let parent = try workspace.makeDirectory(at: "parent")
        // Reading, plus a right no other entry of the copy has to tell each entry by: FILE_WRITE_DATA for CREATOR
        // OWNER, FILE_APPEND_DATA for CREATOR GROUP. Where the copier's owner and group are the same SID (a
        // container), the two entries come out merged into one
        let creatorOwnerRight = DWORD(FILE_WRITE_DATA)
        let creatorGroupRight = DWORD(FILE_APPEND_DATA)
        try CopyTests.restrictNewItems(
            inDirectoryAt: parent,
            to: "(A;OICIIO;0x12008b;;;CO)(A;OICIIO;0x12008d;;;CG)"
        )
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let copier = try CopyTests.defaultIdentity(in: parent)
        // An explicit entry makes .all create the copy with the placeholder and compute what it inherits
        let src = try workspace.makeFile(at: "src", contents: "contents")
        try Support.addWindowsDaclEntry(
            .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
            at: src
        )
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(owner: owner, group: group, at: src)
        let dst = parent.appending("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: metadata))

        let ownership = try security(of: dst).ownership
        #expect(ownership.owner == owner)
        #expect(ownership.group == group)
        #expect(try sidsOfEntries(of: dst, granting: creatorOwnerRight) == [sidBytes(of: copier.owner.rawId)])
        #expect(try sidsOfEntries(of: dst, granting: creatorGroupRight) == [sidBytes(of: copier.group.rawId)])

    }


    @Test
    func `A file whose parent DACL cannot be read gets the owner of its source and a DACL granting only its owner`() throws {

        let owner = try CopyTests.requireAssignableOwner(otherThanDefaultIn: workspace.root)
        let parent = try workspace.makeDirectory(at: "parent")
        // Creating, listing, renaming into and deleting from the directory, and WRITE_DAC to restore it, but no
        // READ_CONTROL: OWNER RIGHTS takes the owner's implicit rights away
        let rights = WindowsAccessMask(rawValue: 0x1401ff)
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsOwnerRightsDacl(ownerRights: rights, currentUserRights: rights),
            at: parent,
            followSymlink: false
        )
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        try Support.requireAccessDenied(.readControl, at: parent, followSymlink: false)
        // An explicit entry makes the copy compute the DACL the copy inherits from the parent, which it cannot read
        let src = try workspace.makeFile(at: "src", contents: "contents")
        try Support.addWindowsDaclEntry(
            .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
            at: src
        )
        try setOwnership(owner: owner, group: nil, at: src)
        let dst = parent.appending("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyPermissions, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        // The placeholder stays the final DACL, written along with the owner
        #expect(try security(of: dst).owner == owner)
        #expect(try Support.windowsSddlString(ofItemAt: dst) == "D:P(A;;FA;;;OW)")

    }

}



// MARK: - Volumes without security descriptors

extension FileSystemAPITests.CopyTests.OwnershipCopyTests {

    // Manual: SWIFT_FILE_SYSTEM_TEST_FAT_ROOT names a directory on a FAT32 or exFAT volume, see TESTING.md.
    @Test(arguments: FatVolumeSide.allCases)
    func `A volume without security descriptors on either side gives no ownership to copy`(
        side: FatVolumeSide
    ) throws {

        guard let fatRoot = ProcessInfo.processInfo.environment["SWIFT_FILE_SYSTEM_TEST_FAT_ROOT"] else {
            try Test.cancel("SWIFT_FILE_SYSTEM_TEST_FAT_ROOT names no FAT directory")
        }
        let fatWorkspace = try Support.Workspace(parentDirectory: FilePath(fatRoot))
        try requireVolumeWithoutSecurityDescriptors(at: fatWorkspace.root)

        switch side {
            case .destination:
                let src = try workspace.makeFile(at: "src", contents: "contents")
                _ = try moveToAnotherGroup(src)
                let dst = fatWorkspace.path("dst")
                try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))
                // What the volume gives every item
                let ownership = try security(of: dst).ownership
                #expect(ownership.owner.rawId == .everyone)
                #expect(ownership.group.rawId == .everyone)
            case .source:
                // A FAT volume takes no group, the source has what it gives every item
                let src = try fatWorkspace.makeFile(at: "src", contents: "contents")
                let dst = workspace.path("dst")
                try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))
                #expect(try security(of: dst).ownership == CopyTests.defaultIdentity(in: workspace.root))
        }

    }

}

#endif
