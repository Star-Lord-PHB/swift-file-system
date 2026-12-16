#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Windows extended attributes")
    struct ExtendedAttributeCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: Extended attributes are not part of `ItemSnapshot`. The tests write the source's extended
// attributes natively before taking snapshots, spell the expected ones out, and read the copy's
// back after comparing the copy with `expectItem` or `expectTree`.
extension FileSystemAPITests.CopyTests.ExtendedAttributeCopyTests {

    /// The kinds of items that carry extended attributes of their own.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
        case fileLink
        case directoryLink
    }


    /// The kind of the existing item an overwrite replaces.
    enum TargetKind: String, CaseIterable {
        case file
        case fileLink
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

        var existingTarget: FileOperationOptions.CopyTargetExistOption {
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


    @Test(arguments: ItemKind.allCases)
    func `Copies the item's own extended attributes`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)
        if kind == .fileLink || kind == .directoryLink {
            // Written to the new link itself, never through it.
            #expect(
                try Support.captureWindowsExtendedAttributes(at: workspace.path("target")) == [:]
            )
        }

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
    func `Copies the extended attributes of every item in a tree`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents"),
                "plain.txt": .file(contents: "plain contents"),
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ],
            ]
        )
        // After the fixture, so that the directory link is created as one.
        try workspace.makeSymlink(at: "src/sub/file-link", pointingTo: "inner.txt")
        try workspace.makeSymlink(at: "src/dir-link", pointingTo: "sub")
        let attributes: [FilePath: [String: Data]] = [
            "": Self.sampleAttributes,
            "file.txt": ["FILE": Data([7, 7])],
            "sub": ["SUB": Data([42])],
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
        // Every item of the tree: `plain.txt` and `sub/inner.txt` must still have none.
        for relativePath in [FilePath("")] + srcSnapshot.descendants.keys {
            #expect(
                try Support.captureWindowsExtendedAttributes(at: dst.pushing(relativePath))
                    == attributes[relativePath, default: [:]],
                "\(relativePath)"
            )
        }

    }


    @Test(arguments: ItemKind.allCases)
    func `Does not copy extended attributes when they are not selected`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default.subtracting(.extendedAttributes))
        )

        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == [:])

    }


    @Test(arguments: ItemKind.allCases)
    func `Copies extended attributes when they are the only metadata selected`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.extendedAttributes])
        )

        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)

    }


    @Test
    func `Overwrite merge replaces same-name extended attributes and keeps the others`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst file"),
                "keep.txt": .file(contents: "dst keep"),
            ]
        )
        try Support.writeWindowsExtendedAttributes(["SHARED": Data([1]), "NEWONLY": Data([2])], at: src)
        try Support.writeWindowsExtendedAttributes(["SHARED": Data([9]), "OLDONLY": Data([3])], at: dst)
        try Support.writeWindowsExtendedAttributes(["NEWFILE": Data([4])], at: src.appending("file.txt"))
        try Support.writeWindowsExtendedAttributes(["OLDFILE": Data([5])], at: dst.appending("file.txt"))
        try Support.writeWindowsExtendedAttributes(["KEEP": Data([6])], at: dst.appending("keep.txt"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies(["": CopyTests.overwrittenExistingDirPolicy])
        try expectation.add(from: dstSnapshot, items: ["keep.txt": .unchanged])
        try Support.expectTree(at: dst, matches: expectation)
        #expect(
            try Support.captureWindowsExtendedAttributes(at: dst)
                == ["SHARED": Data([1]), "NEWONLY": Data([2]), "OLDONLY": Data([3])]
        )
        // A replaced file has the source's only.
        #expect(
            try Support.captureWindowsExtendedAttributes(at: dst.appending("file.txt"))
                == ["NEWFILE": Data([4])]
        )
        #expect(
            try Support.captureWindowsExtendedAttributes(at: dst.appending("keep.txt"))
                == ["KEEP": Data([6])]
        )

    }


    @Test
    func `Skip leaves the extended attributes of an existing directory unchanged`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        try Support.writeWindowsExtendedAttributes(["SHARED": Data([1]), "NEWONLY": Data([2])], at: src)
        try Support.writeWindowsExtendedAttributes(["SHARED": Data([9]), "OLDONLY": Data([3])], at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        #expect(
            try Support.captureWindowsExtendedAttributes(at: dst)
                == ["SHARED": Data([9]), "OLDONLY": Data([3])]
        )

    }


    @Test(arguments: [.file, .fileLink] as [ItemKind], TargetKind.allCases)
    func `Overwriting an existing item leaves only the source's extended attributes`(
        source: ItemKind,
        target: TargetKind
    ) throws {

        let src = try makeSource(source)
        let dst: FilePath
        switch target {
            case .file:
                dst = try workspace.makeFile(at: "dst", contents: "existing contents")
            case .fileLink:
                let existingTarget = try workspace.makeFile(
                    at: "existing-target",
                    contents: "existing target contents"
                )
                dst = try workspace.makeSymlink(at: "dst", pointingTo: existingTarget)
        }
        try Support.writeWindowsExtendedAttributes(["OLDONLY": Data([3])], at: dst)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == Self.sampleAttributes)
        // The links are replaced and copied, never written through.
        if source == .fileLink {
            #expect(try Support.captureWindowsExtendedAttributes(at: workspace.path("target")) == [:])
        }
        if target == .fileLink {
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
