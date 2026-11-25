#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// How a merge gets into the existing directories of its target: a DACL that refuses the copy what it needs is
    /// widened for the merge and put back, the entries created in a merged directory get the DACL natively created
    /// entries get, and what the copy cannot create, or cannot give its permissions, is reported.
    @Suite("Windows existing directory access")
    struct ExistingDirAccessTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        // The fixtures that add one entry keep the current user's full control from what the directory inherits,
        // which then does not depend on where the workspace is.
        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.CopyTests.ExistingDirAccessTests {

    /// The entry an existing directory denying the current user READ_CONTROL passes on to the items created in it.
    enum InheritableEntry: String {
        /// `(A;OICIIO;FA;;;U)`: full control for the current user.
        case currentUserFullControl
        /// `(A;OICIIO;<Modify>;;;OW)`: Modify for the owner through OWNER RIGHTS, in place of its implicit
        /// READ_CONTROL and WRITE_DAC.
        case ownerRightsModify
    }


    /// Makes the source of the merges, `file.txt` and `sub/nested.txt`.
    private func makeSourceTree(sourceLocation: SourceLocation = #_sourceLocation) throws -> FilePath {
        try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ],
            sourceLocation: sourceLocation
        )
    }


    /// Natively creates in `reference` the entries a merge of the source tree creates, `file.txt`, `sub` and
    /// `sub/nested.txt`, without writing their times, which the DACL may refuse. Creating `sub/nested.txt` must give
    /// the Win32 error `nestedFileError`, the other two must succeed.
    private func makeNativeReferenceEntries(
        in reference: FilePath,
        nestedFileError: DWORD = DWORD(ERROR_SUCCESS),
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        func createFile(at path: FilePath) -> DWORD {
            let handle = path.withPlatformString { pathPointer in
                CreateFileW(
                    pathPointer,
                    DWORD(GENERIC_READ),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                    nil,
                    DWORD(CREATE_NEW),
                    DWORD(FILE_ATTRIBUTE_NORMAL),
                    nil
                )
            }
            let error = GetLastError()
            guard let handle, handle != INVALID_HANDLE_VALUE else { return error }
            CloseHandle(handle)
            return DWORD(ERROR_SUCCESS)
        }

        let fileError = createFile(at: reference.appending("file.txt"))
        try #require(
            fileError == DWORD(ERROR_SUCCESS),
            "Creating file.txt failed with error \(fileError)",
            sourceLocation: sourceLocation
        )
        let directoryCreated = reference.appending("sub").withPlatformString { CreateDirectoryW($0, nil) }
        let directoryError = directoryCreated ? DWORD(ERROR_SUCCESS) : GetLastError()
        try #require(
            directoryCreated,
            "Creating sub failed with error \(directoryError)",
            sourceLocation: sourceLocation
        )
        let nestedError = createFile(at: reference.appending("sub/nested.txt"))
        try #require(
            nestedError == nestedFileError,
            "Creating sub/nested.txt gave error \(nestedError)",
            sourceLocation: sourceLocation
        )
    }


    /// Installs on the directory at `path` a protected DACL that grants the current user, and its owner through
    /// OWNER RIGHTS, everything but READ_CONTROL, and passes `entry` on to the items created in it; requires that the
    /// directory can then no longer be opened for READ_CONTROL. Restore with `restoreEveryoneFullAccess(at:)`, which
    /// still gets WRITE_DAC.
    ///
    /// With `ownerRightsModify` it also cancels the test when the current token may create an item with a DACL of its
    /// own in the directory, which the OWNER RIGHTS entry without WRITE_DAC refuses a plain token. The probe is a
    /// directory created in it with the placeholder the copy uses, removed again when it is created; a refusal with
    /// any error other than `ERROR_ACCESS_DENIED` fails the test.
    private func denyReadControl(
        at path: FilePath,
        passingOn entry: InheritableEntry,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let user = try Support.currentUserIdentity(sourceLocation: sourceLocation).rawId.string
        let inheritableEntry = switch entry {
            case .currentUserFullControl: "(A;OICIIO;FA;;;\(user))"
            case .ownerRightsModify: "(A;OICIIO;\(CopyTests.windowsModifyRights);;;OW)"
        }
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(
                fromSddl: "D:P(A;;0x1d01ff;;;\(user))(A;;0x1d01ff;;;OW)\(inheritableEntry)",
                sourceLocation: sourceLocation
            ),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(.readControl, at: path, followSymlink: false, sourceLocation: sourceLocation)
        guard entry == .ownerRightsModify else { return }

        let probe = path.appending("placeholder-probe")
        let placeholder = try Support.makeWindowsSecurityDescriptor(
            fromSddl: "D:P(A;;GA;;;OW)",
            sourceLocation: sourceLocation
        )
        let (created, error) = placeholder.withUnsafeSdPtr { descriptorPointer in
            var attributes = SECURITY_ATTRIBUTES(
                nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size),
                lpSecurityDescriptor: descriptorPointer,
                bInheritHandle: false
            )
            let created = probe.withPlatformString { CreateDirectoryW($0, &attributes) }
            return (created, GetLastError())
        }
        if created {
            try #require(
                probe.withPlatformString { RemoveDirectoryW($0) },
                "Removing the probe directory failed with error \(GetLastError())",
                sourceLocation: sourceLocation
            )
            try Test.cancel(
                "The current token may create an item with a DACL of its own under an OWNER RIGHTS restriction",
                sourceLocation: sourceLocation
            )
        }
        try #require(
            error == DWORD(ERROR_ACCESS_DENIED),
            "CreateDirectoryW failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }


    /// Opens the item at `path` for READ_CONTROL alone. The handle keeps the right once a DACL denying it is
    /// installed, so `securitySnapshot(through:)` still reads the security descriptor. Close it with `CloseHandle`.
    private func openForReadingSecurity(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> HANDLE {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(READ_CONTROL),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        let error = GetLastError()
        return try #require(
            handle == INVALID_HANDLE_VALUE ? nil : handle,
            "Opening \(path) failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }


    /// The security descriptor of the item `handle` was opened for, with the members
    /// `Support.captureWindowsSecuritySnapshot(at:)` reads by default.
    private func securitySnapshot(
        through handle: HANDLE,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.WindowsSecuritySnapshot {
        var descriptor = nil as PSECURITY_DESCRIPTOR?
        let result = GetSecurityInfo(
            handle,
            SE_FILE_OBJECT,
            FileOperationOptions.WindowsSecurityInfoMembers.allExceptAuditEntries.rawValue,
            nil,
            nil,
            nil,
            nil,
            &descriptor
        )
        try #require(
            result == ERROR_SUCCESS,
            "GetSecurityInfo failed with error \(result)",
            sourceLocation: sourceLocation
        )
        let ownedDescriptor = WindowsRawSecurityDescriptor(
            unsafeOwningSdPtr: try #require(descriptor, sourceLocation: sourceLocation),
            allocator: .localAlloc
        )
        return try Support.parseWindowsSecurityDescriptor(ownedDescriptor, sourceLocation: sourceLocation)
    }

}



// MARK: - Widening

extension FileSystemAPITests.CopyTests.ExistingDirAccessTests {

    // The existing `sub` is created before the fixture is installed and inherits the fixtures that pass entries on,
    // so the merge enters a restricted directory below the root too. `.skip` needs neither FILE_DELETE_CHILD nor
    // FILE_WRITE_ATTRIBUTES, which are all that `modifyOnly` and `denyWA` refuse.
    @Test(arguments: [
        (.readOnly, .overwrite),
        (.modifyOnly, .overwrite),
        (.plainDenySelf, .overwrite),
        (.objDenySelf, .overwrite),
        (.objDenyInheritable, .overwrite),
        (.condDenyRA, .overwrite),
        (.denyWA, .overwrite),
        (.readOnly, .skip),
        (.plainDenySelf, .skip),
        (.objDenySelf, .skip),
        (.objDenyInheritable, .skip),
        (.condDenyRA, .skip),
    ] as [(CopyTests.ExistingDirectoryDaclFixture, FileOperationOptions.CopyTargetExistOption)])
    func `A merge into an existing directory whose DACL refuses the current user rights the merge needs copies the entries and leaves the security descriptors of the existing directories as they were`(
        fixture: CopyTests.ExistingDirectoryDaclFixture,
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        let dstSub = try workspace.makeDirectory(at: "dst/sub")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: dstSub)
        }
        try CopyTests.installExistingDirectoryDaclFixture(fixture, at: dst)
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)
        let dstSubSecurity = try Support.captureWindowsSecuritySnapshot(at: dstSub)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: existingTarget),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem.excluding(.permissions))
        if existingTarget == .skip {
            // Adding entries moves the times of the directories.
            let existingDirPolicy = Support.ItemComparisonPolicy.unchanged
                .excluding([.accessTime, .modificationTime, .statusChangeTime])
            try expectation.add(from: dstSnapshot, items: ["": existingDirPolicy, "sub": existingDirPolicy])
        } else {
            try expectation.updatePolicies([
                "": CopyTests.overwrittenExistingDirPolicy,
                "sub": CopyTests.overwrittenExistingDirPolicy,
            ])
        }
        try Support.expectTree(at: dst, matches: expectation)
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dstSub), matches: dstSubSecurity)

    }


    // `sub/nested.txt` cannot be created natively where what the subdirectory inherits refuses adding files, under
    // `objDenyInheritable` and `readOnly`; there only the copy itself is checked.
    @Test(arguments: [
        (.objDenyInheritable, false),
        (.modifyOnly, true),
        (.readOnly, false),
        (.plainDenySelf, true),
    ] as [(CopyTests.ExistingDirectoryDaclFixture, Bool)])
    func `Entries created in a merged directory get the DACL natively created entries get`(
        fixture: CopyTests.ExistingDirectoryDaclFixture,
        nestedFileCreatableNatively: Bool
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            for directory in [dst, reference] {
                CopyTests.restoreEveryoneFullAccess(at: directory)
                CopyTests.restoreEveryoneFullAccess(at: directory.appending("sub"))
            }
        }
        try CopyTests.installExistingDirectoryDaclFixture(fixture, at: dst)
        // The reference passes on what the fixture passes on, and lets the current user create entries in it: the
        // inheritable entries go on it inherit-only, and an entry for the directory alone is left out.
        let user = try Support.currentUserIdentity().rawId.string
        switch fixture {
            case .readOnly:
                try CopyTests.restrictNewItems(inDirectoryAt: reference, to: "(A;OICIIO;0x1200a9;;;WD)")
            case .modifyOnly:
                try CopyTests.restrictNewItems(
                    inDirectoryAt: reference,
                    to: "(A;OICIIO;\(CopyTests.windowsModifyRights);;;\(user))"
                )
            case .objDenyInheritable:
                try CopyTests.installExistingDirectoryDaclFixture(.objDenyInheritOnly, at: reference)
            default:
                break
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)
        try makeNativeReferenceEntries(
            in: reference,
            nestedFileError: nestedFileCreatableNatively ? DWORD(ERROR_SUCCESS) : DWORD(ERROR_ACCESS_DENIED)
        )
        try CopyTests.expectDacl(
            at: dst.appending("file.txt"),
            matchesNativeReferenceAt: reference.appending("file.txt")
        )
        try CopyTests.expectDacl(at: dst.appending("sub"), matchesNativeReferenceAt: reference.appending("sub"))
        if nestedFileCreatableNatively {
            try CopyTests.expectDacl(
                at: dst.appending("sub/nested.txt"),
                matchesNativeReferenceAt: reference.appending("sub/nested.txt")
            )
        }

    }


    // The current user may read the directory and write its times and attributes, which the commit of the root
    // does, but not add entries. OWNER RIGHTS takes WRITE_DAC away from it as the owner, so the DACL cannot be
    // restored either: the workspace removes the empty directory through the FILE_DELETE_CHILD of its parent.
    @Test(arguments: [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption])
    func `A merge into an existing directory that denies new entries and whose DACL cannot be widened reports each entry for its contents and leaves its DACL as it was`(
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        let user = try Support.currentUserIdentity().rawId.string
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(fromSddl: "D:P(A;;0x1200a9;;;OW)(A;;0x1201a9;;;\(user))"),
            at: dst,
            followSymlink: false
        )
        try Support.requireAccessDenied(.writeDAC, at: dst, followSymlink: false)
        try Support.requireAccessDenied(.addFile, at: dst, followSymlink: false)
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: existingTarget),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("file.txt", .copyContents, .permissionDenied), ("sub", .copyContents, .permissionDenied)]
        )
        #expect(report?.errors.map(\.systemCode) == [.accessDenied, .accessDenied] as [SystemErrorCode?])
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)
        #expect(try CopyTests.entryCount(of: dst) == 0)

    }


    // The deny object entry applies to the merged directory, which the current user's full control lets the copy
    // widen, and is passed on to the subdirectory the copy creates, where OWNER RIGHTS gives the copier, its owner,
    // only Modify, without WRITE_DAC.
    @Test(arguments: [
        .default,
        .all,
        .default.subtracting(.permissions),
    ] as [FileOperationOptions.MetadataCopyOptions])
    func `A subdirectory created in a merged directory that passes on a denial of adding entries reports its entries for their contents under an OWNER RIGHTS restriction`(
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: dst.appending("sub"))
        }
        let user = try Support.currentUserIdentity().rawId.string
        let objectType = CopyTests.windowsFixtureObjectType
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsDacl(
                fromSddl: "D:P(OD;OICI;0x6;\(objectType);;\(user))(A;;FA;;;\(user))"
                    + "(A;OICIIO;\(CopyTests.windowsModifyRights);;;OW)"
            ),
            at: dst,
            followSymlink: false
        )
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub/nested.txt", .copyContents, .permissionDenied)]
        )
        Support.expectWindowsSecurity(try Support.captureWindowsSecuritySnapshot(at: dst), matches: dstSecurity)

    }

}



// MARK: - Unreadable DACL

// The existing directory grants the current user and its owner everything but READ_CONTROL, so the copy cannot read
// its security descriptor to give the entries it creates in it their DACL. A READ_CONTROL handle opened before the
// fixture still reads it, for the comparison. A snapshot of the directory cannot be taken either, so the entries
// are checked one by one rather than as a tree.
extension FileSystemAPITests.CopyTests.ExistingDirAccessTests {

    // The DACLs the entries get instead are left unasserted: `file.txt` and `sub` keep the one they are created with,
    // and `sub/nested.txt`, created in `sub`, gets the token's default DACL, which changes with the logon session.
    @Test(
        arguments: [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption],
        [.default, .all] as [FileOperationOptions.MetadataCopyOptions]
    )
    func `Copying permissions into an existing directory whose DACL cannot be read reports each entry created in it for its permissions`(
        existingTarget: FileOperationOptions.CopyTargetExistOption,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: dst)
            CopyTests.restoreEveryoneFullAccess(at: dst.appending("sub"))
        }
        let reader = try openForReadingSecurity(at: dst)
        defer { CloseHandle(reader) }
        try denyReadControl(at: dst, passingOn: .currentUserFullControl)
        let dstSecurity = try securitySnapshot(through: reader)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("file.txt", .copyPermissions, .permissionDenied), ("sub", .copyPermissions, .permissionDenied)]
        )
        #expect(report?.errors.map(\.systemCode) == [.accessDenied, .accessDenied] as [SystemErrorCode?])
        for entry in ["file.txt", "sub", "sub/nested.txt"] as [FilePath] {
            try Support.expectItem(
                at: dst.pushing(entry),
                matches: try #require(srcSnapshot[entry]),
                using: .copiedItem.excluding(.permissions)
            )
        }
        Support.expectWindowsSecurity(try securitySnapshot(through: reader), matches: dstSecurity)

    }


    // Without `.permissions` the copy writes no DACL. With it, under the OWNER RIGHTS entry, the copy cannot create
    // the entries with a DACL of its own and creates them as a native creation would.
    @Test(arguments: [
        (.ownerRightsModify, .default, .overwrite),
        (.ownerRightsModify, .default, .skip),
        (.ownerRightsModify, .all, .overwrite),
        (.ownerRightsModify, .all, .skip),
        (.ownerRightsModify, .default.subtracting(.permissions), .overwrite),
        (.ownerRightsModify, .default.subtracting(.permissions), .skip),
        (.currentUserFullControl, .default.subtracting(.permissions), .overwrite),
        (.currentUserFullControl, .default.subtracting(.permissions), .skip),
    ] as [(InheritableEntry, FileOperationOptions.MetadataCopyOptions, FileOperationOptions.CopyTargetExistOption)])
    func `Entries created in an existing directory whose DACL cannot be read get the DACL natively created entries get without a report`(
        inheritableEntry: InheritableEntry,
        metadata: FileOperationOptions.MetadataCopyOptions,
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try makeSourceTree()
        let dst = try workspace.makeDirectory(at: "dst")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            for directory in [dst, reference] {
                CopyTests.restoreEveryoneFullAccess(at: directory)
                CopyTests.restoreEveryoneFullAccess(at: directory.appending("sub"))
            }
        }
        let reader = try openForReadingSecurity(at: dst)
        defer { CloseHandle(reader) }
        try denyReadControl(at: dst, passingOn: inheritableEntry)
        try denyReadControl(at: reference, passingOn: inheritableEntry)
        let dstSecurity = try securitySnapshot(through: reader)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        let entries = ["file.txt", "sub", "sub/nested.txt"] as [FilePath]
        for entry in entries {
            try Support.expectItem(
                at: dst.pushing(entry),
                matches: try #require(srcSnapshot[entry]),
                using: .copiedItem.excluding(.permissions)
            )
        }
        Support.expectWindowsSecurity(try securitySnapshot(through: reader), matches: dstSecurity)
        try makeNativeReferenceEntries(in: reference)
        for entry in entries {
            try CopyTests.expectDacl(at: dst.pushing(entry), matchesNativeReferenceAt: reference.pushing(entry))
        }

    }

}

#endif
