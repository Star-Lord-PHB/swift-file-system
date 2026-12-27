#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Windows extended attributes")
    struct WindowsExtendedAttributeCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: Common regular-file and directory extended attribute copy cases live in
// `ExtendedAttributeCopyTests`. This suite covers Windows-specific symbolic link EAs (file links,
// directory links and dangling links) and DACL access isolation (`FILE_READ_EA` / `FILE_WRITE_EA`).
extension FileSystemAPITests.CopyTests.WindowsExtendedAttributeCopyTests {

    /// The kinds of items that carry extended attributes of their own.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
        case fileLink
        case directoryLink
    }


    /// Symbolic link kinds on Windows.
    enum LinkKind: String, CaseIterable {
        case fileLink
        case directoryLink

        var itemKind: ItemKind {
            switch self {
                case .fileLink: .fileLink
                case .directoryLink: .directoryLink
            }
        }
    }


    /// Source/target pairs involving at least one file link for overwrite replacement.
    enum LinkOverwritePair: String, CaseIterable {
        case fileOntoLink
        case linkOntoFile
        case linkOntoLink

        var sourceKind: ItemKind {
            switch self {
                case .fileOntoLink: .file
                case .linkOntoFile, .linkOntoLink: .fileLink
            }
        }

        var targetIsLink: Bool {
            switch self {
                case .fileOntoLink, .linkOntoLink: true
                case .linkOntoFile: false
            }
        }
    }


    /// Where the copy of a file or link stops at an existing target, having read no more of its
    /// source than its basic info.
    enum ExistingTargetExit: String, CaseIterable {
        /// `.skip` leaves an existing file as it is.
        case skippedFile
        /// `.error` refuses to replace an existing file.
        case refusedFile
        /// `.overwrite` does not replace an existing directory.
        case directoryNotReplaced

        var existingTarget: ExistingTargetOption {
            switch self {
                case .skippedFile: .skip
                case .refusedFile: .error
                case .directoryNotReplaced: .overwrite
            }
        }

        /// The kind of the error reported for the contents of the item, `nil` when none is.
        var reportedKind: PlatformErrorKind? {
            switch self {
                case .skippedFile: nil
                case .refusedFile: .alreadyExists
                case .directoryNotReplaced: .isADirectory
            }
        }
    }


    /// Extended attributes as NTFS stores them: upper-case names and non-empty values.
    private static let sampleAttributes: [String: Data] = [
        "ALPHA": Data("first value".utf8),
        "BETA": Data([0, 1, 2, 3, 255]),
    ]


    /// Creates `src` of the given kind with `sampleAttributes`. A directory holds `child.txt`, and
    /// a link points to `target`, which has no extended attributes. A link source first cancels
    /// the test where links cannot be copied, unless `copiesLink` is false: a test that does not
    /// copy the link only needs to create it.
    private func makeSource(
        _ kind: ItemKind,
        copiesLink: Bool = true,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        if copiesLink, kind == .fileLink || kind == .directoryLink {
            try Support.requireSymlinkCopyAvailable(in: workspace, sourceLocation: sourceLocation)
        }
        let src: FilePath
        switch kind {
            case .file:
                src = try workspace.makeFile(at: "src", contents: "contents")
            case .directory:
                src = try workspace.makeFixture(
                    at: "src",
                    [
                        "child.txt": .file(contents: "child contents")
                    ]
                )
            case .fileLink:
                let target = try workspace.makeFile(at: "target", contents: "target contents")
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
            case .directoryLink:
                let target = try workspace.makeFixture(
                    at: "target",
                    [
                        "file.txt": .file(contents: "contents")
                    ]
                )
                src = try workspace.makeSymlink(at: "src", pointingTo: target)
        }
        try Support.writeWindowsExtendedAttributes(
            Self.sampleAttributes,
            at: src,
            sourceLocation: sourceLocation
        )
        return src
    }


    /// Installs a protected DACL on the item at `path` itself that denies everyone FILE_READ_EA
    /// and allows everyone full access otherwise. Only the full-access entry is inheritable, so a
    /// directory's child stays readable. Cancels the test when the token is not subject to the
    /// deny entry.
    private func denyExtendedAttributeReads(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let entries = [
            WindowsExplicitAccess(
                permission: .readExtendedAttrs,
                accessMode: .denyAccess,
                trustee: .everyone
            ),
            WindowsExplicitAccess(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ]
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(
            .readExtendedAttrs,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    @Test(arguments: LinkKind.allCases)
    func `Copies a link's own extended attributes without touching its target`(kind: LinkKind) throws {

        let src = try makeSource(kind.itemKind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)
        // Written to the new link itself, never through it.
        #expect(try Support.captureWindowsExtendedAttributes(at: workspace.path("target")) == [:])

    }


    @Test
    func `Copies a relative dangling link with its extended attributes`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeSymlink(at: "a/link", pointingTo: "..\\missing.txt")
        try Support.writeWindowsExtendedAttributes(Self.sampleAttributes, at: src)
        try workspace.makeDirectory(at: "b")
        let dst = workspace.path("b/link")
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        try #require(srcSnapshot.payload == .symlinkTarget("..\\missing.txt"))

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)

    }


    @Test
    func `Copies the extended attributes of nested file and directory links in a tree`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        // After the fixture, so that the directory link is created as one.
        try workspace.makeSymlink(at: "src/sub/file-link", pointingTo: "inner.txt")
        try workspace.makeSymlink(at: "src/dir-link", pointingTo: "sub")
        let attributes: [FilePath: [String: Data]] = [
            "sub/file-link": ["FILELINK": Data([1])],
            "dir-link": ["DIRLINK": Data([2])],
        ]
        for (relativePath, itemAttributes) in attributes {
            try Support.writeWindowsExtendedAttributes(itemAttributes, at: src.pushing(relativePath))
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        for relativePath in [FilePath("")] + srcSnapshot.descendants.keys {
            #expect(
                try Support.captureWindowsExtendedAttributes(at: dst.pushing(relativePath))
                    == attributes[relativePath, default: [:]],
                "\(relativePath)"
            )
        }

    }


    @Test(arguments: LinkKind.allCases)
    func `Does not copy link extended attributes when they are not selected`(kind: LinkKind) throws {

        let src = try makeSource(kind.itemKind)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default.subtracting(.extendedAttributes))
        )

        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == [:])

    }


    @Test(arguments: LinkKind.allCases)
    func `Copies link extended attributes when they are the only metadata selected`(kind: LinkKind) throws {

        let src = try makeSource(kind.itemKind)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.extendedAttributes])
        )

        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)

    }


    @Test(arguments: LinkOverwritePair.allCases)
    func `Overwriting an existing item with or onto a file link leaves only the source's extended attributes`(
        pair: LinkOverwritePair
    ) throws {

        let src = try makeSource(pair.sourceKind)
        let dst: FilePath
        if pair.targetIsLink {
            let existingTarget = try workspace.makeFile(
                at: "existing-target",
                contents: "existing target contents"
            )
            dst = try workspace.makeSymlink(at: "dst", pointingTo: existingTarget)
        } else {
            dst = try workspace.makeFile(at: "dst", contents: "existing contents")
        }
        try Support.writeWindowsExtendedAttributes(["OLDONLY": Data([3])], at: dst)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)
        // The links are replaced and copied, never written through.
        if pair.sourceKind == .fileLink {
            #expect(try Support.captureWindowsExtendedAttributes(at: workspace.path("target")) == [:])
        }
        if pair.targetIsLink {
            let existingTarget = workspace.path("existing-target")
            #expect(try Support.captureWindowsExtendedAttributes(at: existingTarget) == [:])
        }

    }


    @Test(arguments: ItemKind.allCases)
    func `A source denying FILE_READ_EA is copied with one permission error for its extended attributes`(
        kind: ItemKind
    ) throws {

        let src = try makeSource(kind)
        // Captured before the deny entry, as the snapshot reads with opens that ask for FILE_READ_EA.
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        try denyExtendedAttributeReads(at: src)
        let dst = workspace.path("dst")

        // Without the permissions, which would carry the deny entry over to the copy.
        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default.subtracting(.permissions)),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.expectReport(
            result.makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyExtendedAttributes, .permissionDenied)]
        )
        // The DACLs differ from the snapshot on. The root is also compared without its access
        // time, as installing the DACL on a directory lists the directory to reach its child, and
        // its attributes without ARCHIVE, which the copy does not take over: writing extended
        // attributes sets it, so a source directory has it from the test, while its copy, which
        // gets none, does not.
        var expectation = Support.TreeExpectation(
            matching: srcSnapshot,
            using: .copiedItem.excluding(.permissions)
        )
        try expectation.updatePolicies(
            ["": .copiedItem.excluding([.permissions, .accessTime, .attributes])]
        )
        try Support.expectTree(at: dst, matches: expectation)
        let attributes = try Support.ItemMetadata.captureAttributes(at: dst)
        #expect(
            attributes.values.subtracting(.windows(.isArchive))
                == srcSnapshot.root.metadata.attributes.values.subtracting(.windows(.isArchive))
        )
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == [:])

    }


    // The copy stops at the target before it reads the extended attributes of the source or
    // creates anything: a link source is made, never copied.
    @Test(arguments: [.file, .fileLink, .directoryLink] as [ItemKind], ExistingTargetExit.allCases)
    func `A file or link denying FILE_READ_EA that is not copied onto an existing target is reported for nothing but that target and leaves it unchanged`(
        kind: ItemKind,
        exit: ExistingTargetExit
    ) throws {

        let src = try makeSource(kind, copiesLink: false)
        try denyExtendedAttributeReads(at: src)
        let dst = if exit == .directoryNotReplaced {
            try workspace.makeDirectory(at: "dst")
        } else {
            try workspace.makeFile(at: "dst", contents: "existing contents")
        }
        let dstSnapshot = try Support.ItemSnapshot.capture(at: dst)

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: exit.existingTarget),
            errorStrategy: .collectAndReturn
        )

        if let errorKind = exit.reportedKind {
            try CopyTests.expectReport(
                result.makeItemErrorReport(),
                srcRoot: src,
                dstRoot: dst,
                errors: [("", .copyContents, errorKind)]
            )
        } else {
            #expect(result.itemErrors == nil)
        }
        try Support.expectItem(at: dst, matches: dstSnapshot, using: .unchanged)

    }


    @Test(arguments: ItemKind.allCases)
    func `Not selecting extended attributes copies a source denying FILE_READ_EA without errors`(
        kind: ItemKind
    ) throws {

        let src = try makeSource(kind)
        try denyExtendedAttributeReads(at: src)
        let dst = workspace.path("dst")

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default.subtracting(.extendedAttributes)),
            errorStrategy: .collectAndReturn
        )

        #expect(result.itemErrors == nil)
        // Not compared with a snapshot: the copy takes over the deny entry, which keeps the
        // snapshot from reading it.
        try Support.expectItemExistNoFollow(at: dst)

    }


    @Test
    func `A new directory whose inherited DACL denies FILE_WRITE_EA gets its extended attributes`() throws {

        let parent = try workspace.makeDirectory(at: "parent")
        defer { CopyTests.restoreEveryoneFullAccess(at: parent) }
        let user = try Support.currentUserIdentity().rawId.string
        // 0x10 is FILE_WRITE_EA.
        try CopyTests.restrictNewItems(
            inDirectoryAt: parent,
            to: "(D;OICIIO;0x10;;;\(user))(A;OICIIO;FA;;;\(user))"
        )
        let probe = try workspace.makeDirectory(at: parent.appending("probe"))
        try Support.requireAccessDenied(.writeExtendedAttrs, at: probe, followSymlink: false)
        let src = try workspace.makeDirectory(at: "src")
        try Support.writeWindowsExtendedAttributes(["ALPHA": Data("value".utf8)], at: src)
        // Writing extended attributes marks a directory for archiving: the source here, and the
        // copy when the copy writes them to it. The copy leaves ARCHIVE as it finds it, so both
        // have it. HIDDEN is added to it, so that the copy has attributes to write.
        try Support.addNativeWindowsAttributes(.windows(.isHidden), at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = parent.appending("dst")

        // The handle that creates the directory asks for FILE_WRITE_EA, which the creation grants
        // whatever entries the directory inherits.
        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem.excluding(.permissions))
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == ["ALPHA": Data("value".utf8)])

    }


    @Test
    func `Merging into a directory that refuses FILE_WRITE_EA and whose DACL cannot be widened reports its extended attributes`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try Support.writeWindowsExtendedAttributes(["ALPHA": Data("value".utf8)], at: src)
        // Writing the extended attributes marked the source for archiving. The copy leaves ARCHIVE
        // as it finds it, and only a directory it writes extended attributes to gets marked, which
        // this one, unlike a new directory, is not. HIDDEN replaces the source's ARCHIVE and gives
        // the copy attributes to write.
        try Support.setNativeWindowsAttributes(.windows(.isHidden), at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        // The current user gets full access but FILE_WRITE_EA, WRITE_DAC and WRITE_OWNER, and the
        // OWNER RIGHTS entry takes away the WRITE_DAC the owner has implicitly, so that the copy
        // cannot widen the DACL either. The user keeps DELETE, which lets the workspace remove the
        // directory.
        try Support.setProtectedNativeWindowsDacl(
            try Support.makeWindowsOwnerRightsDacl(
                ownerRights: .readControl,
                currentUserRights: .init(rawValue: 0x1301ef)
            ),
            at: dst,
            followSymlink: false
        )
        try Support.requireAccessDenied(.writeExtendedAttrs, at: dst, followSymlink: false)
        try Support.requireAccessDenied(.writeDAC, at: dst, followSymlink: false)
        let dstSecurity = try Support.captureWindowsSecuritySnapshot(at: dst)

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.expectReport(
            result.makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyExtendedAttributes, .permissionDenied)]
        )
        // The times and the attributes are written all the same, and the DACL stays as it was.
        try Support.expectItem(
            at: dst,
            matches: srcSnapshot,
            using: CopyTests.overwrittenExistingDirPolicy
        )
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == [:])
        Support.expectWindowsSecurity(
            try Support.captureWindowsSecuritySnapshot(at: dst),
            matches: dstSecurity
        )

    }

}

#endif
