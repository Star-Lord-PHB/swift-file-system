#if canImport(WinSDK)

import Testing
import SwiftFileSystem


private let projectAttributeSddl = "(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"
private let inheritableProjectAttributeSddl = "(RA;OICI;;;;WD;(\"Project\",TS,0,\"Windows\"))"
private let teamAttributeSddl = "(RA;;;;;WD;(\"Team\",TS,0,\"Swift\"))"
private let labelSddl = "(ML;;NW;;;LW)"



extension FileSystemAPITests.MetadataTests {

    /// The workspace root grants the current user full control of every item created in it, so the
    /// label fixtures do not depend on the rights the workspace inherits from its location.
    @Suite("Windows resource attribute update")
    struct WindowsSetResourceAttributeTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSetResourceAttributeTests {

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


    /// A file in a directory that passes the project attribute on, with the team attribute of its own.
    private func makeFileInheritingAttributes(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (directory: FilePath, file: FilePath) {
        let directory = try workspace.makeDirectory(at: "directory", sourceLocation: sourceLocation)
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(inheritableProjectAttributeSddl)",
            members: .resourceAttributes,
            at: directory,
            sourceLocation: sourceLocation
        )
        let file = try workspace.makeFile(at: "directory/file", sourceLocation: sourceLocation)
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(teamAttributeSddl)",
            members: .resourceAttributes,
            at: file,
            sourceLocation: sourceLocation
        )
        return (directory, file)
    }


    // NOTE: whether the audit entry in the given SACL reaches the item cannot be read back without
    // SeSecurityPrivilege; that the update succeeds without it shows that no audit entries are written.
    @Test
    func `Replacing resource attributes writes only the resource attributes of the given SACL`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(labelSddl)\(projectAttributeSddl)",
            members: [.mandatoryLabel, .resourceAttributes],
            at: path
        )
        let mixed = try Support.makeWindowsSacl(
            fromSddl: "S:(AU;SA;FA;;;WD)(ML;;NW;;;HI)\(teamAttributeSddl)(SP;;;;;S-1-17-1)"
        )

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(resourceAttributes: .replace(mixed)))

        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: .resourceAttributes),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(teamAttributeSddl)")
        )
        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: .mandatoryLabel),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(labelSddl)")
        )

    }


    @Test
    func `Writing back the queried SACL keeps the resource attributes`() throws {

        let (_, file) = try makeFileInheritingAttributes()
        let attributesBeforeSet = try captureSacl(at: file, querying: .resourceAttributes)
        let descriptor = try fileSystem.securityInfo(ofItemAt: file)
        guard let sacl = descriptor.view.sacl.value else {
            Issue.record("The queried security descriptor has no SACL")
            return
        }

        try fileSystem.setSecurityInfo(forItemAt: file, with: .init(resourceAttributes: .replace(sacl)))

        Support.expectWindowsAcl(
            try captureSacl(at: file, querying: .resourceAttributes),
            matches: attributesBeforeSet
        )

    }


    @Test
    func `Removing all resource attributes keeps the label`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(labelSddl)\(projectAttributeSddl)",
            members: [.mandatoryLabel, .resourceAttributes],
            at: path
        )

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(resourceAttributes: .removeAll))

        let attributes = try captureSacl(at: path, querying: .resourceAttributes)
        #expect(attributes.state == .acl)
        #expect(attributes.aces.isEmpty)
        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: .mandatoryLabel),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(labelSddl)")
        )

    }


    @Test
    func `Removing all resource attributes brings back those the parent directory passes on`() throws {

        let (_, file) = try makeFileInheritingAttributes()
        let sibling = try workspace.makeFile(at: "directory/sibling")

        try fileSystem.setSecurityInfo(forItemAt: file, with: .init(resourceAttributes: .removeAll))

        Support.expectWindowsAcl(
            try captureSacl(at: file, querying: .resourceAttributes),
            matches: try captureSacl(at: sibling, querying: .resourceAttributes)
        )

    }

}

#endif
