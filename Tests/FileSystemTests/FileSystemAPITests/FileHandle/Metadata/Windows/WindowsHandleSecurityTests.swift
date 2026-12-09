#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileHandleAPITests.MetadataTests {

    /// The workspace root grants the current user full control of every item created in it, so
    /// writing a label does not depend on the rights the workspace inherits from its location.
    @Suite("Windows security info")
    struct WindowsSecurityInfoTests {

        typealias Support = FileHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileHandleAPITests.MetadataTests.WindowsSecurityInfoTests {

    var fileGenericReadAccessMask: WindowsAccessMask {
        .init(rawValue: FILE_GENERIC_READ)
    }

    var fileGenericWriteAccessMask: WindowsAccessMask {
        .init(rawValue: FILE_GENERIC_WRITE)
    }

    var fileGenericExecuteAccessMask: WindowsAccessMask {
        .init(rawValue: FILE_GENERIC_EXECUTE)
    }


    func makeWindowsTestDacl(
        secondaryPermission: WindowsAccessMask? = nil
    ) -> WindowsRawAcl {
        var entries = [
            WindowsExplicitAccess(
                permission: [
                    fileGenericReadAccessMask,
                    fileGenericWriteAccessMask,
                    fileGenericExecuteAccessMask,
                ],
                inheritance: .noInheritance,
                trustee: .everyone
            )
        ]
        if let secondaryPermission {
            entries.append(
                WindowsExplicitAccess(
                    permission: secondaryPermission,
                    inheritance: .noInheritance,
                    trustee: .users
                )
            )
        }
        return WindowsRawAcl(entries: .init(entries))
    }


    private func captureSecurity(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.ItemMetadata.Security {
        try Support.ItemMetadata.captureSecurity(
            at: path,
            sourceLocation: sourceLocation
        )
    }

}



extension FileHandleAPITests.MetadataTests.WindowsSecurityInfoTests {

    // NOTE: the item has a label, a resource attribute and an access filter, so a query that leaves
    // them out differs from Win32's; the access filter applies to everyone and keeps every access.
    @Test
    func `Default query matches Win32`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;;NW;;;LW)(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"
                + "(FL;;FA;;;WD;(Member_of {SID(WD)}))",
            members: [.mandatoryLabel, .resourceAttributes, .accessFilters],
            at: path
        )
        let handle = try ReadFileHandle(forFileAt: path)

        let descriptor = try handle.securityInfo()
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try Support.captureWindowsSecuritySnapshot(at: path)

        Support.expectWindowsSecurity(actual, matches: expected)

        try handle.close()

    }


    @Test
    func `DACL-only query returns only DACL`() throws {

        let path = try workspace.makeFile(at: "file")
        let members = .dacl as FileOperationOptions.WindowsSecurityInfoMembers
        let handle = try ReadFileHandle(forFileAt: path)

        let descriptor = try handle.securityInfo(querying: members)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try Support.captureWindowsSecuritySnapshot(
            at: path,
            querying: members
        )

        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)

        try handle.close()

    }

}



extension FileHandleAPITests.MetadataTests.WindowsSecurityInfoTests {

    // NOTE: Handles are opened before the restrictive protected DACL is installed. The open
    // itself holds no security-write rights; each setter reopens the handle for the call with
    // READ_CONTROL, WRITE_DAC and FILE_READ_ATTRIBUTES. The owner holds the first two implicitly
    // whatever the DACL says, and the restrictive DACL grants everyone FILE_GENERIC_READ, which
    // includes the third, so the updates still succeed under it.

    @Test
    func `Replacing DACL preserves ownership`() throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try ReadFileHandle(forFileAt: path)
        try Support.setProtectedNativeWindowsDacl(
            makeWindowsTestDacl(),
            at: path,
            followSymlink: true
        )
        let securityBeforeSet = try captureSecurity(at: path)
        let replacementDacl = makeWindowsTestDacl(secondaryPermission: fileGenericReadAccessMask)
        let expectedDacl = try Support.parseWindowsRawAcl(replacementDacl)

        try handle.setSecurityInfo(.init(dacl: .replace(replacementDacl)))

        try handle.close()

        let securityAfterSet = try captureSecurity(at: path)
        #expect(securityAfterSet.owner == securityBeforeSet.owner)
        #expect(securityAfterSet.group == securityBeforeSet.group)
        Support.expectWindowsAcl(securityAfterSet.permissions.dacl, matches: expectedDacl)

    }


    @Test
    func `Null DACL request installs null DACL`() throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try ReadFileHandle(forFileAt: path)
        try Support.setProtectedNativeWindowsDacl(
            makeWindowsTestDacl(),
            at: path,
            followSymlink: true
        )
        let securityBeforeSet = try captureSecurity(at: path)

        try handle.setSecurityInfo(.init(dacl: .null))

        try handle.close()

        let securityAfterSet = try captureSecurity(at: path)
        #expect(securityAfterSet.owner == securityBeforeSet.owner)
        #expect(securityAfterSet.group == securityBeforeSet.group)
        #expect(securityAfterSet.permissions.dacl.state == .null)
        #expect(securityAfterSet.permissions.dacl.aces.isEmpty)

    }


    @Test
    func `No-change update preserves security`() throws {

        let path = try workspace.makeFile(at: "file")
        let securityBeforeSet = try captureSecurity(at: path)
        let handle = try ReadFileHandle(forFileAt: path)

        try handle.setSecurityInfo(.init())

        try handle.close()

        let securityAfterSet = try captureSecurity(at: path)
        Support.expectWindowsSecurity(securityAfterSet, matches: securityBeforeSet)

    }

}



extension FileHandleAPITests.MetadataTests.WindowsSecurityInfoTests {

    private func captureLabelAcl(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.WindowsAclSnapshot {
        try Support.captureWindowsSecuritySnapshot(
            at: path,
            querying: .mandatoryLabel,
            sourceLocation: sourceLocation
        ).sacl
    }


    @Test
    func `Setting a label through the handle writes it as the item's own label`() throws {

        let path = try workspace.makeFile(at: "directory/file")
        let label = WindowsMandatoryLabel(level: .low, policy: [.noWriteUp, .noReadUp])
        let handle = try ReadFileHandle(forFileAt: path)

        try handle.setSecurityInfo(.init(mandatoryLabel: .set(label)))

        try handle.close()

        Support.expectWindowsAcl(
            try captureLabelAcl(at: path),
            matches: try Support.makeNativeWindowsLabelAcl(
                level: label.level.rawValue,
                policy: label.policy.rawValue,
                flags: 0
            )
        )

    }


    // NOTE: Windows reports a SACL left without entries as a NULL SACL.
    @Test
    func `Removing a label through the handle leaves none`() throws {

        let path = try workspace.makeFile(at: "directory/file")
        try Support.setNativeWindowsSacl(fromSddl: "S:(ML;;NW;;;LW)", members: .mandatoryLabel, at: path)
        let handle = try ReadFileHandle(forFileAt: path)

        try handle.setSecurityInfo(.init(mandatoryLabel: .remove))

        try handle.close()

        let labelAcl = try captureLabelAcl(at: path)
        #expect(labelAcl.aces.isEmpty)

    }


    @Test
    func `Setting a label on a directory through the handle passes it on to the existing subtree`() throws {

        let directory = try workspace.makeDirectory(at: "directory")
        let file = try workspace.makeFile(at: "directory/file")
        let sub = try workspace.makeDirectory(at: "directory/sub")
        let label = WindowsMandatoryLabel(level: .low, inheritance: [.objectInherit, .containerInherit])
        let handle = try DirectoryHandle(forDirAt: directory)

        try handle.setSecurityInfo(.init(mandatoryLabel: .set(label)))

        try handle.close()

        Support.expectWindowsAcl(
            try captureLabelAcl(at: file),
            matches: try Support.makeNativeWindowsLabelAcl(
                level: label.level.rawValue,
                policy: label.policy.rawValue,
                flags: DWORD(INHERITED_ACE)
            )
        )
        Support.expectWindowsAcl(
            try captureLabelAcl(at: sub),
            matches: try Support.makeNativeWindowsLabelAcl(
                level: label.level.rawValue,
                policy: label.policy.rawValue,
                flags: DWORD(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE | INHERITED_ACE)
            )
        )

    }


    // NOTE: the handle is opened before an OWNER RIGHTS entry takes away the READ_CONTROL the owner
    // otherwise has implicitly; the reopen for the update asks for WRITE_OWNER alone. The owner is
    // written back unchanged, since the test is about the access the update asks for.
    @Test
    func `Updating only the owner through the handle needs no read control`() throws {

        let path = try workspace.makeFile(at: "file")
        let owner = try captureSecurity(at: path).owner
        let handle = try ReadFileHandle(forFileAt: path)
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsOwnerRightsDacl(
                ownerRights: .writeOwner,
                currentUserRights: .synchronize
            ),
            at: path,
            followSymlink: true
        )

        try handle.setSecurityInfo(.init(owner: owner))

        try handle.close()

    }

}

#endif
