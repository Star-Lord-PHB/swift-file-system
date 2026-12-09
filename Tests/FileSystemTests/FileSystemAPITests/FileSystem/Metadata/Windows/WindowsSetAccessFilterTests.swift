#if canImport(WinSDK)

import Testing
import SwiftFileSystem


private let accessFilterSddl = "(FL;;FA;;;WD;(Member_of {SID(WD)}))"
private let inheritableAccessFilterSddl = "(FL;OICI;FA;;;WD;(Member_of {SID(WD)}))"
private let otherAccessFilterSddl = "(FL;;FA;;;WD;(Member_of_any {SID(WD), SID(AU)}))"
private let labelSddl = "(ML;;NW;;;LW)"
private let attributeSddl = "(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"



extension FileSystemAPITests.MetadataTests {

    /// The workspace root grants the current user full control of every item created in it, so the
    /// fixtures do not depend on the rights the workspace inherits from its location. Every access
    /// filter applies to everyone and keeps every access, so none of them locks the items.
    @Suite("Windows access filter update")
    struct WindowsSetAccessFilterTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSetAccessFilterTests {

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


    /// A file in a directory that passes an access filter on, with another access filter of its own.
    private func makeFileInheritingFilters(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (directory: FilePath, file: FilePath) {
        let directory = try workspace.makeDirectory(at: "directory", sourceLocation: sourceLocation)
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(inheritableAccessFilterSddl)",
            members: .accessFilters,
            at: directory,
            sourceLocation: sourceLocation
        )
        let file = try workspace.makeFile(at: "directory/file", sourceLocation: sourceLocation)
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(otherAccessFilterSddl)",
            members: .accessFilters,
            at: file,
            sourceLocation: sourceLocation
        )
        return (directory, file)
    }


    // NOTE: whether the audit entry in the given SACL reaches the item cannot be read back without
    // SeSecurityPrivilege; that the update succeeds without it shows that no audit entries are written.
    @Test
    func `Replacing access filters writes only the access filters of the given SACL`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(labelSddl)\(attributeSddl)\(accessFilterSddl)",
            members: [.mandatoryLabel, .resourceAttributes, .accessFilters],
            at: path
        )
        let mixed = try Support.makeWindowsSacl(
            fromSddl: "S:(AU;SA;FA;;;WD)(ML;;NW;;;HI)(RA;;;;;WD;(\"Team\",TS,0,\"Swift\"))(SP;;;;;S-1-17-1)"
                + "(TL;;0x1f01a9;;;S-1-19-512-4096)\(otherAccessFilterSddl)"
        )

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(accessFilters: .replace(mixed)))

        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: .accessFilters),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(otherAccessFilterSddl)")
        )
        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: [.mandatoryLabel, .resourceAttributes]),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(labelSddl)\(attributeSddl)")
        )

    }


    @Test
    func `Writing back the queried SACL keeps the access filters`() throws {

        let (_, file) = try makeFileInheritingFilters()
        let filtersBeforeSet = try captureSacl(at: file, querying: .accessFilters)
        let descriptor = try fileSystem.securityInfo(ofItemAt: file)
        guard let sacl = descriptor.view.sacl.value else {
            Issue.record("The queried security descriptor has no SACL")
            return
        }

        try fileSystem.setSecurityInfo(forItemAt: file, with: .init(accessFilters: .replace(sacl)))

        Support.expectWindowsAcl(
            try captureSacl(at: file, querying: .accessFilters),
            matches: filtersBeforeSet
        )

    }


    @Test
    func `Removing all access filters keeps the label`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(labelSddl)\(accessFilterSddl)",
            members: [.mandatoryLabel, .accessFilters],
            at: path
        )

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(accessFilters: .removeAll))

        let filters = try captureSacl(at: path, querying: .accessFilters)
        #expect(filters.state == .acl)
        #expect(filters.aces.isEmpty)
        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: .mandatoryLabel),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(labelSddl)")
        )

    }


    @Test
    func `Removing all access filters brings back those the parent directory passes on`() throws {

        let (_, file) = try makeFileInheritingFilters()
        let sibling = try workspace.makeFile(at: "directory/sibling")

        try fileSystem.setSecurityInfo(forItemAt: file, with: .init(accessFilters: .removeAll))

        Support.expectWindowsAcl(
            try captureSacl(at: file, querying: .accessFilters),
            matches: try captureSacl(at: sibling, querying: .accessFilters)
        )

    }


    @Test
    func `Updating the label and the resource attributes keeps the access filters`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:\(accessFilterSddl)",
            members: .accessFilters,
            at: path
        )
        let attributesAndFilter = try Support.makeWindowsSacl(fromSddl: "S:\(attributeSddl)\(otherAccessFilterSddl)")

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(
                mandatoryLabel: .set(.init(level: .low)),
                resourceAttributes: .replace(attributesAndFilter)
            )
        )

        Support.expectWindowsAcl(
            try captureSacl(at: path, querying: .accessFilters),
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(accessFilterSddl)")
        )

    }

}

#endif
