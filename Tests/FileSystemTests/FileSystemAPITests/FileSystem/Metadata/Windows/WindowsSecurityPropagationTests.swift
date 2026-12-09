#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib



extension FileSystemAPITests.MetadataTests {

    /// Updating any member except the owner and group of a directory also updates the inherited
    /// entries of that kind in its existing subtree: `directory/file`, `directory/sub` and
    /// `directory/sub/grandchild`. The workspace root grants the current user full control of every
    /// item created in it.
    @Suite("Windows security propagation")
    struct WindowsSecurityPropagationTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSecurityPropagationTests {

    private func makeTree(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (directory: FilePath, file: FilePath, sub: FilePath, grandchild: FilePath) {
        return (
            try workspace.makeDirectory(at: "directory", sourceLocation: sourceLocation),
            try workspace.makeFile(at: "directory/file", sourceLocation: sourceLocation),
            try workspace.makeDirectory(at: "directory/sub", sourceLocation: sourceLocation),
            try workspace.makeFile(at: "directory/sub/grandchild", sourceLocation: sourceLocation)
        )
    }


    private func captureSacl(
        at path: FilePath,
        querying members: FileOperationOptions.WindowsSecurityInfoMembers,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.WindowsAclSnapshot {
        try Support.captureWindowsSecuritySnapshot(
            at: path,
            querying: members,
            sourceLocation: sourceLocation
        ).sacl
    }


    private func sortedAces(_ aces: [Support.WindowsAceSnapshot]) -> [Support.WindowsAceSnapshot] {
        aces.sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }
    }


    @Test
    func `Setting a label on a directory passes it on to the existing subtree`() throws {

        let tree = try makeTree()
        let fileSecurityBeforeSet = try Support.captureWindowsSecuritySnapshot(at: tree.file)
        let label = WindowsMandatoryLabel(level: .low, inheritance: [.objectInherit, .containerInherit])

        try fileSystem.setSecurityInfo(
            forItemAt: tree.directory,
            with: .init(mandatoryLabel: .set(label))
        )

        let inheritedFileLabel = try Support.makeNativeWindowsLabelAcl(
            level: label.level.rawValue,
            policy: label.policy.rawValue,
            flags: DWORD(INHERITED_ACE)
        )
        let inheritedDirectoryLabel = try Support.makeNativeWindowsLabelAcl(
            level: label.level.rawValue,
            policy: label.policy.rawValue,
            flags: DWORD(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE | INHERITED_ACE)
        )
        let fileSecurityAfterSet = try Support.captureWindowsSecuritySnapshot(at: tree.file)
        Support.expectWindowsAcl(fileSecurityAfterSet.sacl, matches: inheritedFileLabel)
        Support.expectWindowsAcl(fileSecurityAfterSet.dacl, matches: fileSecurityBeforeSet.dacl)
        Support.expectWindowsAcl(
            try captureSacl(at: tree.sub, querying: .mandatoryLabel),
            matches: inheritedDirectoryLabel
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.grandchild, querying: .mandatoryLabel),
            matches: inheritedFileLabel
        )

    }


    @Test
    func `Replacing the resource attributes of a directory passes them on to the existing subtree`() throws {

        let tree = try makeTree()
        let attributes = try Support.makeWindowsSacl(
            fromSddl: "S:(RA;OICI;;;;WD;(\"Project\",TS,0,\"Windows\"))"
        )

        try fileSystem.setSecurityInfo(
            forItemAt: tree.directory,
            with: .init(resourceAttributes: .replace(attributes))
        )

        let inheritedFileAttributes = try Support.windowsSaclSnapshot(
            fromSddl: "S:(RA;ID;;;;WD;(\"Project\",TS,0,\"Windows\"))"
        )
        let inheritedDirectoryAttributes = try Support.windowsSaclSnapshot(
            fromSddl: "S:(RA;OICIID;;;;WD;(\"Project\",TS,0,\"Windows\"))"
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.file, querying: .resourceAttributes),
            matches: inheritedFileAttributes
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.sub, querying: .resourceAttributes),
            matches: inheritedDirectoryAttributes
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.grandchild, querying: .resourceAttributes),
            matches: inheritedFileAttributes
        )

    }


    @Test
    func `Replacing the access filters of a directory passes them on to the existing subtree`() throws {

        let tree = try makeTree()
        let filters = try Support.makeWindowsSacl(
            fromSddl: "S:(FL;OICI;FA;;;WD;(Member_of {SID(WD)}))"
        )

        try fileSystem.setSecurityInfo(
            forItemAt: tree.directory,
            with: .init(accessFilters: .replace(filters))
        )

        let inheritedFileFilters = try Support.windowsSaclSnapshot(
            fromSddl: "S:(FL;ID;FA;;;WD;(Member_of {SID(WD)}))"
        )
        let inheritedDirectoryFilters = try Support.windowsSaclSnapshot(
            fromSddl: "S:(FL;OICIID;FA;;;WD;(Member_of {SID(WD)}))"
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.file, querying: .accessFilters),
            matches: inheritedFileFilters
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.sub, querying: .accessFilters),
            matches: inheritedDirectoryFilters
        )
        Support.expectWindowsAcl(
            try captureSacl(at: tree.grandchild, querying: .accessFilters),
            matches: inheritedFileFilters
        )

    }


    // NOTE: the items created after the update show the inherited entries the directory now passes on.
    @Test
    func `Replacing the DACL of a directory updates the inherited entries of the existing subtree`() throws {

        let tree = try makeTree()
        let user = try Support.currentUserIdentity().rawId.string
        let protectedChild = try workspace.makeFile(at: "directory/protected")
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(fromSddl: "D:(A;;FA;;;\(user))"),
            at: protectedChild,
            followSymlink: true
        )
        try Support.addWindowsDaclEntry(
            .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .users),
            at: tree.file
        )
        let fileExplicitAces = try Support.ItemMetadata.captureSecurity(at: tree.file)
            .permissions.dacl.aces
            .filter { $0.flags & BYTE(INHERITED_ACE) == 0 }
        let protectedChildDaclBeforeSet = try Support.ItemMetadata.captureSecurity(at: protectedChild)
            .permissions.dacl
        let dacl = try Support.makeWindowsDacl(fromSddl: "D:(A;OICI;FA;;;\(user))(A;OICI;0x1200a9;;;WD)")

        try fileSystem.setSecurityInfo(forItemAt: tree.directory, with: .init(dacl: .replace(dacl)))

        let newFile = try workspace.makeFile(at: "directory/new-file")
        let newDirectory = try workspace.makeDirectory(at: "directory/new-sub")
        let newGrandchild = try workspace.makeFile(at: "directory/sub/new-grandchild")
        let fileAces = try Support.ItemMetadata.captureSecurity(at: tree.file).permissions.dacl.aces
        let newFileAces = try Support.ItemMetadata.captureSecurity(at: newFile).permissions.dacl.aces
        #expect(sortedAces(fileAces) == sortedAces(fileExplicitAces + newFileAces))
        Support.expectWindowsAcl(
            try Support.ItemMetadata.captureSecurity(at: tree.sub).permissions.dacl,
            matches: try Support.ItemMetadata.captureSecurity(at: newDirectory).permissions.dacl
        )
        Support.expectWindowsAcl(
            try Support.ItemMetadata.captureSecurity(at: tree.grandchild).permissions.dacl,
            matches: try Support.ItemMetadata.captureSecurity(at: newGrandchild).permissions.dacl
        )
        Support.expectWindowsAcl(
            try Support.ItemMetadata.captureSecurity(at: protectedChild).permissions.dacl,
            matches: protectedChildDaclBeforeSet
        )

    }

}

#endif
