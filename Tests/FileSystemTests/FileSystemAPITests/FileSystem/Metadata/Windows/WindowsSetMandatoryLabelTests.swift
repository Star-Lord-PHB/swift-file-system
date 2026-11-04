#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib


private let resourceAttributeSddl = "(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"



extension FileSystemAPITests.MetadataTests {

    /// The workspace root grants the current user full control of every item created in it, so
    /// writing a label does not depend on the rights the workspace inherits from its location.
    @Suite("Windows mandatory label update")
    struct WindowsSetMandatoryLabelTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSetMandatoryLabelTests {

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


    private func expectedLabelAcl(
        _ label: WindowsMandatoryLabel,
        flags: WindowsACEFlags,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.WindowsAclSnapshot {
        try Support.makeNativeWindowsLabelAcl(
            level: label.level.rawValue,
            policy: label.policy.rawValue,
            flags: DWORD(flags.rawValue),
            sourceLocation: sourceLocation
        )
    }


    // NOTE: Windows clears the inheritance flags of a label on a file, so only directories carry
    // them.
    @Test(
        arguments: [
            (false, .noWriteUp, []),
            (false, [.noWriteUp, .noReadUp, .noExecuteUp], []),
            (true, .noWriteUp, [.objectInherit, .containerInherit]),
            (true, .noReadUp, [.containerInherit, .noPropagateInherit]),
            (true, .noWriteUp, [.objectInherit, .containerInherit, .inheritOnly])
        ] as [(Bool, WindowsMandatoryLabel.Policy, WindowsACEFlags)]
    )
    func `Setting a label writes it as the item's own label and keeps the rest`(
        isDirectory: Bool,
        policy: WindowsMandatoryLabel.Policy,
        inheritance: WindowsACEFlags
    ) throws {

        let path = try isDirectory ? workspace.makeDirectory(at: "item") : workspace.makeFile(at: "item")
        let label = WindowsMandatoryLabel(level: .low, policy: policy, inheritance: inheritance)
        let securityBeforeSet = try Support.captureWindowsSecuritySnapshot(at: path)

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(mandatoryLabel: .set(label)))

        let securityAfterSet = try Support.captureWindowsSecuritySnapshot(at: path)
        let readLabel = try fileSystem.securityInfo(
            ofItemAt: path,
            querying: .mandatoryLabel
        ).mandatoryLabel
        Support.expectWindowsAcl(
            securityAfterSet.sacl,
            matches: try expectedLabelAcl(label, flags: inheritance)
        )
        #expect(readLabel == label)
        #expect(securityAfterSet.owner == securityBeforeSet.owner)
        #expect(securityAfterSet.group == securityBeforeSet.group)
        Support.expectWindowsAcl(securityAfterSet.dacl, matches: securityBeforeSet.dacl)

    }


    @Test
    func `A label lowered below the caller's integrity level can be raised back to it`() throws {

        let path = try workspace.makeFile(at: "file")
        let callerLevel = try Support.callerIntegrityLevel()
        try Support.setNativeWindowsSacl(fromSddl: "S:(ML;;NW;;;LW)", members: .mandatoryLabel, at: path)

        try fileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(mandatoryLabel: .set(.init(level: callerLevel)))
        )

        Support.expectWindowsAcl(
            try captureLabelAcl(at: path),
            matches: try expectedLabelAcl(.init(level: callerLevel), flags: [])
        )

    }


    // NOTE: the target outside the labeled directory has no label to inherit, so the label it gets
    // can only be the one written; on the child itself, the written label replaces the inherited one.
    @Test(arguments: [false, true])
    func `Setting a read-back inherited label writes it as the item's own label`(
        onChildItself: Bool
    ) throws {

        let labeled = try workspace.makeDirectory(at: "labeled")
        try workspace.makeDirectory(at: "plain")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;OICI;NW;;;LW)",
            members: .mandatoryLabel,
            at: labeled
        )
        let child = try workspace.makeFile(at: "labeled/child")
        let target = onChildItself ? child : try workspace.makeFile(at: "plain/target")
        let inheritedLabel = try #require(
            try fileSystem.securityInfo(ofItemAt: child, querying: .mandatoryLabel).mandatoryLabel
        )
        #expect(inheritedLabel.inheritance == .inherited)

        try fileSystem.setSecurityInfo(
            forItemAt: target,
            with: .init(mandatoryLabel: .set(inheritedLabel))
        )

        Support.expectWindowsAcl(
            try captureLabelAcl(at: target),
            matches: try expectedLabelAcl(.init(level: .low), flags: [])
        )

    }


    @Test
    func `Removing the label brings back the label the parent directory passes on`() throws {

        let labeled = try workspace.makeDirectory(at: "labeled")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;OICI;NW;;;LW)",
            members: .mandatoryLabel,
            at: labeled
        )
        let child = try workspace.makeFile(at: "labeled/child")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;;NW;;;S-1-16-0)",
            members: .mandatoryLabel,
            at: child
        )

        try fileSystem.setSecurityInfo(forItemAt: child, with: .init(mandatoryLabel: .remove))

        Support.expectWindowsAcl(
            try captureLabelAcl(at: child),
            matches: try expectedLabelAcl(.init(level: .low), flags: .inherited)
        )

    }


    // NOTE: Windows reports a SACL left without entries as a NULL SACL.
    @Test
    func `Removing the label leaves none when the parent directory passes none on`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(fromSddl: "S:(ML;;NW;;;LW)", members: .mandatoryLabel, at: path)

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(mandatoryLabel: .remove))

        let labelAcl = try captureLabelAcl(at: path)
        let readLabel = try fileSystem.securityInfo(
            ofItemAt: path,
            querying: .mandatoryLabel
        ).mandatoryLabel
        #expect(labelAcl.aces.isEmpty)
        #expect(readLabel == nil)

    }


    @Test
    func `Removing the label keeps the resource attributes`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;;NW;;;LW)\(resourceAttributeSddl)",
            members: [.mandatoryLabel, .resourceAttributes],
            at: path
        )

        try fileSystem.setSecurityInfo(forItemAt: path, with: .init(mandatoryLabel: .remove))

        Support.expectWindowsAcl(
            try Support.captureWindowsSecuritySnapshot(at: path).sacl,
            matches: try Support.windowsSaclSnapshot(fromSddl: "S:\(resourceAttributeSddl)")
        )

    }


    @Test
    func `Setting a label above the caller's integrity level reports an invalid label`() throws {

        let probe = try workspace.makeFile(at: "probe")
        let path = try workspace.makeFile(at: "file")
        let level = try Support.requireIntegrityLevelAboveCaller(probingAt: probe)
        let labelBeforeSet = try captureLabelAcl(at: path)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setSecurityInfo(
                forItemAt: path,
                with: .init(mandatoryLabel: .set(.init(level: level)))
            )
        }

        #expect(error?.systemCode?.rawValue == DWORD(ERROR_INVALID_LABEL))
        Support.expectWindowsAcl(try captureLabelAcl(at: path), matches: labelBeforeSet)

    }


    @Test
    func `Setting a label is denied without write-owner access`() throws {

        let path = try workspace.makeFile(at: "file")
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(
                    rawValue: FILE_GENERIC_READ | FILE_GENERIC_WRITE | FILE_GENERIC_EXECUTE
                ),
                trustee: .everyone
            )
        ])
        try Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: true)
        try Support.requireAccessDenied(.writeOwner, at: path, followSymlink: true)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setSecurityInfo(
                forItemAt: path,
                with: .init(mandatoryLabel: .set(.init(level: .low)))
            )
        }

        #expect(error?.kind == .permissionDenied)

    }

}

#endif
