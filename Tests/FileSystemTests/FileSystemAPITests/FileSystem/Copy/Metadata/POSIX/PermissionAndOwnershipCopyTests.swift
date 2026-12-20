#if !canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("POSIX permissions and ownership")
    struct PermissionAndOwnershipCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.PermissionAndOwnershipCopyTests {

    /// The kind of a system item of another user that a test copies.
    enum SystemItemKind {
        case file
        case link
    }


    /// Sets the mode of the item at `path`, requiring that it takes: the kernel may drop a set-group-ID bit without
    /// an error. A change of owner or group may take the set-ID bits away again, so this goes after it.
    private func setPermissions(_ permissions: FilePermissions, at path: FilePath) throws {
        let result = path.withPlatformString { chmod($0, permissions.rawValue) }
        let error = errno
        #if os(FreeBSD) || os(OpenBSD)
        if result != 0, error == EFTYPE {
            try Test.cancel("Only root may give a file the sticky bit here")
        }
        #endif
        try #require(result == 0, "chmod failed with errno \(error)")
        try #require(try Support.ItemMetadata.captureSecurity(at: path).permissions == permissions)
    }


    #if canImport(Darwin) || os(FreeBSD)
    /// Sets the mode of the symbolic link at `path` itself, requiring that it takes.
    private func setLinkPermissions(_ permissions: FilePermissions, at path: FilePath) throws {
        let result = path.withPlatformString { lchmod($0, permissions.rawValue) }
        let error = errno
        try #require(result == 0, "lchmod failed with errno \(error)")
        try #require(try Support.ItemMetadata.captureSecurity(at: path).permissions == permissions)
    }
    #endif


    /// Gives the item at `path` itself `owner` and `group`, leaving one that is `nil` as it is.
    private func setOwnership(owner: PlatformIdentity? = nil, group: PlatformIdentity?, at path: FilePath) throws {
        let result = path.withPlatformString { lchown($0, owner?.rawId ?? .max, group?.rawId ?? .max) }
        let error = errno
        try #require(result == 0, "lchown failed with errno \(error)")
    }


    /// Returns the first of `candidates` that is of type `type`, belongs to another user and suits the test, as
    /// `CopyTests.requireReadableItemOfAnotherUser(among:where:)` does.
    ///
    /// On Darwin, where the copy writes extended attributes, the item has none: some may not be written, such as
    /// `com.apple.rootless` of the links in `/`, which would be reported besides the owner and group.
    private func requireSystemItemOfAnotherUser(
        _ type: FileType,
        among candidates: [FilePath],
        where isSuitable: (FilePath) -> Bool = { _ in true }
    ) throws -> FilePath {
        try CopyTests.requireReadableItemOfAnotherUser(
            among: candidates,
            where: { candidate in
                guard (try? Stat(candidate, followTargetSymlink: false))?.type == type else { return false }
                #if canImport(Darwin)
                guard candidate.withPlatformString({ listxattr($0, nil, 0, XATTR_NOFOLLOW) }) == 0 else {
                    return false
                }
                #endif
                return isSuitable(candidate)
            }
        )
    }


    /// Returns a system item of `kind` that belongs to another user, whose owner the process may not give an
    /// item, cancelling the test when there is none.
    private func requireItemOfAnotherUser(_ kind: SystemItemKind) throws -> FilePath {
        let (type, candidates) = switch kind {
            case .file:
                (.regular, ["/private/etc/hosts", "/etc/passwd", "/etc/hostname", "/system/etc/hosts"])
            // Links of root: in /private/etc on Darwin, those of the merged /usr in / on Linux, /etc on Android
            case .link:
                (.symbolicLink, ["/private/etc/localtime", "/private/etc/resolv.conf", "/bin", "/sbin", "/lib", "/etc"])
        } as (FileType, [FilePath])
        let item = try requireSystemItemOfAnotherUser(type, among: candidates)
        try Support.requireOwnerNotAssignable(ofItemAt: item, in: workspace)
        return item
    }

}



// MARK: - Own files

extension FileSystemAPITests.CopyTests.PermissionAndOwnershipCopyTests {

    // 0o666 proves the final permission write: with any common umask the destination
    // file cannot have been created with the group/other write bits already set.
    @Test(arguments: [.init(rawValue: 0o600), .init(rawValue: 0o666)] as [FilePermissions])
    func `Copies exact file permissions`(permissions: FilePermissions) throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setPermissions(permissions, at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try Support.ItemMetadata.captureSecurity(at: dst).permissions == permissions)

    }


    // The set-ID bits stand for the owner and group of the source, which only `.ownership` copies. The sticky bit
    // goes with the permissions.
    @Test(
        arguments: [
            .init(rawValue: 0o4755), .init(rawValue: 0o2755), .init(rawValue: 0o6755), .init(rawValue: 0o7755),
        ] as [FilePermissions]
    )
    func `Permissions alone copy a file mode without its set-ID bits`(permissions: FilePermissions) throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setPermissions(permissions, at: src)
        let dst = workspace.path("dst.txt")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        let dstPermissions = try Support.ItemMetadata.captureSecurity(at: dst).permissions
        #expect(dstPermissions == permissions.subtracting([.setUserID, .setGroupID]))

    }


    // The copy is made next to its source, so it gets the owner and group of the source without a chown.
    @Test(
        arguments: [
            .init(rawValue: 0o4755), .init(rawValue: 0o2755), .init(rawValue: 0o6755), .init(rawValue: 0o7755),
            .init(rawValue: 0o1755),
        ] as [FilePermissions]
    )
    func `Permissions with ownership copy the whole mode of a file whose owner and group are kept`(
        permissions: FilePermissions
    ) throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setPermissions(permissions, at: src)
        let dst = workspace.path("dst.txt")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        #expect(try Support.ItemMetadata.captureSecurity(at: dst).permissions == permissions)

    }


    // A change of group clears the set-ID bits of a file, so they have to come after it.
    @Test(arguments: [.init(rawValue: 0o2755), .init(rawValue: 0o6755)] as [FilePermissions])
    func `A file takes the group of its source and then its set-ID bits`(permissions: FilePermissions) throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        let group = try Support.requireReplacementGroup(
            excluding: Support.ItemMetadata.captureSecurity(at: src).group.rawId
        )
        try setOwnership(group: group, at: src)
        try setPermissions(permissions, at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.group == group)
        #expect(dstSecurity.permissions == permissions)

    }


    // A chmod in the group the copy is created with would drop the set-group-ID bit, and the chown after it would
    // clear the set-user-ID bit as well.
    @Test
    func `A file copied into a group the process is not in takes the group of its source before its set-ID bits`() throws {

        let foreignGroupWorkspace = try CopyTests.requireWorkspaceInForeignGroup()
        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        // New items may be in the foreign group here too (a set-GID parent on Linux)
        let group = PlatformIdentity(rawId: getegid(), platformKind: .group)
        try setOwnership(group: group, at: src)
        let permissions = FilePermissions(rawValue: 0o6755)
        try setPermissions(permissions, at: src)
        let dst = foreignGroupWorkspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.group == group)
        #expect(dstSecurity.permissions == permissions)

    }


    // The owner is the source's and its group is refused. The set-UID bit would let the group of the copy run it as
    // that owner, so it stays out.
    @Test
    func `A setuid file whose group cannot be copied is copied without the bit and reported for its ownership`() throws {

        let foreignGroupWorkspace = try CopyTests.requireWorkspaceInForeignGroup()
        let src = try foreignGroupWorkspace.makeFile(at: "src.txt", contents: "contents")
        // Only set-UID, the kernel drops a set-GID bit in a group the process is not in
        try setPermissions(.init(rawValue: 0o4750), at: src)
        try #require(try CopyTests.memberGroups().contains(Support.ItemMetadata.captureSecurity(at: workspace.root).group.rawId))
        let dst = workspace.path("dst.txt")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.owner.rawId == geteuid())
        #expect(dstSecurity.permissions == FilePermissions(rawValue: 0o750))

    }


    @Test
    func `Ownership alone writes no mode`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        let group = try Support.requireReplacementGroup(
            excluding: Support.ItemMetadata.captureSecurity(at: src).group.rawId
        )
        try setOwnership(group: group, at: src)
        try setPermissions(.init(rawValue: 0o4755), at: src)
        // Without the mode the copy keeps the one it is created with, which depends on the umask
        let oracle = workspace.path("oracle.txt")
        try fileSystem.copyItem(at: src, to: oracle, options: .init(metadataCopyOptions: []))
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: [.ownership]))

        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.group == group)
        #expect(try dstSecurity.permissions == Support.ItemMetadata.captureSecurity(at: oracle).permissions)

    }

}



// swift-testing has no exit tests on iOS, tvOS, watchOS, visionOS, Android or WASI.
#if !(os(iOS) || os(tvOS) || os(watchOS) || os(visionOS) || os(Android) || os(WASI))
extension FileSystemAPITests.CopyTests.PermissionAndOwnershipCopyTests {

    // Without the permissions the copy keeps the mode it is created with. The umask belongs to the whole process,
    // so the copy runs in the child process of an exit test, which clears it: a common umask such as 022 would
    // give 0o644 and 0o666 the same result. The reference file is made in the same directory, so a default ACL
    // there, which takes the place of the umask on Linux, gives both the same mode.
    @Test
    func `A file copied without permissions gets the mode of a file created with 0o644`() async {

        await #expect(processExitsWith: .success) {
            do {

                let workspace = try Support.Workspace(name: "Copies a file without permissions")
                defer { try? workspace.cleanup() }
                _ = umask(0)

                let src = try workspace.makeFile(at: "src.txt", contents: "contents")
                try #require(src.withPlatformString { chmod($0, 0o750) } == 0)
                let reference = workspace.path("reference.txt")
                let descriptor = reference.withPlatformString {
                    open($0, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
                }
                let error = errno
                try #require(descriptor >= 0, "open failed with errno \(error)")
                close(descriptor)
                let dst = workspace.path("dst.txt")

                try FileSystem().copyItem(at: src, to: dst, options: .init(metadataCopyOptions: []))

                #expect(
                    try Support.ItemMetadata.captureSecurity(at: dst).permissions
                        == Support.ItemMetadata.captureSecurity(at: reference).permissions
                )

            } catch is ExpectationFailedError {
                // The failed `#require` has recorded its issue already.
            } catch {
                Issue.record(error)
            }
        }

    }

}
#endif



// MARK: - Root

extension FileSystemAPITests.CopyTests.PermissionAndOwnershipCopyTests {

    @Test(arguments: [.init(rawValue: 0o6755), .init(rawValue: 0o2750), .init(rawValue: 0o640)] as [FilePermissions])
    func `Root gives a file the owner, group and whole mode of its source`(permissions: FilePermissions) throws {

        let foreignIdentity = try CopyTests.requireRootAndForeignIdentity()
        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setOwnership(owner: foreignIdentity.owner, group: foreignIdentity.group, at: src)
        try setPermissions(permissions, at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.owner == foreignIdentity.owner)
        #expect(dstSecurity.group == foreignIdentity.group)
        #expect(dstSecurity.permissions == permissions)

    }


    @Test
    func `Without the ownership option a copy of another user's file belongs to the process`() throws {

        let foreignIdentity = try CopyTests.requireRootAndForeignIdentity()
        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setOwnership(owner: foreignIdentity.owner, group: foreignIdentity.group, at: src)
        try setPermissions(.init(rawValue: 0o4755), at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .default))

        // The set-user-ID bit would make the copy run as root
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.owner.rawId == geteuid())
        #expect(dstSecurity.permissions == .init(rawValue: 0o755))

    }

}



// MARK: - Items of another user

// The sources are system items, which the tests only read. They cancel for root, which owns them.
extension FileSystemAPITests.CopyTests.PermissionAndOwnershipCopyTests {

    @Test(arguments: [.file, .link] as [SystemItemKind])
    func `An item of another user is copied and reported for its ownership`(kind: SystemItemKind) throws {

        let src = try requireItemOfAnotherUser(kind)
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        try Support.expectItemExistNoFollow(at: dst)
        #expect(try Support.ItemMetadata.captureSecurity(at: dst).owner.rawId == geteuid())

    }


    // The owner is refused and the group is then written alone. What is reported is the refusal of the chown with
    // both fields, not a mismatch read back afterwards.
    @Test
    func `A file of another user in a member group still gets that group`() throws {

        // Not the group a new item of the workspace gets anyway, which is that of the workspace root
        let creationGroup = try Support.ItemMetadata.captureSecurity(at: workspace.root).group.rawId
        let memberGroups = try CopyTests.memberGroups()
        let src = try requireSystemItemOfAnotherUser(
            .regular,
            among: [
                "/var/log/install.log", "/Library/Receipts/InstallHistory.plist",
                "/var/log/apt/term.log", "/var/log/wtmp", "/var/log/lastlog",
            ],
            where: { candidate in
                guard let group = try? Support.ItemMetadata.captureSecurity(at: candidate).group.rawId else {
                    return false
                }
                return group != creationGroup && memberGroups.contains(group)
            }
        )
        try Support.requireOwnerNotAssignable(ofItemAt: src, in: workspace)
        let srcGroup = try Support.ItemMetadata.captureSecurity(at: src).group
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .all),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.operationNotPermitted] as [SystemErrorCode?])
        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.owner.rawId == geteuid())
        #expect(dstSecurity.group == srcGroup)

    }


    // Without `.ownership` the bit is left out as for any file; with it the owner of the source cannot be copied.
    @Test(arguments: [.default, .all] as [MetadataCopyOptions])
    func `A setuid file of another user is copied without the bit`(
        metadataCopyOptions: MetadataCopyOptions
    ) throws {

        let src = try requireSystemItemOfAnotherUser(
            .regular,
            among: ["/usr/bin/su", "/bin/su", "/usr/bin/passwd"],
            where: { (try? Support.ItemMetadata.captureSecurity(at: $0).permissions.contains(.setUserID)) == true }
        )
        if metadataCopyOptions.contains(.ownership) {
            try Support.requireOwnerNotAssignable(ofItemAt: src, in: workspace)
        }
        let srcPermissions = try Support.ItemMetadata.captureSecurity(at: src).permissions
        let dst = workspace.path("dst")

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: metadataCopyOptions),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        if metadataCopyOptions.contains(.ownership) {
            try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyOwnership, .permissionDenied)])
        } else {
            #expect(report == nil)
        }
        let dstPermissions = try Support.ItemMetadata.captureSecurity(at: dst).permissions
        #expect(dstPermissions == srcPermissions.subtracting([.setUserID, .setGroupID]))

    }


    @Test(arguments: [.file, .link] as [SystemItemKind])
    func `Aborting on the ownership of an item of another user leaves no target`(kind: SystemItemKind) throws {

        let src = try requireItemOfAnotherUser(kind)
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

        #expect(error?.kind == .permissionDenied)
        // Neither the target nor the temporary item it was written to
        #expect(try CopyTests.entryCount(of: parent) == 0)

    }

}



// MARK: - Links

extension FileSystemAPITests.CopyTests.PermissionAndOwnershipCopyTests {

    @Test
    func `A copied link takes the group of the link, not of its target`() throws {

        let target = try workspace.makeFile(at: "target.txt", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let linkGroup = try Support.requireReplacementGroup(
            excluding: Support.ItemMetadata.captureSecurity(at: target).group.rawId
        )
        try setOwnership(group: linkGroup, at: link)
        let dst = workspace.path("dst-link")

        try fileSystem.copyItem(at: link, to: dst, options: .init(metadataCopyOptions: .all))

        #expect(try Support.ItemMetadata.captureSecurity(at: dst).group == linkGroup)

    }


    @Test
    func `A link copied through to its target takes the group of the target`() throws {

        let target = try workspace.makeFile(at: "target.txt", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let targetGroup = try Support.requireReplacementGroup(
            excluding: Support.ItemMetadata.captureSecurity(at: link).group.rawId
        )
        try setOwnership(group: targetGroup, at: target)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(
            at: link,
            to: dst,
            followSrcRootSymlink: true,
            options: .init(metadataCopyOptions: .all)
        )

        #expect(try Support.ItemMetadata.captureSecurity(at: dst).group == targetGroup)

    }


    #if canImport(Darwin) || os(FreeBSD)
    // NOTE: Linux symlinks have no permissions of their own; the copy silently
    // skips the chmod there (pinned by the Metadata/Linux group).
    @Test
    func `A link takes the group of its source and then its set-ID bits`() throws {

        let target = try workspace.makeFile(at: "target.txt", contents: "target contents")
        let src = try workspace.makeSymlink(at: "link", pointingTo: target)
        let group = try Support.requireReplacementGroup(
            excluding: Support.ItemMetadata.captureSecurity(at: src).group.rawId
        )
        try setOwnership(group: group, at: src)
        let permissions = FilePermissions(rawValue: 0o6755)
        try setLinkPermissions(permissions, at: src)
        let dst = workspace.path("dst-link")

        try fileSystem.copyItem(at: src, to: dst, options: .init(metadataCopyOptions: .all))

        let dstSecurity = try Support.ItemMetadata.captureSecurity(at: dst)
        #expect(dstSecurity.group == group)
        #expect(dstSecurity.permissions == permissions)

    }


    @Test
    func `Preserves a symlink's own mode`() throws {

        let target = try workspace.makeFile(at: "target.txt", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let permissions = FilePermissions(rawValue: 0o700)
        try setLinkPermissions(permissions, at: link)
        let dst = workspace.path("dst-link")

        try fileSystem.copyItem(at: link, to: dst)

        #expect(try Support.ItemMetadata.captureSecurity(at: dst).permissions == permissions)

    }
    #endif

}

#endif
