#if canImport(WinSDK)

import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    /// Each test restricts the item to the rights one update needs through an OWNER RIGHTS entry,
    /// which takes away the READ_CONTROL and WRITE_DAC the owner otherwise has implicitly. Every
    /// entry also grants SYNCHRONIZE and FILE_READ_ATTRIBUTES, which `CreateFileW` adds to every
    /// open of the path that follows symbolic links; every update except the owner and group needs
    /// FILE_READ_ATTRIBUTES on its own as well.
    @Suite("Windows security update access")
    struct WindowsSecurityUpdateAccessTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }


        enum Member: String, CaseIterable {
            case owner
            case group
            case mandatoryLabel
            case resourceAttributes
            case accessFilters
            case dacl
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSecurityUpdateAccessTests {

    // NOTE: the owner and group are written back unchanged, since these tests are about the access
    // the update asks for; without READ_CONTROL the result cannot be read back either.
    @Test(
        arguments: [
            (.owner, .writeOwner),
            (.group, .writeOwner),
            (.mandatoryLabel, [.writeOwner, .readControl, .readAttributes]),
            (.resourceAttributes, [.writeDAC, .readControl, .readAttributes]),
            (.accessFilters, [.writeDAC, .readControl, .readAttributes]),
            (.dacl, [.writeDAC, .readControl, .readAttributes])
        ] as [(Member, WindowsAccessMask)],
        [true, false]
    )
    func `An update succeeds with only the access its member needs`(
        memberAndAccess: (Member, WindowsAccessMask),
        followSymlink: Bool
    ) throws {

        let (member, access) = memberAndAccess
        let path = try workspace.makeFile(at: "file")
        let security = try Support.ItemMetadata.captureSecurity(at: path)
        let openBaseline = [.synchronize, .readAttributes] as WindowsAccessMask
        let restrictedDacl = try Support.makeWindowsOwnerRightsDacl(
            ownerRights: access.union(openBaseline),
            currentUserRights: openBaseline
        )
        let attributes = try Support.makeWindowsSacl(
            fromSddl: "S:(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"
        )
        let filters = try Support.makeWindowsSacl(fromSddl: "S:(FL;;FA;;;WD;(Member_of {SID(WD)}))")
        try Support.setProtectedNativeWindowsDacl(restrictedDacl, at: path, followSymlink: true)

        let request = switch member {
            case .owner:                .init(owner: security.owner)
            case .group:                .init(group: security.group)
            case .mandatoryLabel:       .init(mandatoryLabel: .set(.init(level: .low)))
            case .resourceAttributes:   .init(resourceAttributes: .replace(attributes))
            case .accessFilters:        .init(accessFilters: .replace(filters))
            case .dacl:                 .init(dacl: .replace(restrictedDacl))
        } as FileOperationOptions.WindowsSecurityInfoUpdateRequest
        try fileSystem.setSecurityInfo(forItemAt: path, with: request, followSymlink: followSymlink)

    }

}

#endif
