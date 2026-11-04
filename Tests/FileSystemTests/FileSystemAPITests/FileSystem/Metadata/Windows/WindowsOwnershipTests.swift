#if canImport(WinSDK)

import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    @Suite("Windows ownership")
    struct WindowsOwnershipTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsOwnershipTests {

    private func captureOwnership(
        at path: FilePath
    ) throws -> Support.ItemMetadata.Security.Ownership {
        try Support.ItemMetadata.captureSecurity(at: path).ownership
    }


    @Test
    func `File ownership query matches Win32`() throws {

        let path = try workspace.makeFile(at: "file")

        let actual = try fileSystem.owner(ofItemAt: path)
        let expected = try captureOwnership(at: path)

        #expect(actual.owner == expected.owner)
        #expect(actual.group == expected.group)

    }


    @Test
    func `Dir ownership query matches Win32`() throws {

        let path = try workspace.makeDirectory(at: "directory")

        let actual = try fileSystem.owner(ofItemAt: path)
        let expected = try captureOwnership(at: path)

        #expect(actual.owner == expected.owner)
        #expect(actual.group == expected.group)

    }


    @Test
    func `Ownership query follows symlinks by default`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let actual = try fileSystem.owner(ofItemAt: link)
        let expected = try captureOwnership(at: target)

        #expect(actual.owner == expected.owner)
        #expect(actual.group == expected.group)

    }


    @Test
    func `No-follow ownership query returns symlink ownership`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let actual = try fileSystem.owner(
            ofItemAt: link,
            followSymlink: false
        )
        let expected = try captureOwnership(at: link)

        #expect(actual.owner == expected.owner)
        #expect(actual.group == expected.group)

    }


    @Test
    func `No-follow ownership query handles dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")

        let actual = try fileSystem.owner(
            ofItemAt: link,
            followSymlink: false
        )
        let expected = try captureOwnership(at: link)

        #expect(actual.owner == expected.owner)
        #expect(actual.group == expected.group)

    }


    @Test
    func `Default ownership query fails for dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.owner(ofItemAt: link)
        }

        #expect(error?.kind == .notFound)

    }


    @Test
    func `Missing ownership query fails`() throws {

        let path = workspace.path("missing")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.owner(ofItemAt: path)
        }

        #expect(error?.kind == .notFound)

    }

}



extension FileSystemAPITests.MetadataTests.WindowsOwnershipTests {

    // NOTE: A meaningful owner change requires a different SID that the current
    // token may assign as an owner. The current user is preferred; an owner-capable
    // group is used only when the current user already owns the item.

    @Test
    func `Setting owner preserves group`() throws {

        let path = try workspace.makeFile(at: "file")
        let ownershipBeforeSet = try captureOwnership(at: path)
        let replacementOwner = try Support.requireReplacementOwner(
            excluding: ownershipBeforeSet.owner.rawId
        )

        try fileSystem.setOwner(
            forItemAt: path,
            owner: replacementOwner,
            group: nil
        )

        let ownershipAfterSet = try captureOwnership(at: path)
        #expect(ownershipAfterSet.owner == replacementOwner)
        #expect(ownershipAfterSet.group == ownershipBeforeSet.group)

    }


    @Test
    func `Setting group preserves owner`() throws {

        let path = try workspace.makeFile(at: "file")
        let ownershipBeforeSet = try captureOwnership(at: path)
        let replacementGroup = try Support.requireReplacementGroup(
            excluding: ownershipBeforeSet.group.rawId
        )

        try fileSystem.setOwner(
            forItemAt: path,
            owner: nil,
            group: replacementGroup
        )

        let ownershipAfterSet = try captureOwnership(at: path)
        #expect(ownershipAfterSet.owner == ownershipBeforeSet.owner)
        #expect(ownershipAfterSet.group == replacementGroup)

    }


    @Test
    func `Setting dir group preserves owner`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        let ownershipBeforeSet = try captureOwnership(at: path)
        let replacementGroup = try Support.requireReplacementGroup(
            excluding: ownershipBeforeSet.group.rawId
        )

        try fileSystem.setOwner(
            forItemAt: path,
            owner: nil,
            group: replacementGroup
        )

        let ownershipAfterSet = try captureOwnership(at: path)
        #expect(ownershipAfterSet.owner == ownershipBeforeSet.owner)
        #expect(ownershipAfterSet.group == replacementGroup)

    }


    @Test
    func `Nil owner and group leave ownership unchanged`() throws {

        let path = try workspace.makeFile(at: "file")
        let ownershipBeforeSet = try captureOwnership(at: path)

        try fileSystem.setOwner(forItemAt: path, owner: nil, group: nil)

        let ownershipAfterSet = try captureOwnership(at: path)
        #expect(ownershipAfterSet.owner == ownershipBeforeSet.owner)
        #expect(ownershipAfterSet.group == ownershipBeforeSet.group)

    }


    @Test
    func `Default ownership set follows symlink`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let targetOwnershipBeforeSet = try captureOwnership(at: target)
        let linkOwnershipBeforeSet = try captureOwnership(at: link)
        let replacementGroup = try Support.requireReplacementGroup(
            excluding: targetOwnershipBeforeSet.group.rawId
        )

        try fileSystem.setOwner(
            forItemAt: link,
            owner: nil,
            group: replacementGroup
        )

        let targetOwnershipAfterSet = try captureOwnership(at: target)
        let linkOwnershipAfterSet = try captureOwnership(at: link)
        #expect(targetOwnershipAfterSet.owner == targetOwnershipBeforeSet.owner)
        #expect(targetOwnershipAfterSet.group == replacementGroup)
        #expect(linkOwnershipAfterSet.owner == linkOwnershipBeforeSet.owner)
        #expect(linkOwnershipAfterSet.group == linkOwnershipBeforeSet.group)

    }


    @Test
    func `No-follow ownership set changes symlink only`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let targetOwnershipBeforeSet = try captureOwnership(at: target)
        let linkOwnershipBeforeSet = try captureOwnership(at: link)
        let replacementGroup = try Support.requireReplacementGroup(
            excluding: linkOwnershipBeforeSet.group.rawId
        )

        try fileSystem.setOwner(
            forItemAt: link,
            owner: nil,
            group: replacementGroup,
            followSymlink: false
        )

        let targetOwnershipAfterSet = try captureOwnership(at: target)
        let linkOwnershipAfterSet = try captureOwnership(at: link)
        #expect(targetOwnershipAfterSet.owner == targetOwnershipBeforeSet.owner)
        #expect(targetOwnershipAfterSet.group == targetOwnershipBeforeSet.group)
        #expect(linkOwnershipAfterSet.owner == linkOwnershipBeforeSet.owner)
        #expect(linkOwnershipAfterSet.group == replacementGroup)

    }


    @Test
    func `No-follow ownership set handles dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")
        let linkOwnershipBeforeSet = try captureOwnership(at: link)
        let replacementGroup = try Support.requireReplacementGroup(
            excluding: linkOwnershipBeforeSet.group.rawId
        )

        try fileSystem.setOwner(
            forItemAt: link,
            owner: nil,
            group: replacementGroup,
            followSymlink: false
        )

        let linkOwnershipAfterSet = try captureOwnership(at: link)
        #expect(linkOwnershipAfterSet.owner == linkOwnershipBeforeSet.owner)
        #expect(linkOwnershipAfterSet.group == replacementGroup)

    }


    @Test
    func `Default ownership set fails for dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")
        let linkOwnershipBeforeSet = try captureOwnership(at: link)
        let currentUser = try Support.currentUserIdentity()

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setOwner(
                forItemAt: link,
                owner: currentUser,
                group: nil
            )
        }

        let linkOwnershipAfterSet = try captureOwnership(at: link)
        #expect(error?.kind == .notFound)
        #expect(linkOwnershipAfterSet.owner == linkOwnershipBeforeSet.owner)
        #expect(linkOwnershipAfterSet.group == linkOwnershipBeforeSet.group)

    }


    @Test
    func `Setting ownership for missing item fails`() throws {

        let path = workspace.path("missing")
        let currentUser = try Support.currentUserIdentity()

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setOwner(
                forItemAt: path,
                owner: currentUser,
                group: nil
            )
        }

        #expect(error?.kind == .notFound)

    }


    // NOTE: an OWNER RIGHTS entry takes away the READ_CONTROL the owner otherwise has implicitly;
    // SYNCHRONIZE and FILE_READ_ATTRIBUTES are granted for the open. The owner is written back
    // unchanged, since the test is about the access the update asks for.
    @Test(arguments: [true, false])
    func `Setting the owner needs no read control`(followSymlink: Bool) throws {

        let path = try workspace.makeFile(at: "file")
        let ownership = try captureOwnership(at: path)
        let openBaseline = [.synchronize, .readAttributes] as WindowsAccessMask
        let restrictedDacl = try Support.makeWindowsOwnerRightsDacl(
            ownerRights: openBaseline.union(.writeOwner),
            currentUserRights: openBaseline
        )
        try Support.setProtectedNativeWindowsDacl(restrictedDacl, at: path, followSymlink: true)

        try fileSystem.setOwner(
            forItemAt: path,
            owner: ownership.owner,
            group: nil,
            followSymlink: followSymlink
        )

    }

}

#endif
