import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// A directory copied into itself. Copied onto its own path, however the path is spelled, it
    /// ends the copy at once and changes nothing, unless the existing-target option refuses the
    /// existing root. A source root that the copy meets below its destination root, and a
    /// destination root that it meets below its source root, are reported and left out; unless the
    /// error strategy aborts there, the rest is copied.
    ///
    /// Were the check of the destination root to regress, a copy whose destination root is below
    /// its source would copy into its own output level after level, as deep as the process can open
    /// directories. The tests of a destination root below the source therefore drive
    /// `CopyItemHandler` themselves, through `CopyTests.stepToCompletion` with a step limit a few
    /// times the steps they take, which ends such a copy a few levels down.
    @Suite("Directory copy into itself")
    struct DirectoryCopyIntoItselfTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.DirectoryCopyIntoItselfTests {

    /// The source of the tests: a file, a directory with a nested directory, and another
    /// directory. No `.txt`, which the Windows Search indexer reads and so moves the access time
    /// of, and no link, which the copy could only make with the privilege to create links.
    static var sourceFixture: Support.Fixture {
        [
            "file": .file(contents: "file contents"),
            "sub": [
                "nested": .file(contents: "nested contents"),
                "deep": [
                    "leaf": .file(contents: "leaf contents")
                ],
            ],
            "sibling": [
                "other": .file(contents: "other contents")
            ],
        ]
    }


    /// Another spelling of the path of a source directory, one that leads to the same directory.
    enum Spelling: String, CaseIterable {
        /// The path followed by `.`.
        case currentDirectoryComponent
        /// The path followed by `sub/..`, through the directory `sub` of the source fixture.
        case parentDirectoryComponent
        /// The name of the directory below a symbolic link to its parent directory.
        case linkedParent
        /// The name of the directory in upper case, which leads to it where the volume ignores case.
        case caseVariant
        #if canImport(WinSDK)
        /// The name of the directory below a junction to its parent directory.
        case junctionedParent
        /// The `\\?\` form of the path, which Win32 passes on as it is.
        case extendedLengthPrefix
        #endif
    }


    /// Policy for a directory that the copy keeps and adds an entry to: a destination directory
    /// merged or skipped into, or the source directory that the destination root is created in.
    ///
    /// Creating entries updates the directory's modification and status-change times (and its
    /// access time on some platforms) even though nothing is copied onto the directory itself.
    private var retainedGainingDirPolicy: Support.ItemComparisonPolicy {
        .unchanged.excluding([.accessTime, .modificationTime, .statusChangeTime])
    }


    /// `path`, the absolute path of a directory made from the source fixture, as `spelling`
    /// spells it. Makes the link or the junction the spelling goes through at the root of the
    /// workspace, outside the trees the tests check, and cancels the test for the case variant
    /// where the volume tells case apart.
    private func spelledPath(
        _ spelling: Spelling,
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let parent = path.removingLastComponent()
        let name = try #require(path.lastComponent, sourceLocation: sourceLocation)
        switch spelling {
            case .currentDirectoryComponent:
                return path.appending(".")
            case .parentDirectoryComponent:
                return path.appending("sub/..")
            case .linkedParent:
                let link = try workspace.makeSymlink(
                    at: "parent-link",
                    pointingTo: parent,
                    sourceLocation: sourceLocation
                )
                return link.appending(name)
            case .caseVariant:
                let variant = parent.appending(name.string.uppercased())
                guard try Support.itemExistsNoFollow(at: variant) else {
                    try Test.cancel(
                        "The volume of the workspace tells case apart",
                        sourceLocation: sourceLocation
                    )
                }
                return variant
            #if canImport(WinSDK)
            case .junctionedParent:
                let junction = try workspace.makeJunction(
                    at: "parent-junction",
                    pointingTo: parent,
                    sourceLocation: sourceLocation
                )
                return junction.appending(name)
            case .extendedLengthPrefix:
                let root = try #require(path.root, sourceLocation: sourceLocation)
                return FilePath(root: FilePath.Root(#"\\?\"# + root.string), path.components)
            #endif
        }
    }


    /// Takes the write access to the directory at `path` away. POSIX leaves the owner read and
    /// search permission; Windows installs a protected DACL that lets everyone only read and
    /// traverse it. A copy that entered the directory to merge or skip into it would first extend
    /// its permissions, whether or not the process is bound by them, and put them back at its end,
    /// which moves the status-change time of the directory.
    private func restrictToReading(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: FILE_GENERIC_READ | FILE_GENERIC_EXECUTE),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try Support.setProtectedNativeWindowsDacl(
            dacl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path.string)
        #endif
    }


    /// Gives full access to the directory at `path` again, so that the workspace can be removed;
    /// call from a `defer`.
    private func restoreFullAccess(at path: FilePath) {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        try? Support.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: false)
        #else
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.string)
        #endif
    }


    /// The expected tree of a source, from `snapshot` taken before the copy, that holds its own
    /// copy at `copyPath`. The source is unchanged but for its access times, and for the directory
    /// holding the copy, which gained it. The copy has every item of the source but itself.
    ///
    /// The copy reads a directory just before it copies it, and the source root before it creates
    /// the destination root. Below the source root, the directory holding the destination root is
    /// read after the destination root is created in it, so its copy has the modification time
    /// that creating the destination root gave it. On Windows creating it also moves the access
    /// time of the directory, on some volumes.
    private func expectation(
        ofSource snapshot: Support.TreeSnapshot,
        holdingItsCopyAt copyPath: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.TreeExpectation {
        #if canImport(WinSDK)
        let copiedParentOfDstRootPolicy = Support.ItemComparisonPolicy.copiedItem
            .excluding([.modificationTime, .accessTime])
        #else
        let copiedParentOfDstRootPolicy = Support.ItemComparisonPolicy.copiedItem
            .excluding(.modificationTime)
        #endif
        let parentOfCopyPath = copyPath.removingLastComponent()
        var expectation = Support.TreeExpectation(
            matching: snapshot,
            using: .unchanged.excluding(.accessTime)
        )
        try expectation.updatePolicies(
            [parentOfCopyPath: retainedGainingDirPolicy],
            sourceLocation: sourceLocation
        )
        expectation.expectItem(at: copyPath, matching: snapshot.root, using: .copiedItem)
        for (relativePath, item) in snapshot.descendants {
            expectation.expectItem(
                at: copyPath.appending(relativePath.components),
                matching: item,
                using: relativePath == parentOfCopyPath ? copiedParentOfDstRootPolicy : .copiedItem
            )
        }
        return expectation
    }

}



// MARK: - Destination root that is the source root

// The sources that the copy would merge or skip into only allow reading: a copy that entered
// one, as it would were it not to tell that the root is its own source, would first extend its
// permissions and put them back at its end. That moves the status-change time of the root also
// when the copy skips into it, which writes nothing else.
extension FileSystemAPITests.CopyTests.DirectoryCopyIntoItselfTests {

    @Test(arguments: [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption])
    func `A directory restricted to reading copied onto its own path reports nothing and changes nothing under every strategy`(
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let srcAbort = try workspace.makeFixture(at: "container/abort", Self.sourceFixture)
        let srcThrow = try workspace.makeFixture(at: "container/throw", Self.sourceFixture)
        let srcReturn = try workspace.makeFixture(at: "container/return", Self.sourceFixture)
        let srcIgnore = try workspace.makeFixture(at: "container/ignore", Self.sourceFixture)
        let sources = [srcAbort, srcThrow, srcReturn, srcIgnore]
        defer {
            for src in sources {
                restoreFullAccess(at: src)
            }
        }
        for src in sources {
            try restrictToReading(at: src)
        }
        let container = workspace.path("container")
        let snapshot = try Support.TreeSnapshot.capture(at: container)
        try Support.waitForFileTimeClock(toPassChangesIn: snapshot)
        let options = FileOperationOptions.CopyItemOptions(existingTarget: existingTarget)

        try fileSystem.copyItem(
            at: srcAbort,
            to: srcAbort,
            options: options,
            errorStrategy: .abortOnError
        )
        try fileSystem.copyItem(at: srcThrow, to: srcThrow, options: options)
        let result = fileSystem.copyItem(
            at: srcReturn,
            to: srcReturn,
            options: options,
            errorStrategy: .collectAndReturn
        )
        try fileSystem.copyItem(
            at: srcIgnore,
            to: srcIgnore,
            options: options,
            errorStrategy: .ignoreAll
        )

        #expect(result.itemErrors == nil)
        try Support.expectTree(
            at: container,
            matches: snapshot,
            using: .unchanged.excluding(.accessTime)
        )

    }


    // The existing-target option refuses the root before the copy looks at it as a destination.
    @Test
    func `A directory copied onto its own path with existing-target error is reported as already existing and changes nothing`() throws {

        let src = try workspace.makeFixture(at: "source-dir", Self.sourceFixture)
        let snapshot = try Support.TreeSnapshot.capture(at: src)
        try Support.waitForFileTimeClock(toPassChangesIn: snapshot)

        let report = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: src, options: .init(existingTarget: .error))
        }

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: src,
            errors: [("", .copyContents, .alreadyExists)]
        )
        try Support.expectTree(at: src, matches: snapshot, using: .unchanged.excluding(.accessTime))

    }


    @Test(
        arguments: Spelling.allCases,
        [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption]
    )
    func `A directory restricted to reading copied onto another spelling of its path reports nothing and changes nothing`(
        spelling: Spelling,
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try workspace.makeFixture(at: "parent/source-dir", Self.sourceFixture)
        let dst = try spelledPath(spelling, of: src)
        defer { restoreFullAccess(at: src) }
        try restrictToReading(at: src)
        let parent = workspace.path("parent")
        let snapshot = try Support.TreeSnapshot.capture(at: parent)
        try Support.waitForFileTimeClock(toPassChangesIn: snapshot)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: existingTarget))

        try Support.expectTree(at: parent, matches: snapshot, using: .unchanged.excluding(.accessTime))

    }


    // The copy reads the target of the link and makes no link, so it needs no privilege to create
    // links.
    @Test(arguments: [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption])
    func `A root link copied as its target onto a target restricted to reading reports nothing and changes nothing`(
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let target = try workspace.makeFixture(at: "parent/source-dir", Self.sourceFixture)
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        defer { restoreFullAccess(at: target) }
        try restrictToReading(at: target)
        let parent = workspace.path("parent")
        let snapshot = try Support.TreeSnapshot.capture(at: parent)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)
        try Support.waitForFileTimeClock(toPassChangesIn: snapshot)

        try fileSystem.copyItem(
            at: link,
            to: target,
            options: .init(existingTarget: existingTarget, symlinkOption: .copyTarget)
        )

        try Support.expectTree(at: parent, matches: snapshot, using: .unchanged.excluding(.accessTime))
        try Support.expectItem(at: link, matches: linkSnapshot, using: .unchanged.excluding(.accessTime))

    }

}



// MARK: - Source root inside the destination

extension FileSystemAPITests.CopyTests.DirectoryCopyIntoItselfTests {

    // The source root is the directory `sub` of the destination root, and has an entry `sub`
    // itself, whose destination is the source root.
    @Test(arguments: [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption])
    func `A source root met below the destination root is reported and left unchanged while the other entries are merged`(
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let dst = try workspace.makeFixture(
            at: "ancestor",
            [
                "top": .file(contents: "top contents"),
                "sub": [
                    "nested": .file(contents: "nested contents"),
                    "inner": [
                        "leaf": .file(contents: "leaf contents")
                    ],
                    "sub": [
                        "deeper": .file(contents: "deeper contents")
                    ],
                ],
            ]
        )
        let src = dst.appending("sub")
        let snapshot = try Support.TreeSnapshot.capture(at: dst)
        try Support.waitForFileTimeClock(toPassChangesIn: snapshot)

        let report = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: existingTarget))
        }

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub", .copyContents, .invalidInput)]
        )
        var expectation = Support.TreeExpectation(
            matching: snapshot,
            using: .unchanged.excluding(.accessTime)
        )
        if existingTarget == .skip {
            try expectation.updatePolicies(["": retainedGainingDirPolicy])
        } else {
            expectation.expectRoot(
                matching: try #require(snapshot["sub"]),
                using: CopyTests.overwrittenExistingDirPolicy
            )
        }
        expectation.expectItem(
            at: "nested",
            matching: try #require(snapshot["sub/nested"]),
            using: .copiedItem
        )
        expectation.expectItem(
            at: "inner",
            matching: try #require(snapshot["sub/inner"]),
            using: .copiedItem
        )
        expectation.expectItem(
            at: "inner/leaf",
            matching: try #require(snapshot["sub/inner/leaf"]),
            using: .copiedItem
        )
        try Support.expectTree(at: dst, matches: expectation)

    }

}



// MARK: - Destination root inside the source

// Driven through `CopyItemHandler` with a step limit: were the check to regress, these copies
// would copy into their own output level after level.
extension FileSystemAPITests.CopyTests.DirectoryCopyIntoItselfTests {

    // About five times the steps these copies take. The default limit of
    // `CopyTests.stepToCompletion` would let a copy that misses its destination root go hundreds of
    // levels down, where every step works on a path thousands of characters long, which takes a
    // debug build hours.
    static let stepLimit = 100


    @Test(arguments: ["copy", "sub/copy"] as [FilePath])
    func `A new destination root below the source is reported where the source reaches it and the rest is copied into it`(
        copyPath: FilePath
    ) throws {

        let src = try workspace.makeFixture(at: "source-dir", Self.sourceFixture)
        let dst = src.appending(copyPath.components)
        let snapshot = try Support.TreeSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.stepToCompletion(&handler, stepLimit: Self.stepLimit)

        try CopyTests.expectReport(
            handler.reportResult().makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [(copyPath, .copyContents, .invalidInput)]
        )
        try Support.expectTree(
            at: src,
            matches: expectation(ofSource: snapshot, holdingItsCopyAt: copyPath)
        )

    }


    // One entry on each level, so that the entry the copy aborts at is the destination root and
    // nothing comes after it.
    @Test
    func `Abort on error stops the copy where the source reaches a destination root below it`() throws {

        let src = try workspace.makeFixture(at: "source-dir", ["sub": [:]])
        let dst = src.appending("sub/copy")
        let snapshot = try Support.TreeSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .abortOnError
        )

        try CopyTests.stepToCompletion(&handler, stepLimit: Self.stepLimit)

        let itemErrors = handler.errorCollector.errors.value
        #expect(itemErrors?.count == 1)
        #expect(itemErrors?.first.itemRelativePath == "sub/copy")
        #expect(itemErrors?.first.operation == .copyContents)
        #expect(itemErrors?.first.kind == .invalidInput)
        // The directories an abort leaves behind do not get their times: the destination root keeps
        // its own, where a copy going on to its end would give it those of the source root.
        #expect(
            try Support.ItemMetadata.Times.capture(at: dst).modification
                != snapshot.root.metadata.times.modification
        )
        var expectation = Support.TreeExpectation(
            matching: snapshot,
            using: .unchanged.excluding(.accessTime)
        )
        try expectation.updatePolicies(["sub": retainedGainingDirPolicy])
        expectation.expectItem(at: "sub/copy", matching: snapshot.root, using: .logicalContents)
        expectation.expectItem(
            at: "sub/copy/sub",
            matching: try #require(snapshot["sub"]),
            using: .logicalContents
        )
        try Support.expectTree(at: src, matches: expectation)

    }


    @Test(arguments: [.overwrite, .skip] as [FileOperationOptions.CopyTargetExistOption])
    func `An existing destination root below the source takes the other entries and is reported where the source reaches it`(
        existingTarget: FileOperationOptions.CopyTargetExistOption
    ) throws {

        let src = try workspace.makeFixture(at: "source-dir", Self.sourceFixture)
        let dst = src.appending("sub")
        let snapshot = try Support.TreeSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            options: .init(existingTarget: existingTarget),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.stepToCompletion(&handler, stepLimit: Self.stepLimit)

        try CopyTests.expectReport(
            handler.reportResult().makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub", .copyContents, .invalidInput)]
        )
        var expectation = Support.TreeExpectation(
            matching: snapshot,
            using: .unchanged.excluding(.accessTime)
        )
        if existingTarget == .skip {
            try expectation.updatePolicies(["sub": retainedGainingDirPolicy])
        } else {
            expectation.expectItem(
                at: "sub",
                matching: snapshot.root,
                using: CopyTests.overwrittenExistingDirPolicy
            )
        }
        expectation.expectItem(
            at: "sub/file",
            matching: try #require(snapshot["file"]),
            using: .copiedItem
        )
        expectation.expectItem(
            at: "sub/sibling",
            matching: try #require(snapshot["sibling"]),
            using: .copiedItem
        )
        expectation.expectItem(
            at: "sub/sibling/other",
            matching: try #require(snapshot["sibling/other"]),
            using: .copiedItem
        )
        try Support.expectTree(at: src, matches: expectation)

    }


    // The copy identifies the destination root through the handle it holds on it, whatever the
    // path, so the spelling of the path only guards against a check by path prefix, which a linked
    // parent already defeats.
    @Test
    func `A destination root below the source given through a linked parent is reported where the source reaches it`() throws {

        let src = try workspace.makeFixture(at: "parent/source-dir", Self.sourceFixture)
        let dst = try spelledPath(.linkedParent, of: src).appending("sub/copy")
        let snapshot = try Support.TreeSnapshot.capture(at: src)
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.stepToCompletion(&handler, stepLimit: Self.stepLimit)

        try CopyTests.expectReport(
            handler.reportResult().makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("sub/copy", .copyContents, .invalidInput)]
        )
        try Support.expectTree(
            at: src,
            matches: expectation(ofSource: snapshot, holdingItsCopyAt: "sub/copy")
        )

    }


    // The copy reads the target of the link and makes no link, so it needs no privilege to create
    // links.
    @Test
    func `A root link copied as its target to below that target is reported where the source reaches the destination root`() throws {

        let target = try workspace.makeFixture(at: "source-dir", Self.sourceFixture)
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let dst = target.appending("sub/copy")
        let snapshot = try Support.TreeSnapshot.capture(at: target)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)
        var handler = CopyItemHandler(
            srcRootPath: link,
            dstRootPath: dst,
            options: .init(symlinkOption: .copyTarget),
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        try CopyTests.stepToCompletion(&handler, stepLimit: Self.stepLimit)

        try CopyTests.expectReport(
            handler.reportResult().makeItemErrorReport(),
            srcRoot: link,
            dstRoot: dst,
            errors: [("sub/copy", .copyContents, .invalidInput)]
        )
        try Support.expectTree(
            at: target,
            matches: expectation(ofSource: snapshot, holdingItsCopyAt: "sub/copy")
        )
        try Support.expectItem(at: link, matches: linkSnapshot, using: .unchanged.excluding(.accessTime))

    }

}
