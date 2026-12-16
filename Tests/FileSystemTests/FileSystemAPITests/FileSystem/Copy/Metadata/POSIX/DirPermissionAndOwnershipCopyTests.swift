#if !canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("POSIX directory permissions and ownership")
    struct DirPermissionAndOwnershipCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.DirPermissionAndOwnershipCopyTests {

    private func security(of path: FilePath) throws -> Support.ItemMetadata.Security {
        try Support.ItemMetadata.captureSecurity(at: path)
    }


    /// Sets the mode of the item at `path`, requiring that it takes: the kernel may drop a set-group-ID bit
    /// without an error. A change of group afterwards may clear the set-ID bits again, so this comes last.
    private func setPermissions(_ permissions: FilePermissions, at path: FilePath) throws {
        try #require(path.withPlatformString { chmod($0, permissions.rawValue) } == 0)
        try #require(try security(of: path).permissions == permissions)
    }


    /// Gives the item at `path` itself `owner` and `group`, leaving out what is `nil`.
    private func setOwnership(owner: PlatformIdentity? = nil, group: PlatformIdentity?, at path: FilePath) throws {
        let result = path.withPlatformString { lchown($0, owner?.rawId ?? .max, group?.rawId ?? .max) }
        try #require(result == 0)
    }


    /// Gives the directories at `paths` back u+rwx, best effort, so that the workspace can be removed whatever
    /// the test leaves behind.
    private func makeRemovable(_ paths: FilePath...) {
        for path in paths {
            _ = path.withPlatformString { chmod($0, 0o755) }
        }
    }


    /// Where the existing directory a merge writes into is: the root of the copy, or `sub` in it, which the copy
    /// reaches relative to the root.
    enum DirectoryPosition: String, CaseIterable {
        case root
        case nested
    }


    /// Makes a source with `file.txt` in the directory to merge and an existing destination where that directory is
    /// empty, both at `position`.
    private func makeMerge(
        at position: DirectoryPosition
    ) throws -> (src: FilePath, srcDirectory: FilePath, dst: FilePath, dstDirectory: FilePath) {
        switch position {
            case .root:
                let src = try workspace.makeFixture(
                    at: "src",
                    [
                        "file.txt": .file(contents: "src contents")
                    ]
                )
                let dst = try workspace.makeDirectory(at: "dst")
                return (src, src, dst, dst)
            case .nested:
                let src = try workspace.makeFixture(
                    at: "src",
                    [
                        "sub": [
                            "file.txt": .file(contents: "src contents")
                        ]
                    ]
                )
                let dst = try workspace.makeFixture(at: "dst", ["sub": [:]])
                return (src, src.appending("sub"), dst, dst.appending("sub"))
        }
    }


    /// `metadataCopyOptions` with each mode that lacks some of the owner bits a merge needs, at each position: no
    /// write, no read, no search, and none of them.
    static func mergesLackingOwnerBits(
        with metadataCopyOptions: [FileOperationOptions.MetadataCopyOptions]
    ) -> [(FileOperationOptions.MetadataCopyOptions, FilePermissions, DirectoryPosition)] {
        let modes = [0o555, 0o300, 0o600, 0o000].map { FilePermissions(rawValue: $0) }
        return metadataCopyOptions.flatMap { options in
            modes.flatMap { mode in DirectoryPosition.allCases.map { (options, mode, $0) } }
        }
    }


    /// An empty directory of another user that the process can read, and whose owner and group it is refused when
    /// giving them to an item, cancelling the test when there is none. A copy of it has only its root to report.
    /// Debian and Ubuntu have an empty set-GID one, which comes first.
    ///
    /// Only directories in a group `isSuitableGroup` accepts are taken. The root:admin ones of Darwin come last.
    ///
    /// It is only ever a source. Probes the workspace as `requireOwnerNotAssignable(ofItemAt:in:)` does, so call
    /// it at most once per test.
    private func requireEmptyDirectoryOfAnotherUser(
        whereGroup isSuitableGroup: (PlatformIdentity.RawID) -> Bool = { _ in true }
    ) throws -> FilePath {
        let directory = try CopyTests.requireReadableItemOfAnotherUser(
            among: [
                "/var/local", "/mnt", "/srv", "/media", "/private/var/empty", "/var/empty",
                "/Library/Image Capture/Devices", "/private/var/db/diagnostics/logd",
                "/private/var/db/diagnostics/HighVolume",
            ],
            where: { candidate in
                let attributes = try? FileManager.default.attributesOfItem(atPath: candidate.string)
                guard
                    attributes?[.type] as? FileAttributeType == .typeDirectory,
                    (try? FileManager.default.contentsOfDirectory(atPath: candidate.string).isEmpty) == true,
                    let group = try? security(of: candidate).group.rawId
                else { return false }
                return isSuitableGroup(group)
            }
        )
        try Support.requireOwnerNotAssignable(ofItemAt: directory, in: workspace)
        return directory
    }


    /// Makes the directory at `itemPath` in `workspace`, cancelling the test unless it inherits a set-group-ID bit
    /// in a group the process is not in. The process cannot give an item such a bit itself, the kernel drops it,
    /// so only a Linux workspace under a set-GID parent that root has prepared gives one (the manual flow of
    /// `TESTING.md`), and there every new directory inherits the bit.
    ///
    /// The directory is made with mkdir and `mode`, which the umask filters.
    private static func requireSetGIDDirectoryInForeignGroup(
        at itemPath: FilePath,
        in workspace: Support.Workspace,
        mode: FilePermissions = .init(rawValue: 0o777)
    ) throws -> FilePath {
        let directory = workspace.path(itemPath)
        try #require(directory.withPlatformString { mkdir($0, mode.rawValue) } == 0)
        let security = try Support.ItemMetadata.captureSecurity(at: directory)
        if try geteuid() == 0
            || CopyTests.memberGroups().contains(security.group.rawId)
            || !security.permissions.contains(.setGroupID)
        {
            try Test.cancel("Requires a workspace under a set-GID parent in a group the process is not in")
        }
        return directory
    }

}



// MARK: - New directories

extension FileSystemAPITests.CopyTests.DirPermissionAndOwnershipCopyTests {

    @Test
    func `Copies exact directory permissions`() throws {

        // 0o777 proves the explicit chmod after mkdir: the umask would filter the
        // group/other write bits at creation.
        let permissions = FilePermissions(rawValue: 0o777)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents")
            ]
        )
        try setPermissions(permissions, at: src)
        let dst = workspace.path("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: workspace.root)

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try security(of: dst).permissions == permissions.union(inheritedBit))

    }


    @Test
    func `Copies an r-x source tree with exact final modes`() throws {

        // Companion of `Copies a read-only source tree with exact final modes` in the
        // Directory suite, which pins the owner-only 0o500 variant.
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = workspace.path("dst")
        try setPermissions(.init(rawValue: 0o444), at: src.appending("file.txt"))
        try setPermissions(.init(rawValue: 0o555), at: src.appending("sub"))
        try setPermissions(.init(rawValue: 0o555), at: src)
        // The copied directories end up write-protected as well; restore everything so
        // the workspace can be cleaned up even when an assertion fails.
        defer { makeRemovable(src, src.appending("sub"), dst, dst.appending("sub")) }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: workspace.root)

        try fileSystem.copyItem(at: src, to: dst)

        // The new directories also keep the set-GID bit they inherit, which the r-x source does not have
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies([
            "": .copiedItem.excluding(.permissions),
            "sub": .copiedItem.excluding(.permissions),
        ])
        try Support.expectTree(at: dst, matches: expectation)
        let dirPermissions = FilePermissions(rawValue: 0o555).union(inheritedBit)
        #expect(try security(of: dst).permissions == dirPermissions)
        #expect(try security(of: dst.appending("sub")).permissions == dirPermissions)

    }


    @Test(arguments: [
        .init(rawValue: 0o2775), .init(rawValue: 0o4755), .init(rawValue: 0o6755), .init(rawValue: 0o3775),
    ] as [FilePermissions])
    func `Permissions alone copy a directory mode without its set-ID bits`(srcPermissions: FilePermissions) throws {

        let src = try workspace.makeDirectory(at: "src")
        try setPermissions(srcPermissions, at: src)
        let dst = workspace.path("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: workspace.root)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst).permissions == srcPermissions.subtracting([.setUserID, .setGroupID]).union(inheritedBit))

    }


    @Test(arguments: [
        .init(rawValue: 0o2775), .init(rawValue: 0o4755), .init(rawValue: 0o6755), .init(rawValue: 0o3775),
    ] as [FilePermissions])
    func `Permissions with ownership copy the whole mode of a directory whose owner and group are kept`(
        srcPermissions: FilePermissions
    ) throws {

        // A new directory gets the owner and group of its source here, so there is nothing to chown
        let src = try workspace.makeDirectory(at: "src")
        try setPermissions(srcPermissions, at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        #expect(try security(of: dst).permissions == srcPermissions)

    }


    // Darwin clears the set-ID bits of a directory on any chown, so they have to come after it.
    @Test
    func `A directory takes the group of its source and then its set-GID bit`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(group: group, at: src)
        try setPermissions(.init(rawValue: 0o2775), at: src)
        let srcSecurity = try security(of: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.group == srcSecurity.group)
        #expect(dstSecurity.permissions == srcSecurity.permissions)

    }


    // A new directory there starts in a group the process is not in: a chmod before the chown would lose set-GID
    // to that group, and the chown would then clear set-UID.
    @Test
    func `A directory copied into a group the process is not in takes the group of its source before its set-ID bits`() throws {

        let foreignGroupWorkspace = try CopyTests.requireWorkspaceInForeignGroup()
        let src = try workspace.makeDirectory(at: "src")
        // The effective group, in case a new item of the workspace gets another one
        try setOwnership(group: PlatformIdentity(rawId: getegid(), platformKind: .group), at: src)
        try setPermissions(.init(rawValue: 0o6775), at: src)
        let srcSecurity = try security(of: src)
        let dst = foreignGroupWorkspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.group == srcSecurity.group)
        #expect(dstSecurity.permissions == srcSecurity.permissions)

    }


    // The owner is the source's and its group is refused. A set-UID bit would let the group of the copy act as that
    // owner, so it stays out.
    @Test
    func `A setuid directory whose group cannot be copied is copied without the bit and reported for its ownership`() throws {

        let foreignGroupWorkspace = try CopyTests.requireWorkspaceInForeignGroup()
        let src = try foreignGroupWorkspace.makeDirectory(at: "src")
        // Only set-UID, the kernel drops a set-GID bit in a group the process is not in
        try setPermissions(.init(rawValue: 0o4755), at: src)
        try #require(try CopyTests.memberGroups().contains(security(of: workspace.root).group.rawId))
        let dst = workspace.path("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: workspace.root)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.owner.rawId == geteuid())
        #expect(dstSecurity.permissions == FilePermissions(rawValue: 0o755).union(inheritedBit))

    }


    @Test
    func `A tree takes the group of its source`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "link": .symlink(target: "file.txt"),
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ],
            ]
        )
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        // The root and the inner file keep the group a new item gets, so each item has to get its own
        for item in [src.appending("file.txt"), src.appending("link"), src.appending("sub")] {
            try setOwnership(group: group, at: item)
        }
        let dst = workspace.path("dst")
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    @Test
    func `Root copies a tree of foreign owners, groups and modes`() throws {

        let foreignIdentity = try CopyTests.requireRootAndForeignIdentity()
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "link": .symlink(target: "file.txt"),
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ],
            ]
        )
        for item in [
            src, src.appending("file.txt"), src.appending("link"), src.appending("sub"), src.appending("sub/inner.txt"),
        ] {
            try setOwnership(owner: foreignIdentity.owner, group: foreignIdentity.group, at: item)
        }
        try setPermissions(.init(rawValue: 0o2775), at: src)
        try setPermissions(.init(rawValue: 0o4755), at: src.appending("file.txt"))
        try setPermissions(.init(rawValue: 0o640), at: src.appending("sub/inner.txt"))
        try setPermissions(.init(rawValue: 0o500), at: src.appending("sub"))
        let dst = workspace.path("dst")
        defer { makeRemovable(src.appending("sub"), dst.appending("sub")) }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)

    }


    // The mode a new directory is made with depends on the umask, so a copy without any metadata gives it.
    @Test
    func `Ownership alone leaves a new directory the mode it is created with`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(group: group, at: src)
        try setPermissions(.init(rawValue: 0o700), at: src)
        let creationOracle = workspace.path("creation-oracle")
        try fileSystem.copyItem(at: src, to: creationOracle, options: .init(metadataCopyOptions: []))
        let creationPermissions = try security(of: creationOracle).permissions
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: [.ownership]))

        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.group == group)
        #expect(dstSecurity.permissions == creationPermissions)

    }


    @Test
    func `Permissions alone keep the set-GID bit a new directory inherits`() throws {

        let parent = try workspace.makeDirectory(at: "parent")
        try setPermissions(.init(rawValue: 0o2775), at: parent)
        let src = try workspace.makeDirectory(at: "src")
        let srcPermissions = FilePermissions(rawValue: 0o755)
        try setPermissions(srcPermissions, at: src)
        let dst = parent.appending("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: parent)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .default))

        #expect(try security(of: dst).permissions == srcPermissions.union(inheritedBit))

    }


    // Without `.permissions` the mode of the source is not written, and set-ID bits a chown clears are put back.
    // Only Linux gives the new directory the bit, and its chown keeps it.
    @Test
    func `Ownership alone keeps the set-GID bit a new directory inherits`() throws {

        let parent = try workspace.makeDirectory(at: "parent")
        try setPermissions(.init(rawValue: 0o2775), at: parent)
        let src = try workspace.makeDirectory(at: "src")
        // Root hands it over to another owner as well
        let srcIdentity = if geteuid() == 0 {
            try CopyTests.requireRootAndForeignIdentity()
        } else {
            try (owner: security(of: src).owner, group: Support.requireReplacementGroup(excluding: security(of: src).group.rawId))
        }
        try setOwnership(owner: srcIdentity.owner, group: srcIdentity.group, at: src)
        let srcSecurity = try security(of: src)
        let dst = parent.appending("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: parent)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: [.ownership]))

        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.ownership == srcSecurity.ownership)
        #expect(dstSecurity.permissions.intersection(.setGroupID) == inheritedBit)

    }

}



// MARK: - Existing directories

extension FileSystemAPITests.CopyTests.DirPermissionAndOwnershipCopyTests {

    // Any write, even of the same value, moves the status-change time; a coarse clock may hide one, but not
    // report one falsely. `.default` is left out, since its times move it too. With set-GID on both, a needless
    // chown would also clear the bit on Darwin.
    @Test(arguments: [[.permissions], [.permissions, .ownership], [.ownership]] as [FileOperationOptions.MetadataCopyOptions])
    func `Merging into a directory with the ownership and mode of its source writes nothing`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let src = try workspace.makeDirectory(at: "src")
        let dst = try workspace.makeDirectory(at: "dst")
        for item in [src, dst] {
            try setPermissions(.init(rawValue: 0o2755), at: item)
        }
        let dstSecurity = try security(of: dst)
        try #require(try security(of: src) == dstSecurity)
        let dstStatusChangeTime = try Support.ItemMetadata.Times.capture(at: dst).statusChange

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: metadataCopyOptions))

        #expect(try Support.ItemMetadata.Times.capture(at: dst).statusChange == dstStatusChangeTime)
        #expect(try security(of: dst) == dstSecurity)

    }


    @Test
    func `A merge with permissions alone keeps the set-ID bits of the existing directory`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try setPermissions(.init(rawValue: 0o755), at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(.init(rawValue: 0o2775), at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst).permissions == .init(rawValue: 0o2755))

    }


    @Test(arguments: [.init(rawValue: 0o755), .init(rawValue: 0o4755)] as [FilePermissions])
    func `A merge with ownership replaces the set-ID bits of the existing directory with those of its source`(
        srcPermissions: FilePermissions
    ) throws {

        // Both have the owner and group a new item gets, so the source's are those of the directory
        let src = try workspace.makeDirectory(at: "src")
        try setPermissions(srcPermissions, at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(.init(rawValue: 0o2775), at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        #expect(try security(of: dst).permissions == srcPermissions)

    }


    // The copy adds the owner bits it needs to write the entries and takes them back unless it writes the mode of the
    // source. Its entries are looked for once the directory is searchable again.
    @Test(arguments: mergesLackingOwnerBits(with: [[.ownership], .all]))
    func `A merged directory lacking owner bits gets its entries and the group of its source, and its own mode back unless permissions are copied`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions,
        dstPermissions: FilePermissions,
        position: DirectoryPosition
    ) throws {

        let (src, srcDirectory, dst, dstDirectory) = try makeMerge(at: position)
        let group = try Support.requireReplacementGroup(excluding: security(of: srcDirectory).group.rawId)
        try setOwnership(group: group, at: srcDirectory)
        let srcPermissions = FilePermissions(rawValue: 0o755)
        try setPermissions(srcPermissions, at: srcDirectory)
        try setPermissions(dstPermissions, at: dstDirectory)
        defer { makeRemovable(dstDirectory) }

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: metadataCopyOptions)
        )

        let dstSecurity = try security(of: dstDirectory)
        let expectedPermissions = metadataCopyOptions.contains(.permissions) ? srcPermissions : dstPermissions
        #expect(dstSecurity.permissions == expectedPermissions)
        #expect(dstSecurity.group == group)
        try setPermissions(.init(rawValue: 0o755), at: dstDirectory)
        try Support.expectItemExistNoFollow(at: dstDirectory.appending("file.txt"))

    }


    // As with an overwrite, the copy adds the owner bits it needs to write the entries and takes them back. Its entries
    // are looked for once the directory is searchable again.
    @Test(arguments: mergesLackingOwnerBits(with: [.default, .all]))
    func `A directory lacking owner bits skipped as an existing target gets its entries and keeps its ownership and mode`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions,
        dstPermissions: FilePermissions,
        position: DirectoryPosition
    ) throws {

        let (src, srcDirectory, dst, dstDirectory) = try makeMerge(at: position)
        let group = try Support.requireReplacementGroup(excluding: security(of: srcDirectory).group.rawId)
        try setOwnership(group: group, at: srcDirectory)
        try setPermissions(.init(rawValue: 0o755), at: srcDirectory)
        try setPermissions(dstPermissions, at: dstDirectory)
        defer { makeRemovable(dstDirectory) }
        let dstSecurity = try security(of: dstDirectory)

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .skip, metadataCopyOptions: metadataCopyOptions)
        )

        #expect(try security(of: dstDirectory) == dstSecurity)
        try setPermissions(.init(rawValue: 0o755), at: dstDirectory)
        try Support.expectItemExistNoFollow(at: dstDirectory.appending("file.txt"))

    }


    #if canImport(Darwin) || os(FreeBSD)
    // The copy can neither open the directory to search it nor add the owner bits, which uchg refuses. It leaves the
    // directory as it is, including its status-change time, and does not try any entry in it.
    @Test(arguments: DirectoryPosition.allCases, [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption])
    func `An existing directory that can neither be searched nor be given the owner bits is reported for its contents and keeps its mode and flags`(
        position: DirectoryPosition,
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        try Support.requirePermissionChecksEnforced()
        let (src, _, dst, dstDirectory) = try makeMerge(at: position)
        try setPermissions(.init(rawValue: 0o600), at: dstDirectory)
        let immutable = PlatformFileAttributes.bsd(.isUserImmutable).rawValue
        try #require(dstDirectory.withPlatformString { chflags($0, immutable) } == 0)
        defer {
            _ = dstDirectory.withPlatformString { chflags($0, 0) }
            makeRemovable(dstDirectory)
        }
        let dstPermissions = try security(of: dstDirectory).permissions
        let dstAttributes = try Support.ItemMetadata.captureAttributes(at: dstDirectory)
        let dstStatusChangeTime = try Support.ItemMetadata.Times.capture(at: dstDirectory).statusChange

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: existingTarget),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        let directoryPath = FilePath(position == .root ? "" : "sub")
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [(directoryPath, .copyContents, .permissionDenied)]
        )
        #expect(try security(of: dstDirectory).permissions == dstPermissions)
        #expect(try Support.ItemMetadata.captureAttributes(at: dstDirectory) == dstAttributes)
        #expect(try Support.ItemMetadata.Times.capture(at: dstDirectory).statusChange == dstStatusChangeTime)

    }
    #endif


    // Darwin clears the bit with the chown, so it has to be written back from the mode read before.
    @Test
    func `Ownership alone keeps the set-GID bit of a merged directory whose group changes`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(group: group, at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        let dstPermissions = FilePermissions(rawValue: 0o2775)
        try setPermissions(dstPermissions, at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: [.ownership]))

        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.permissions == dstPermissions)
        #expect(dstSecurity.group == group)

    }


    @Test
    func `Root hands a merged directory over to the owner and group of its source`() throws {

        let foreignIdentity = try CopyTests.requireRootAndForeignIdentity()
        let src = try workspace.makeDirectory(at: "src")
        try setOwnership(owner: foreignIdentity.owner, group: foreignIdentity.group, at: src)
        let srcPermissions = FilePermissions(rawValue: 0o755)
        try setPermissions(srcPermissions, at: src)
        let srcSecurity = try security(of: src)
        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(.init(rawValue: 0o2775), at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.ownership == srcSecurity.ownership)
        #expect(dstSecurity.permissions == srcPermissions)

    }

}



// MARK: - Directories of another user

extension FileSystemAPITests.CopyTests.DirPermissionAndOwnershipCopyTests {

    @Test
    func `A directory of another user is copied and reported for its ownership at its root`() throws {

        let src = try requireEmptyDirectoryOfAnotherUser()
        let srcPermissions = try security(of: src).permissions
        let dst = workspace.path("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: workspace.root)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.owner.rawId == geteuid())
        #expect(dstSecurity.permissions == srcPermissions.subtracting([.setUserID, .setGroupID]).union(inheritedBit))

    }


    // Without the owner and group of the source, the set-ID bits of the directory stay in place of the source's.
    @Test
    func `A merged directory keeps its own set-GID bit when the ownership of its source cannot be copied`() throws {

        let src = try requireEmptyDirectoryOfAnotherUser()
        let srcPermissions = try security(of: src).permissions
        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(.init(rawValue: 0o2775), at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        #expect(try security(of: dst).permissions == srcPermissions.subtracting([.setUserID, .setGroupID]).union(.setGroupID))

    }


    // The group of the source is written and its owner refused. On Darwin that chown clears the set-ID bits of the
    // directory, so its own set-GID bit has to come from the mode read before the chown.
    @Test
    func `A merged directory keeps its own set-GID bit when only the group of its source can be copied`() throws {

        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(.init(rawValue: 0o2775), at: dst)
        let dstGroup = try security(of: dst).group.rawId
        let memberGroups = try CopyTests.memberGroups()
        let src = try requireEmptyDirectoryOfAnotherUser(whereGroup: { $0 != dstGroup && memberGroups.contains($0) })
        let srcSecurity = try security(of: src)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.operationNotPermitted] as [SystemErrorCode?])
        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.owner.rawId == geteuid())
        #expect(dstSecurity.group == srcSecurity.group)
        #expect(dstSecurity.permissions == srcSecurity.permissions.subtracting([.setUserID, .setGroupID]).union(.setGroupID))

    }


    // The owner and group are reported only once the mode is written, so the abort comes after it.
    @Test
    func `Aborting on the ownership of a directory still gives it the mode of its source without its set-ID bits`() throws {

        let src = try requireEmptyDirectoryOfAnotherUser()
        let srcPermissions = try security(of: src).permissions
        let dst = workspace.path("dst")
        let inheritedBit = try CopyTests.inheritedSetGIDBit(in: workspace.root)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(metadataCopyOptions: .all),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .permissionDenied)
        #expect(error?.operation == .copy(srcPath: src, dstPath: dst))
        try Support.expectItemExistNoFollow(at: dst)
        #expect(try security(of: dst).permissions == srcPermissions.subtracting([.setUserID, .setGroupID]).union(inheritedBit))

    }

}



// MARK: - Aborts

extension FileSystemAPITests.CopyTests.DirPermissionAndOwnershipCopyTests {

    // A FIFO cannot be copied, which aborts the copy with the directory still on the stack.
    @Test
    func `An abort gives a new directory its group and then its mode`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try workspace.makeFifo(at: src.appending("fifo"))
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(group: group, at: src)
        try setPermissions(.init(rawValue: 0o2775), at: src)
        let srcSecurity = try security(of: src)
        let dst = workspace.path("dst")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(metadataCopyOptions: .all),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .unsupported)
        let dstSecurity = try security(of: dst)
        #expect(dstSecurity.group == srcSecurity.group)
        #expect(dstSecurity.permissions == srcSecurity.permissions)

    }


    // The source is in another group, which a commit would give the directory. 0o500 gets the owner bits added
    // for the copy, which the abort takes back.
    @Test(arguments: [.init(rawValue: 0o500), .init(rawValue: 0o755), .init(rawValue: 0o2755)] as [FilePermissions])
    func `An abort leaves a merged directory without permissions with its own group and mode`(
        dstPermissions: FilePermissions
    ) throws {

        let src = try workspace.makeDirectory(at: "src")
        try workspace.makeFifo(at: src.appending("fifo"))
        let group = try Support.requireReplacementGroup(excluding: security(of: src).group.rawId)
        try setOwnership(group: group, at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        try setPermissions(dstPermissions, at: dst)
        defer { makeRemovable(dst) }
        let dstSecurity = try security(of: dst)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(metadataCopyOptions: [.ownership]),
                errorStrategy: .abortOnError
            )
        }

        #expect(error?.kind == .unsupported)
        #expect(try security(of: dst) == dstSecurity)

    }

}



// MARK: - A set-GID directory in a group the process is not in

// These run only under a set-GID parent in a group the process is not in, which root prepares in a manual flow of
// `TESTING.md` that selects them by `group the process is not in`; elsewhere
// `requireSetGIDDirectoryInForeignGroup(at:in:)` cancels them. Every new directory there inherits the bit, which
// the process could not write itself. The existing directories and the sources are made with mkdir in that flow,
// and their modes are read back rather than assumed from a umask.
extension FileSystemAPITests.CopyTests.DirPermissionAndOwnershipCopyTests {

    // Made the same way, the source has the mode the new directory comes out of mkdir with.
    @Test
    func `A new directory in a set-GID parent of a group the process is not in keeps the inherited bit when its mode needs no chmod`() throws {

        let src = try Self.requireSetGIDDirectoryInForeignGroup(at: "src", in: workspace)
        let srcPermissions = try security(of: src).permissions
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst).permissions == srcPermissions)

    }


    // The chmod that writes the bits the umask took drops the inherited bit, which the kernel added anyway.
    @Test
    func `A new directory in a set-GID parent of a group the process is not in loses the inherited bit without a report`() throws {

        let src = try Self.requireSetGIDDirectoryInForeignGroup(at: "src", in: workspace)
        // The copy makes the directory with 0o777 as well
        if try security(of: src).permissions.isSuperset(of: .init(rawValue: 0o777)) {
            try Test.cancel("The umask leaves a new directory all of 0o777, so it needs no chmod")
        }
        let srcPermissions = FilePermissions(rawValue: 0o777)
        try setPermissions(srcPermissions, at: src)
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst).permissions == srcPermissions)

    }


    // The kernel drops the bit without an error, so the report has no system code.
    @Test
    func `A merge with permissions alone into a set-GID directory of a group the process is not in loses the bit and is reported`() throws {

        let dst = try Self.requireSetGIDDirectoryInForeignGroup(at: "dst", in: workspace)
        let srcPermissions = FilePermissions(rawValue: 0o700)
        if try security(of: dst).permissions.subtracting(.setGroupID) == srcPermissions {
            try Test.cancel("The umask leaves the existing directory the mode of the source")
        }
        let src = try workspace.makeDirectory(at: "src")
        try setPermissions(srcPermissions, at: src)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyPermissions, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [nil] as [SystemErrorCode?])
        #expect(try security(of: dst).permissions == srcPermissions)

    }


    // Any write moves the status-change time, and a chmod would drop the bit for good.
    @Test(arguments: [true, false] as [Bool])
    func `Merging into a set-GID directory of a group the process is not in writes nothing when at most that bit differs`(
        srcHasBit: Bool
    ) throws {

        let dst = try Self.requireSetGIDDirectoryInForeignGroup(at: "dst", in: workspace)
        let dstPermissions = try security(of: dst).permissions
        // Made the same way, the source has the mode of the existing directory, the bit included
        let src = try workspace.makeDirectory(at: "src")
        let srcPermissions = srcHasBit ? dstPermissions : dstPermissions.subtracting(.setGroupID)
        if !srcHasBit {
            try setPermissions(srcPermissions, at: src)
        }
        try #require(try security(of: src).permissions == srcPermissions)
        let dstStatusChangeTime = try Support.ItemMetadata.Times.capture(at: dst).statusChange

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.permissions]),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst).permissions == dstPermissions)
        #expect(try Support.ItemMetadata.Times.capture(at: dst).statusChange == dstStatusChangeTime)

    }


    // The new directory gets the owner and group of its source without a chown, so the set-GID bit of the source is
    // to be written, and the kernel drops it without an error.
    @Test
    func `A set-GID directory with the ownership of its source copied into a group the process is not in loses the bit and is reported`() throws {

        let src = try Self.requireSetGIDDirectoryInForeignGroup(at: "src", in: workspace)
        let srcPermissions = try security(of: src).permissions
        // The copy makes the directory with 0o700, which needs no chmod when the source has no more
        if srcPermissions.subtracting(.setGroupID) == .init(rawValue: 0o700) {
            try Test.cancel("The umask leaves a new directory no more than 0o700, so it needs no chmod")
        }
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyPermissions, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [nil] as [SystemErrorCode?])
        #expect(try security(of: dst).permissions == srcPermissions.subtracting(.setGroupID))

    }


    // Only a member may add u+rwx to a set-GID directory, a chmod from outside its group drops the bit for good. So
    // the read-only directory is left as it is, and with no entries to write nothing needs that access.
    @Test(arguments: [[.permissions], [.permissions, .ownership], [.ownership]] as [FileOperationOptions.MetadataCopyOptions])
    func `Merging into a read-only set-GID directory of a group the process is not in writes nothing`(
        metadataCopyOptions: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let dst = try Self.requireSetGIDDirectoryInForeignGroup(at: "dst", in: workspace, mode: .init(rawValue: 0o555))
        defer { makeRemovable(dst) }
        // Made the same way, the source has the mode, owner and group of the existing directory
        let src = try Self.requireSetGIDDirectoryInForeignGroup(at: "src", in: workspace, mode: .init(rawValue: 0o555))
        defer { makeRemovable(src) }
        let dstSecurity = try security(of: dst)
        try #require(try security(of: src) == dstSecurity)
        let dstStatusChangeTime = try Support.ItemMetadata.Times.capture(at: dst).statusChange

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: metadataCopyOptions),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try security(of: dst) == dstSecurity)
        #expect(try Support.ItemMetadata.Times.capture(at: dst).statusChange == dstStatusChangeTime)

    }

}

#endif
