#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib



extension FileSystemAPITests.MetadataTests {

    /// Each test works on a file in a directory whose DACL passes entries on and is auto-inherited,
    /// written through the propagating API. Without that, as in a Windows container's temporary
    /// directory, Windows reports a new item's DACL as protected with every entry inherited.
    @Suite("Windows DACL protection")
    struct WindowsDaclProtectionTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsDaclProtectionTests {

    private func makeInheritingDirectory(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let directory = try workspace.makeDirectory(at: "directory", sourceLocation: sourceLocation)
        try Support.addWindowsDaclEntry(
            .init(
                permission: .init(rawValue: FILE_GENERIC_READ),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
            at: directory,
            sourceLocation: sourceLocation
        )
        return directory
    }


    /// A DACL of explicit entries that keeps the current user in full control.
    private func makeExplicitDacl(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsRawAcl {
        let user = try Support.currentUserIdentity(sourceLocation: sourceLocation).rawId.string
        return try Support.makeWindowsDacl(
            fromSddl: "D:(A;;FA;;;\(user))(A;;0x1200a9;;;BU)",
            sourceLocation: sourceLocation
        )
    }


    /// The ACEs in byte order, for comparisons that do not depend on where Windows puts them.
    private func sortedAces(_ aces: [Support.WindowsAceSnapshot]) -> [Support.WindowsAceSnapshot] {
        aces.sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }
    }


    @Test(
        arguments: [
            (true, .noChange, true),
            (true, .protected, true),
            (true, .unprotected, false),
            (false, .noChange, false),
            (false, .protected, true),
            (false, .unprotected, false)
        ] as [(Bool, WindowsSecurityInfoUpdateRequest.AclProtectionUpdateRequest, Bool)]
    )
    func `Replacing the DACL leaves it protected as requested`(
        initiallyProtected: Bool,
        protection: WindowsSecurityInfoUpdateRequest.AclProtectionUpdateRequest,
        expectedProtected: Bool
    ) throws {

        _ = try makeInheritingDirectory()
        let path = try workspace.makeFile(at: "directory/file")
        let dacl = try makeExplicitDacl()
        if initiallyProtected {
            try Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: true)
        }
        #expect(
            try Support.ItemMetadata.captureSecurity(at: path).permissions.isProtected
                == initiallyProtected
        )

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(dacl: .replace(dacl, protection: protection))
        )

        #expect(
            try Support.ItemMetadata.captureSecurity(at: path).permissions.isProtected
                == expectedProtected
        )

    }


    @Test
    func `Protecting the queried DACL keeps its inherited entries as explicit entries`() throws {

        _ = try makeInheritingDirectory()
        let path = try workspace.makeFile(at: "directory/file")
        let daclBeforeSet = try Support.ItemMetadata.captureSecurity(at: path).permissions.dacl
        let descriptor = try fileSystem.securityInfo(ofItemAt: path, querying: .dacl)
        guard let queriedDacl = descriptor.view.dacl.value else {
            Issue.record("The queried security descriptor has no DACL")
            return
        }

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(dacl: .replace(queriedDacl, protection: .protected))
        )

        // The entries before the update with `INHERITED_ACE` cleared, in their flags and in their bytes.
        let expectedAces = daclBeforeSet.aces.map { ace in
            var bytes = ace.bytes
            bytes[1] &= ~BYTE(INHERITED_ACE)
            return Support.WindowsAceSnapshot(
                type: ace.type,
                flags: ace.flags & ~BYTE(INHERITED_ACE),
                size: ace.size,
                bytes: bytes
            )
        }
        let permissions = try Support.ItemMetadata.captureSecurity(at: path).permissions
        #expect(permissions.isProtected)
        #expect(sortedAces(permissions.dacl.aces) == sortedAces(expectedAces))

    }


    @Test
    func `Protecting a DACL of explicit entries drops the inherited entries`() throws {

        _ = try makeInheritingDirectory()
        let path = try workspace.makeFile(at: "directory/file")
        let dacl = try makeExplicitDacl()

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(dacl: .replace(dacl, protection: .protected))
        )

        let permissions = try Support.ItemMetadata.captureSecurity(at: path).permissions
        #expect(permissions.isProtected)
        Support.expectWindowsAcl(permissions.dacl, matches: try Support.parseWindowsRawAcl(dacl))

    }


    @Test
    func `Unprotecting the DACL brings back the entries the parent directory passes on`() throws {

        _ = try makeInheritingDirectory()
        let path = try workspace.makeFile(at: "directory/file")
        let sibling = try workspace.makeFile(at: "directory/sibling")
        let dacl = try makeExplicitDacl()
        try Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: true)

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(dacl: .replace(dacl, protection: .unprotected))
        )

        let permissions = try Support.ItemMetadata.captureSecurity(at: path).permissions
        let inheritedAces = try Support.ItemMetadata.captureSecurity(at: sibling).permissions.dacl.aces
        let explicitAces = try Support.parseWindowsRawAcl(dacl).aces
        #expect(!permissions.isProtected)
        #expect(sortedAces(permissions.dacl.aces) == sortedAces(explicitAces + inheritedAces))

    }


    @Test
    func `Replacing the DACL of an inheriting item recomputes its inherited entries`() throws {

        _ = try makeInheritingDirectory()
        let path = try workspace.makeFile(at: "directory/file")
        let sibling = try workspace.makeFile(at: "directory/sibling")
        let user = try Support.currentUserIdentity().rawId.string
        let explicitDacl = try makeExplicitDacl()
        // An inherited entry for the guests, which the parent directory does not pass on.
        let daclWithForeignInheritedEntry = try Support.makeWindowsDacl(
            fromSddl: "D:(A;;FA;;;\(user))(A;;0x1200a9;;;BU)(A;ID;0x1200a9;;;BG)"
        )

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(dacl: .replace(daclWithForeignInheritedEntry))
        )

        let permissions = try Support.ItemMetadata.captureSecurity(at: path).permissions
        let inheritedAces = try Support.ItemMetadata.captureSecurity(at: sibling).permissions.dacl.aces
        let explicitAces = try Support.parseWindowsRawAcl(explicitDacl).aces
        #expect(!permissions.isProtected)
        #expect(sortedAces(permissions.dacl.aces) == sortedAces(explicitAces + inheritedAces))

    }

}

#endif
