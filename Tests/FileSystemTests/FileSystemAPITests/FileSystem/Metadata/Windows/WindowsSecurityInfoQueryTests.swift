#if canImport(WinSDK)

import Foundation
import Testing
import SwiftFileSystem
import PlatformCLib



extension FileSystemAPITests.MetadataTests {

    /// The workspace root grants the current user full control of every item created in it, so the
    /// label fixtures do not depend on the rights the workspace inherits from its location.
    @Suite("Windows security info")
    struct WindowsSecurityInfoTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSecurityInfoTests {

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
        secondaryPermission: WindowsAccessMask? = nil,
        inheritance: WindowsExplicitAccess.Inheritance = .noInheritance
    ) -> WindowsRawAcl {
        var entries = [
            WindowsExplicitAccess(
                permission: [fileGenericReadAccessMask, fileGenericWriteAccessMask, fileGenericExecuteAccessMask],
                inheritance: inheritance,
                trustee: .everyone
            )
        ]
        if let secondaryPermission {
            entries.append(
                WindowsExplicitAccess(
                    permission: secondaryPermission,
                    inheritance: inheritance,
                    trustee: .users
                )
            )
        }
        return WindowsRawAcl(entries: .init(entries))
    }


    private func captureSecuritySnapshot(
        at path: FilePath,
        querying members: FileOperationOptions.WindowsSecurityInfoMembers = .allExceptAuditEntries,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.WindowsSecuritySnapshot {
        try Support.captureWindowsSecuritySnapshot(
            at: path,
            querying: members,
            sourceLocation: sourceLocation
        )
    }


    /// Gives the item a label, a resource attribute and an access filter, so a query that leaves them
    /// out differs from Win32's. The access filter applies to everyone and keeps every access.
    private func addSaclEntries(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;;NW;;;LW)(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"
                + "(FL;;FA;;;WD;(Member_of {SID(WD)}))",
            members: [.mandatoryLabel, .resourceAttributes, .accessFilters],
            at: path,
            sourceLocation: sourceLocation
        )
    }


    @Test
    func `Default file query matches Win32`() throws {

        let path = try workspace.makeFile(at: "file")
        try addSaclEntries(at: path)

        let descriptor = try fileSystem.securityInfo(ofItemAt: path)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: path)

        Support.expectWindowsSecurity(actual, matches: expected)

    }


    @Test
    func `Default dir query matches Win32`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        try addSaclEntries(at: path)

        let descriptor = try fileSystem.securityInfo(ofItemAt: path)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: path)

        Support.expectWindowsSecurity(actual, matches: expected)

    }


    @Test
    func `DACL-only query returns only DACL`() throws {

        let path = try workspace.makeFile(at: "file")
        let members = .dacl as FileOperationOptions.WindowsSecurityInfoMembers

        let descriptor = try fileSystem.securityInfo(ofItemAt: path, querying: members)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(
            at: path,
            querying: members
        )

        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)

    }


    @Test
    func `Owner-only query returns only owner`() throws {

        let path = try workspace.makeFile(at: "file")
        let members = .owner as FileOperationOptions.WindowsSecurityInfoMembers

        let descriptor = try fileSystem.securityInfo(ofItemAt: path, querying: members)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(
            at: path,
            querying: members
        )

        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)

    }


    @Test
    func `Group-only query returns only group`() throws {

        let path = try workspace.makeFile(at: "file")
        let members = .group as FileOperationOptions.WindowsSecurityInfoMembers

        let descriptor = try fileSystem.securityInfo(ofItemAt: path, querying: members)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(
            at: path,
            querying: members
        )

        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)

    }


    // NOTE: the SACL holds only the queried kinds; a queried kind without entries leaves it present
    // and empty, as the item has a SACL.
    @Test(arguments: [
        (.mandatoryLabel, [BYTE(SYSTEM_MANDATORY_LABEL_ACE_TYPE)]),
        (.resourceAttributes, [BYTE(SYSTEM_RESOURCE_ATTRIBUTE_ACE_TYPE)]),
        (
            [.mandatoryLabel, .resourceAttributes],
            [BYTE(SYSTEM_MANDATORY_LABEL_ACE_TYPE), BYTE(SYSTEM_RESOURCE_ATTRIBUTE_ACE_TYPE)]
        ),
        (.accessFilters, [BYTE(SYSTEM_ACCESS_FILTER_ACE_TYPE)]),
        (.scopedPolicyId, []),
        (.processTrustLabel, [])
    ] as [(FileOperationOptions.WindowsSecurityInfoMembers, [BYTE])])
    func `SACL member queries return only the entries of the queried kinds`(
        _ members: FileOperationOptions.WindowsSecurityInfoMembers,
        _ aceTypes: [BYTE]
    ) throws {

        let path = try workspace.makeFile(at: "file")
        try addSaclEntries(at: path)

        let descriptor = try fileSystem.securityInfo(ofItemAt: path, querying: members)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: path, querying: members)

        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)
        #expect(actual.sacl.state == .acl)
        #expect(actual.sacl.aces.map(\.type).sorted() == aceTypes.sorted())

    }


    // NOTE: an OWNER RIGHTS entry takes away the WRITE_DAC the owner otherwise has implicitly;
    // SYNCHRONIZE and FILE_READ_ATTRIBUTES are granted for the open, which `CreateFileW` always
    // asks for.
    @Test
    func `Default query succeeds with read control as the only security right`() throws {

        let path = try workspace.makeFile(at: "file")
        try addSaclEntries(at: path)
        let restrictedDacl = try Support.makeWindowsOwnerRightsDacl(
            ownerRights: [.readControl, .synchronize, .readAttributes],
            currentUserRights: [.synchronize, .readAttributes]
        )
        try Support.setProtectedNativeWindowsDacl(restrictedDacl, at: path, followSymlink: true)

        let descriptor = try fileSystem.securityInfo(ofItemAt: path)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: path)

        Support.expectWindowsSecurity(actual, matches: expected)

    }


    // NOTE: no one can write a process trust label, so the test reads the one on an execution alias
    // of the current user and writes nothing; hosts without aliases, such as containers, cancel it.
    @Test(arguments: [.processTrustLabel, .allExceptAuditEntries] as [FileOperationOptions.WindowsSecurityInfoMembers])
    func `A query with the process trust label returns the trust label of an execution alias`(
        _ members: FileOperationOptions.WindowsSecurityInfoMembers
    ) throws {

        guard let localAppData = ProcessInfo.processInfo.environment["LOCALAPPDATA"] else {
            try Test.cancel("LOCALAPPDATA is not set")
        }
        let windowsApps = FilePath(localAppData).appending("Microsoft").appending("WindowsApps")
        guard try Support.itemExistsNoFollow(at: windowsApps) else {
            try Test.cancel("\(windowsApps) does not exist")
        }
        let entries = try fileSystem.contentsOfDirectory(at: windowsApps)
        guard let aliasName = entries.first(where: { $0.name.extension == "exe" })?.name else {
            try Test.cancel("\(windowsApps) holds no execution alias")
        }
        let alias = windowsApps.appending(aliasName)
        let expected = try captureSecuritySnapshot(at: alias, querying: members)
        try #require(expected.sacl.aces.contains { $0.type == BYTE(SYSTEM_PROCESS_TRUST_LABEL_ACE_TYPE) })

        let descriptor = try fileSystem.securityInfo(ofItemAt: alias, querying: members, followSymlink: false)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)

        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)

    }


    @Test
    func `Default query follows symlink`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let targetDacl = makeWindowsTestDacl(secondaryPermission: .genericRead)
        let linkDacl = makeWindowsTestDacl(secondaryPermission: .genericWrite)
        try Support.setProtectedNativeWindowsDacl(targetDacl, at: target, followSymlink: true)
        try Support.setProtectedNativeWindowsDacl(linkDacl, at: link, followSymlink: false)

        let descriptor = try fileSystem.securityInfo(ofItemAt: link)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: target)
        let linkSecurity = try captureSecuritySnapshot(at: link)

        Support.expectWindowsSecurity(actual, matches: expected)
        #expect(actual.dacl != linkSecurity.dacl)

    }


    @Test
    func `No-follow query returns symlink security`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let targetDacl = makeWindowsTestDacl(secondaryPermission: .genericRead)
        let linkDacl = makeWindowsTestDacl(secondaryPermission: .genericWrite)
        try Support.setProtectedNativeWindowsDacl(targetDacl, at: target, followSymlink: true)
        try Support.setProtectedNativeWindowsDacl(linkDacl, at: link, followSymlink: false)

        let descriptor = try fileSystem.securityInfo(ofItemAt: link, followSymlink: false)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: link)
        let targetSecurity = try captureSecuritySnapshot(at: target)

        Support.expectWindowsSecurity(actual, matches: expected)
        #expect(actual.dacl != targetSecurity.dacl)

    }


    @Test
    func `No-follow query handles dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")

        let descriptor = try fileSystem.securityInfo(ofItemAt: link, followSymlink: false)
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try captureSecuritySnapshot(at: link)

        Support.expectWindowsSecurity(actual, matches: expected)

    }


    @Test
    func `Default query fails for dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")

        let error = #expect(throws: PlatformError.self) {
            _ = try fileSystem.securityInfo(ofItemAt: link)
        }

        #expect(error?.kind == .notFound)

    }


    @Test
    func `Missing security query fails`() throws {

        let path = workspace.path("missing")

        let error = #expect(throws: PlatformError.self) {
            _ = try fileSystem.securityInfo(ofItemAt: path)
        }

        #expect(error?.kind == .notFound)

    }

}

#endif
