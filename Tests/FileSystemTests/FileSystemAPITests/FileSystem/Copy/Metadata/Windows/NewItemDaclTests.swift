#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// Whether the copy creates the items it copies, and the DACL they end up with, where the DACL a new item inherits
    /// gets in the way: under an inheritable OWNER RIGHTS entry without `WRITE_DAC`, which refuses the creation of an
    /// item with a DACL of its own, under inheritable entries Authz may misjudge, which keep the copy from telling in
    /// advance whether native creation works, and in a directory whose DACL cannot be read, which keeps the copy from
    /// telling what a new item inherits. A copy is compared with items created natively under the same DACL.
    @Suite("Windows new item DACL")
    struct NewItemDaclTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        // Under a temporary directory without auto-inheritance (a container's) new items read as protected, and the
        // copy takes them for sources with a DACL of their own: the workspace gets an inheritable entry through the
        // propagating API, which makes it auto-inherited.
        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



// NOTE: Each case installs its fixture on a target directory and, where it compares DACLs, on a sibling reference
// directory, where the items of the copy are created natively before the copy, at the same relative paths and of the
// kinds the snapshot of the source records. A new item gets the copy of the whole source; an existing directory, the
// target itself, gets the copy of what the source holds. Unless said otherwise the sources have no explicit entry, so
// the DACLs compared are what the items inherit. A plain token may not create an item with a DACL of its own under an
// OWNER RIGHTS entry without WRITE_DAC, which `requirePlaceholderCreationRefused` makes sure of: the copy is then
// refused the placeholder it creates items with, and falls back to native creation where that gives the item its
// final DACL.
extension FileSystemAPITests.CopyTests.NewItemDaclTests {

    /// The DACL of the target directory. All but the last give new items an OWNER RIGHTS entry without `WRITE_DAC`,
    /// Modify unless said otherwise, and all but the last two grant the current user full control of the directory
    /// itself.
    enum Fixture: String, CaseIterable {
        /// Also a conditional allow entry, which Authz may misjudge, for everyone to read
        case conditionalAllow
        /// Also an inherit-only object deny entry, which Authz may misjudge, refusing the current user
        /// `FILE_ADD_FILE` and `FILE_ADD_SUBDIRECTORY` on new directories, `FILE_WRITE_DATA` and `FILE_APPEND_DATA` on
        /// new files
        case objectDeny
        /// Nothing else
        case ownerRightsOnly
        /// The OWNER RIGHTS entry grants only reading
        case readOnlyOwnerRights
        /// Also an inherit-only deny entry refusing the current user what `objectDeny` refuses
        case plainDeny
        /// The directory grants the current user and its owner everything but `READ_CONTROL`
        case unreadable
        /// As `unreadable`, but new items inherit full control for the current user in place of the OWNER RIGHTS
        /// entry
        case unreadableWithoutOwnerRights


        func dacl(user: String) -> String {
            let ownerRights = "(A;;FA;;;\(user))(A;OICIIO;\(CopyTests.windowsModifyRights);;;OW)"
            return switch self {
                case .conditionalAllow: "D:PAI\(ownerRights)(XA;OICI;0x1200a9;;;WD;(Member_of {SID(WD)}))"
                case .objectDeny: "D:PAI(OD;OICIIO;0x6;\(CopyTests.NewItemDaclTests.objectType);;\(user))\(ownerRights)"
                case .ownerRightsOnly: "D:PAI\(ownerRights)"
                case .readOnlyOwnerRights: "D:PAI(A;;FA;;;\(user))(A;OICIIO;0x1200a9;;;OW)"
                case .plainDeny: "D:PAI(D;OICIIO;0x6;;;\(user))\(ownerRights)"
                case .unreadable:
                    "D:PAI(A;;0x1d01ff;;;\(user))(A;;0x1d01ff;;;OW)"
                        + "(A;OICIIO;\(CopyTests.windowsModifyRights);;;OW)"
                case .unreadableWithoutOwnerRights:
                    "D:PAI(A;;0x1d01ff;;;\(user))(A;;0x1d01ff;;;OW)(A;OICIIO;FA;;;\(user))"
            }
        }
    }


    /// Entries Authz may misjudge, which a target directory gives new items without any OWNER RIGHTS entry.
    enum MisjudgedEntry: String, CaseIterable {
        /// A conditional allow entry for everyone to read
        case conditionalAllow
        /// An object deny entry refusing the current user `FILE_ADD_FILE` and `FILE_ADD_SUBDIRECTORY` on new
        /// directories, `FILE_WRITE_DATA` and `FILE_APPEND_DATA` on new files
        case objectDeny


        /// The inheritable entries, along with full control for the current user.
        func inheritableEntries(user: String) -> String {
            switch self {
                case .conditionalAllow: "(XA;OICI;0x1200a9;;;WD;(Member_of {SID(WD)}))(A;OICIIO;FA;;;\(user))"
                case .objectDeny:
                    "(OD;OICIIO;0x6;\(CopyTests.NewItemDaclTests.objectType);;\(user))(A;OICIIO;FA;;;\(user))"
            }
        }
    }


    enum Source: String, CaseIterable {
        case file
        /// A file with the named stream "stream"
        case streamFile
        /// A directory holding `file.txt` and `sub/nested.txt`
        case tree
        case emptyDirectory
        case fileLink
        case directoryLink
        /// A file link with the named stream "stream" on the link itself
        case fileLinkWithStream
        /// A directory link with the named stream "stream" on the link itself
        case directoryLinkWithStream


        var hasAlternateDataStream: Bool {
            self == .streamFile || self == .fileLinkWithStream || self == .directoryLinkWithStream
        }
    }


    enum Layout: String, CaseIterable {
        /// The copy creates a new item in the target directory
        case newInParent
        /// The copy merges into the target directory with `.overwrite`
        case existingOverwrite
        /// The copy merges into the target directory with `.skip`
        case existingSkip


        var existingTarget: FileOperationOptions.CopyTargetExistOption {
            self == .existingSkip ? .skip : .overwrite
        }


        /// Where the copy into `directory`, a target or reference directory, goes: a new item in it, or itself.
        func destination(in directory: FilePath) -> FilePath {
            self == .newInParent ? directory.appending("dst") : directory
        }


        /// The relative paths under the destination of the items a copy of the source `snapshot` creates there,
        /// parents first: the destination itself and everything in it for a new item, only what is in it for an
        /// existing directory.
        func newItems(copying snapshot: Support.TreeSnapshot) -> [FilePath] {
            let entries = snapshot.descendants.keys.sorted { $0.string < $1.string }
            return self == .newInParent ? [""] + entries : entries
        }


        /// The Win32 errors of creating natively the items of the copy of the tree source that are refused under an
        /// entry refusing the current user adding entries to new directories: the entries of the first new directory
        /// are denied, and what they hold is not found.
        var treeEntriesRefusedNatively: [FilePath: DWORD] {
            switch self {
                case .newInParent:
                    [
                        "file.txt": DWORD(ERROR_ACCESS_DENIED),
                        "sub": DWORD(ERROR_ACCESS_DENIED),
                        "sub/nested.txt": DWORD(ERROR_PATH_NOT_FOUND),
                    ]
                case .existingOverwrite, .existingSkip:
                    ["sub/nested.txt": DWORD(ERROR_ACCESS_DENIED)]
            }
        }
    }


    /// An arbitrary object type for the object entries: native creation applies an object entry whatever its type.
    static let objectType = "bf967aba-0de6-11d0-a285-00aa003049e2"


    static let metadataOptions = [
        .default,
        .all,
        .default.subtracting(.permissions),
    ] as [FileOperationOptions.MetadataCopyOptions]


    /// Makes the source copied in `layout`, and returns it with the relative path in it of the item `source`
    /// describes. A new item is copied from the item itself, an existing directory from a directory holding it as
    /// `item`; a tree is a directory already, whose entries go straight into the existing one. A link points to a
    /// target outside the source, and cancels the test where links cannot be copied.
    private func makeSource(
        _ source: Source,
        for layout: Layout,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (src: FilePath, item: FilePath) {
        let src = workspace.path("src")
        let item = layout == .newInParent || source == .tree ? "" : "item" as FilePath
        if !item.isEmpty {
            try workspace.makeDirectory(at: src, sourceLocation: sourceLocation)
        }
        let itemPath = src.pushing(item)
        switch source {
            case .file, .streamFile:
                try workspace.makeFile(at: itemPath, contents: "contents", sourceLocation: sourceLocation)
            case .tree:
                try workspace.makeFixture(
                    at: itemPath,
                    [
                        "file.txt": .file(contents: "file contents"),
                        "sub": [
                            "nested.txt": .file(contents: "nested contents")
                        ],
                    ],
                    sourceLocation: sourceLocation
                )
            case .emptyDirectory:
                try workspace.makeDirectory(at: itemPath, sourceLocation: sourceLocation)
            case .fileLink, .fileLinkWithStream:
                try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
                let target = try workspace.makeFile(
                    at: "link-target.txt",
                    contents: "target contents",
                    sourceLocation: sourceLocation
                )
                try workspace.makeSymlink(at: itemPath, pointingTo: target, sourceLocation: sourceLocation)
            case .directoryLink, .directoryLinkWithStream:
                try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
                let target = try workspace.makeFixture(
                    at: "link-target",
                    ["file.txt": .file(contents: "target contents")],
                    sourceLocation: sourceLocation
                )
                try workspace.makeSymlink(at: itemPath, pointingTo: target, sourceLocation: sourceLocation)
        }
        if source.hasAlternateDataStream {
            try Support.writeWindowsAlternateDataStream(
                "stream",
                contents: Data([1, 2, 3]),
                at: itemPath,
                sourceLocation: sourceLocation
            )
        }
        return (src, item)
    }


    /// Installs the protected DACL of `fixture` on each of `directories`. Restore them with
    /// `restoreEveryoneFullAccess(at:)`.
    private func installFixture(
        _ fixture: Fixture,
        at directories: FilePath...,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let user = try Support.currentUserIdentity(sourceLocation: sourceLocation).rawId.string
        for directory in directories {
            try Support.setProtectedNativeWindowsDacl(
                try Support.makeWindowsDacl(fromSddl: fixture.dacl(user: user), sourceLocation: sourceLocation),
                at: directory,
                followSymlink: false,
                sourceLocation: sourceLocation
            )
        }
    }


    /// Cancels the test when the current token may create an item with a DACL of its own in `directory`, whose
    /// inheritable OWNER RIGHTS entry without `WRITE_DAC` refuses that to a plain token. The probe is a directory
    /// created at a fixed path in `directory` with the placeholder the copy uses, and is removed again when it is
    /// created. A refusal with any error other than `ERROR_ACCESS_DENIED` fails the test.
    private func requirePlaceholderCreationRefused(
        in directory: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let probe = directory.appending("placeholder-probe")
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


    /// Creates natively under `root`, for each of `items` in order, an item of the kind `snapshot` records at the same
    /// relative path: a directory, an empty file, or a symbolic link of the same kind to the same target. The empty
    /// path stands for `root` itself. Each creation must succeed, except that of an item `refusals` has an error for,
    /// which must fail with that error. Taking the kinds from the snapshot leaves the source unread until the copy.
    private func makeNativeReference(
        of items: [FilePath],
        from snapshot: Support.TreeSnapshot,
        at root: FilePath,
        refusing refusals: [FilePath: DWORD] = [:],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        for item in items {
            let source = try #require(item.isEmpty ? snapshot.root : snapshot[item], sourceLocation: sourceLocation)
            let reference = root.pushing(item)
            let error: DWORD
            if case .symlinkTarget(let target) = source.payload {
                let isDirectory = source.metadata.attributes.values.contains(.windows(.isDirectory))
                let flags = DWORD(SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE)
                    | (isDirectory ? DWORD(SYMBOLIC_LINK_FLAG_DIRECTORY) : 0)
                let created = reference.withPlatformString { referencePointer in
                    target.withPlatformString { targetPointer in
                        CreateSymbolicLinkW(referencePointer, targetPointer, flags)
                    }
                }
                error = created != 0 ? 0 : GetLastError()
            } else if source.metadata.type == .typeDirectory {
                let created = reference.withPlatformString { CreateDirectoryW($0, nil) }
                error = created ? 0 : GetLastError()
            } else {
                let handle = reference.withPlatformString { referencePointer in
                    CreateFileW(
                        referencePointer,
                        DWORD(GENERIC_WRITE),
                        DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                        nil,
                        DWORD(CREATE_NEW),
                        DWORD(FILE_ATTRIBUTE_NORMAL),
                        nil
                    )
                }
                error = handle == INVALID_HANDLE_VALUE ? GetLastError() : 0
                if error == 0 {
                    CloseHandle(handle)
                }
            }
            try #require(
                error == (refusals[item] ?? 0),
                "Creating the reference of \(item) natively ended with error \(error)",
                sourceLocation: sourceLocation
            )
        }
    }


    /// Asserts that the item at `path` has the DACL of `sddl`: the same entries, compared by their bytes, protection
    /// and auto-inheritance.
    private func expectDacl(
        at path: FilePath,
        matchesSddl sddl: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let actual = try Support.ItemMetadata.captureSecurity(at: path, sourceLocation: sourceLocation).permissions
        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: sddl, sourceLocation: sourceLocation)
        let expected = Support.ItemMetadata.Security(
            windowsSnapshot: try Support.parseWindowsSecurityDescriptor(descriptor, sourceLocation: sourceLocation)
        ).permissions
        Support.expectWindowsAcl(actual.dacl, matches: expected.dacl, sourceLocation: sourceLocation)
        #expect(actual.isProtected == expected.isProtected, sourceLocation: sourceLocation)
        #expect(actual.isAutoInherited == expected.isAutoInherited, sourceLocation: sourceLocation)
    }

}



// MARK: - OWNER RIGHTS restriction

extension FileSystemAPITests.CopyTests.NewItemDaclTests {

    /// Each source under the fixture with an OWNER RIGHTS entry alone and under the one with a conditional allow entry,
    /// and the links, with and without a named stream, under the latter, in every layout with every set of options.
    static var nativeCreationArguments: [(Fixture, Source, Layout, FileOperationOptions.MetadataCopyOptions)] {
        let fixturesAndSources = [
            (.ownerRightsOnly, .file),
            (.ownerRightsOnly, .streamFile),
            (.ownerRightsOnly, .tree),
            (.ownerRightsOnly, .emptyDirectory),
            (.conditionalAllow, .file),
            (.conditionalAllow, .streamFile),
            (.conditionalAllow, .tree),
            (.conditionalAllow, .emptyDirectory),
            (.conditionalAllow, .fileLinkWithStream),
            (.conditionalAllow, .directoryLinkWithStream),
            (.conditionalAllow, .fileLink),
            (.conditionalAllow, .directoryLink),
        ] as [(Fixture, Source)]
        return fixturesAndSources.flatMap { fixture, source in
            Layout.allCases.flatMap { layout in
                metadataOptions.map { (fixture, source, layout, $0) }
            }
        }
    }


    /// Each fixture refusing the current user adding entries to new directories, or writing data to new files, in
    /// every layout with every set of options.
    static var refusingFixtureArguments: [(Fixture, Layout, FileOperationOptions.MetadataCopyOptions)] {
        ([.objectDeny, .readOnlyOwnerRights, .plainDeny] as [Fixture]).flatMap { fixture in
            Layout.allCases.flatMap { layout in
                metadataOptions.map { (fixture, layout, $0) }
            }
        }
    }


    // The OWNER RIGHTS entry alone is the control: every item is created natively at once. Under the conditional allow
    // entry, which Authz may misjudge, the copy does not take native creation for granted for an item it takes some
    // access to fill: it is refused the placeholder and falls back to native creation, in a new directory as in an
    // existing one. A file or link takes none but for its named stream, so only the directories and the items with a
    // stream fall back there; the links without one are there for comparison.
    @Test(arguments: nativeCreationArguments)
    func `An item created under an OWNER RIGHTS entry without WRITE_DAC gets the DACL a natively created item gets`(
        fixture: Fixture,
        source: Source,
        layout: Layout,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let (src, item) = try makeSource(source, for: layout)
        let target = try workspace.makeDirectory(at: "target")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: target)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        try installFixture(fixture, at: target, reference)
        try requirePlaceholderCreationRefused(in: target)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let newItems = layout.newItems(copying: srcSnapshot)
        let referenceRoot = layout.destination(in: reference)
        try makeNativeReference(of: newItems, from: srcSnapshot, at: referenceRoot)
        let dst = layout.destination(in: target)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: layout.existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)
        if source.hasAlternateDataStream {
            #expect(
                try Support.captureWindowsAlternateDataStreams(at: dst.pushing(item)) == ["stream": Data([1, 2, 3])]
            )
        }
        for newItem in newItems {
            try CopyTests.expectDacl(at: dst.pushing(newItem), matchesNativeReferenceAt: referenceRoot.pushing(newItem))
        }

    }


    @Test(arguments: refusingFixtureArguments)
    func `A file whose inherited DACL refuses it FILE_WRITE_DATA under an OWNER RIGHTS restriction is copied and reported for its named stream`(
        fixture: Fixture,
        layout: Layout,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let (src, item) = try makeSource(.streamFile, for: layout)
        let target = try workspace.makeDirectory(at: "target")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: target)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        try installFixture(fixture, at: target, reference)
        try requirePlaceholderCreationRefused(in: target)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let referenceRoot = layout.destination(in: reference)
        try makeNativeReference(of: [item], from: srcSnapshot, at: referenceRoot)
        let dst = layout.destination(in: target)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: layout.existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [(item, .copyAlternateDataStreams, .permissionDenied)]
        )
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)
        #expect(try Support.captureWindowsAlternateDataStreams(at: dst.pushing(item)) == [:])
        try CopyTests.expectDacl(at: dst.pushing(item), matchesNativeReferenceAt: referenceRoot.pushing(item))

    }


    // The entries reported are all refused by the one fixture, not a combination of failures of different kinds.
    @Test(arguments: refusingFixtureArguments)
    func `A directory whose inherited DACL refuses adding entries under an OWNER RIGHTS restriction is created and each of its entries is reported for its contents`(
        fixture: Fixture,
        layout: Layout,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let (src, _) = try makeSource(.tree, for: layout)
        let target = try workspace.makeDirectory(at: "target")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: target)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        try installFixture(fixture, at: target, reference)
        try requirePlaceholderCreationRefused(in: target)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let newItems = layout.newItems(copying: srcSnapshot)
        let refusals = layout.treeEntriesRefusedNatively
        let referenceRoot = layout.destination(in: reference)
        try makeNativeReference(of: newItems, from: srcSnapshot, at: referenceRoot, refusing: refusals)
        let dst = layout.destination(in: target)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: layout.existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        // The copy creates what native creation does, and reports the entries it is denied
        let deniedEntries = refusals.filter { $0.value == DWORD(ERROR_ACCESS_DENIED) }.keys
        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: deniedEntries.map { ($0, .copyContents, .permissionDenied) }
        )
        #expect(
            report?.errors.map(\.systemCode)
                == Array(repeating: .accessDenied, count: deniedEntries.count) as [SystemErrorCode?]
        )
        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .logicalContents)
        for refusedItem in refusals.keys {
            expectation.removeItem(at: refusedItem)
        }
        try Support.expectTree(at: dst, matches: expectation)
        for newItem in newItems where refusals[newItem] == nil {
            try CopyTests.expectDacl(at: dst.pushing(newItem), matchesNativeReferenceAt: referenceRoot.pushing(newItem))
        }

    }


    // With .permissions the copy cannot tell the DACL an item inherits, is refused the placeholder and creates the item
    // natively, which gives it that DACL all the same: there is nothing to report. Without .permissions it creates the
    // item natively at once, whether or not it can read the parent DACL: those cases are there for comparison.
    @Test(arguments: [.file, .emptyDirectory, .tree] as [Source], metadataOptions)
    func `An item under an OWNER RIGHTS restriction whose parent DACL cannot be read gets the DACL a natively created item gets without a report`(
        source: Source,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let (src, _) = try makeSource(source, for: .newInParent)
        let target = try workspace.makeDirectory(at: "target")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: target)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        try installFixture(.unreadable, at: target, reference)
        try Support.requireAccessDenied(.readControl, at: target, followSymlink: false)
        try requirePlaceholderCreationRefused(in: target)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let newItems = Layout.newInParent.newItems(copying: srcSnapshot)
        let referenceRoot = Layout.newInParent.destination(in: reference)
        try makeNativeReference(of: newItems, from: srcSnapshot, at: referenceRoot)
        let dst = Layout.newInParent.destination(in: target)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)
        for newItem in newItems {
            try CopyTests.expectDacl(at: dst.pushing(newItem), matchesNativeReferenceAt: referenceRoot.pushing(newItem))
        }

    }


    // Without an inheritable OWNER RIGHTS entry the placeholder is not refused. A tree is left out: its entries are
    // created in the placeholder, and get the default DACL of the token, which is not asserted (it holds the SID of the
    // logon session where there is one).
    @Test(
        arguments: [.file, .emptyDirectory] as [Source],
        [.default, .all] as [FileOperationOptions.MetadataCopyOptions]
    )
    func `An item whose parent DACL cannot be read is created with the placeholder DACL and reported for its permissions`(
        source: Source,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let (src, _) = try makeSource(source, for: .newInParent)
        let target = try workspace.makeDirectory(at: "target")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: target)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        try installFixture(.unreadableWithoutOwnerRights, at: target, reference)
        try Support.requireAccessDenied(.readControl, at: target, followSymlink: false)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let referenceRoot = Layout.newInParent.destination(in: reference)
        try makeNativeReference(of: [""], from: srcSnapshot, at: referenceRoot)
        let dst = Layout.newInParent.destination(in: target)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyPermissions, .permissionDenied)]
        )
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)
        #expect(
            try Support.ItemMetadata.captureSecurity(at: dst).permissions
                != Support.ItemMetadata.captureSecurity(at: referenceRoot).permissions
        )
        // The placeholder as stored, its GENERIC_ALL mapped to full control
        try expectDacl(at: dst, matchesSddl: "D:P(A;;FA;;;OW)")

    }

}



// MARK: - DACL written at the commit

extension FileSystemAPITests.CopyTests.NewItemDaclTests {

    enum SourceDacl: String, CaseIterable {
        /// An explicit entry besides the inherited ones, merged with what the copy inherits
        case explicitEntry
        /// A protected DACL, written as it is
        case protected
        /// Only inherited entries, copied with `windowsPreserveExactDacl`
        case exactPlain
    }


    @Test(arguments: SourceDacl.allCases, [.file, .tree, .fileLink, .directoryLink] as [Source])
    func `Under an OWNER RIGHTS entry without WRITE_DAC an item whose DACL must be written at its commit is reported for its contents and not created`(
        sourceDacl: SourceDacl,
        source: Source
    ) throws {

        let (src, _) = try makeSource(source, for: .newInParent)
        switch sourceDacl {
            case .explicitEntry:
                try Support.addWindowsDaclEntry(
                    .init(permission: .init(rawValue: FILE_GENERIC_EXECUTE), trustee: .everyone),
                    at: src
                )
            case .protected:
                let user = try Support.currentUserIdentity().rawId.string
                try Support.setProtectedNativeWindowsDacl(
                    try Support.makeWindowsDacl(fromSddl: "D:P(A;OICI;FA;;;\(user))(A;OICI;0x1200a9;;;WD)"),
                    at: src,
                    followSymlink: false
                )
            case .exactPlain:
                break
        }
        let target = try workspace.makeDirectory(at: "target")
        defer { CopyTests.restoreEveryoneFullAccess(at: target) }
        try installFixture(.ownerRightsOnly, at: target)
        try requirePlaceholderCreationRefused(in: target)
        let entryCount = try CopyTests.entryCount(of: target)
        let dst = Layout.newInParent.destination(in: target)

        // Native creation would not give the item its DACL, and the OWNER RIGHTS entry refuses the placeholder
        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default, windowsPreserveExactDacl: sourceDacl == .exactPlain),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyContents, .permissionDenied)])
        #expect(report?.errors.map(\.systemCode) == [.accessDenied] as [SystemErrorCode?])
        try Support.expectItemNotExistNoFollow(at: dst)
        // Nor is any temporary item left behind
        #expect(try CopyTests.entryCount(of: target) == entryCount)

    }

}



// MARK: - Entries Authz may misjudge

extension FileSystemAPITests.CopyTests.NewItemDaclTests {

    /// Each entry with the tree and the file with a named stream, in every layout, with and without `.permissions`.
    static var misjudgedEntryArguments: [(MisjudgedEntry, Source, Layout, FileOperationOptions.MetadataCopyOptions)] {
        let options = [.default, .default.subtracting(.permissions)] as [FileOperationOptions.MetadataCopyOptions]
        return MisjudgedEntry.allCases.flatMap { entry in
            ([.tree, .streamFile] as [Source]).flatMap { source in
                Layout.allCases.flatMap { layout in
                    options.map { (entry, source, layout, $0) }
                }
            }
        }
    }


    // Under an entry Authz may misjudge the copy does not take native creation for granted for an item it takes some
    // access to fill: it creates the item with the placeholder, which lets it copy into it what native creation would
    // be refused, and then writes the DACL the item inherits. The object deny entry refuses native creation the entries
    // of a new directory and the named stream of a new file; the items native creation cannot make are compared with
    // the DACL they inherit instead.
    @Test(arguments: misjudgedEntryArguments)
    func `An item under an inheritable entry Authz may misjudge gets its entries and named stream and then the DACL a natively created item gets`(
        entry: MisjudgedEntry,
        source: Source,
        layout: Layout,
        metadata: FileOperationOptions.MetadataCopyOptions
    ) throws {

        let (src, item) = try makeSource(source, for: layout)
        let target = try workspace.makeDirectory(at: "target")
        let reference = try workspace.makeDirectory(at: "reference")
        defer {
            CopyTests.restoreEveryoneFullAccess(at: target)
            CopyTests.restoreEveryoneFullAccess(at: reference)
        }
        let user = try Support.currentUserIdentity().rawId.string
        try CopyTests.restrictNewItems(inDirectoryAt: target, to: entry.inheritableEntries(user: user))
        try CopyTests.restrictNewItems(inDirectoryAt: reference, to: entry.inheritableEntries(user: user))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let newItems = layout.newItems(copying: srcSnapshot)
        let refusals = entry == .objectDeny && source == .tree ? layout.treeEntriesRefusedNatively : [:]
        let referenceRoot = layout.destination(in: reference)
        try makeNativeReference(of: newItems, from: srcSnapshot, at: referenceRoot, refusing: refusals)
        if source.hasAlternateDataStream {
            let stream = FilePath("\(referenceRoot.pushing(item).string):stream:$DATA")
            let handle = stream.withPlatformString { streamPointer in
                CreateFileW(
                    streamPointer,
                    DWORD(GENERIC_WRITE),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                    nil,
                    DWORD(CREATE_NEW),
                    DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                    nil
                )
            }
            let error = handle == INVALID_HANDLE_VALUE ? GetLastError() : 0
            if error == 0 {
                CloseHandle(handle)
            }
            try #require(
                error == (entry == .objectDeny ? DWORD(ERROR_ACCESS_DENIED) : 0),
                "Creating the named stream of the reference natively ended with error \(error)"
            )
        }
        let dst = layout.destination(in: target)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: layout.existingTarget, metadataCopyOptions: metadata),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        #expect(report == nil)
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)
        if source.hasAlternateDataStream {
            #expect(
                try Support.captureWindowsAlternateDataStreams(at: dst.pushing(item)) == ["stream": Data([1, 2, 3])]
            )
        }
        for newItem in newItems {
            if refusals[newItem] == nil {
                try CopyTests.expectDacl(
                    at: dst.pushing(newItem),
                    matchesNativeReferenceAt: referenceRoot.pushing(newItem)
                )
            } else {
                // The two inheritable entries, as a natively created item would inherit them
                let flags = srcSnapshot[newItem]?.metadata.type == .typeDirectory ? "OICIID" : "ID"
                try expectDacl(
                    at: dst.pushing(newItem),
                    matchesSddl: "D:AI(OD;\(flags);0x6;\(Self.objectType);;\(user))(A;\(flags);FA;;;\(user))"
                )
            }
        }

    }

}

#endif
