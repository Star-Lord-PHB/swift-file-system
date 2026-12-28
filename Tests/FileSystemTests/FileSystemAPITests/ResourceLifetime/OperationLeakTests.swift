import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension ResourceLifetimeTests {

    @Suite("Operations")
    struct OperationLeakTests {

        typealias Support = ResourceLifetimeTests.Support

        typealias LeakChecker = ResourceLifetimeTests.LeakChecker

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }


        var sampleTreeFixture: Support.Fixture {
            [
                "file.txt": .file(contents: "contents"),
                "link": .symlink(target: "file.txt"),
                "sub": [
                    "nested.txt": .file(contents: "nested")
                ],
            ]
        }

    }

}



extension ResourceLifetimeTests.OperationLeakTests {

    /// Makes the directory at `path` unlistable: mode 000 on POSIX; on Windows a protected DACL
    /// denying everyone FILE_LIST_DIRECTORY on the directory itself and granting full control
    /// inheritably, so its children stay accessible. Cancels the test when the process is not
    /// subject to the denial.
    private func denyListing(
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let entries = [
            .init(permission: .listDirectory, accessMode: .denyAccess, trustee: .everyone),
            .init(permission: .genericAll, inheritance: .allSubItems, trustee: .everyone),
        ] as [WindowsExplicitAccess]
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireListingDenied(at: path, sourceLocation: sourceLocation)
        #else
        try Support.requirePermissionChecksEnforced(sourceLocation: sourceLocation)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path.string)
        #endif
    }


    /// Undoes `denyListing` on the directory at `path`, which a copy also carries over to the
    /// directory it makes; call from a `defer` registered before the denial, and before removing
    /// the copy.
    private func restoreListing(of path: FilePath) {
        #if canImport(WinSDK)
        let entries = [
            .init(permission: .genericAll, inheritance: .allSubItems, trustee: .everyone)
        ] as [WindowsExplicitAccess]
        try? Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: false
        )
        #else
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.string)
        #endif
    }


    @Test
    func `Item creation and removal does not leak resources`() throws {

        let directory = workspace.path("directory")
        // Checked on scratch items outside the measurement.
        let probeExisting = try workspace.makeFile(at: "hard-link-probe")
        try Support.requireHardLinkCreationAvailable(
            at: workspace.path("hard-link-probe-link"),
            for: probeExisting
        )

        try LeakChecker.expectNoLeak {
            try fileSystem.createDirectory(at: directory)
            try fileSystem.createFile(at: directory.appending("file.txt"))
            try fileSystem.createSymlink(at: directory.appending("link"), pointingTo: "file.txt")
            try fileSystem.createHardLink(
                at: directory.appending("hard-link"),
                for: directory.appending("file.txt")
            )
            try fileSystem.removeItem(at: directory)
        }

    }


    @Test
    func `Failed removal does not leak resources`() throws {

        let missing = workspace.path("missing")

        try LeakChecker.expectNoLeak {
            #expect(throws: PlatformError.self) {
                try fileSystem.removeItem(at: missing)
            }
        }

    }


    @Test
    func `Copy does not leak resources`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(at: "src", sampleTreeFixture)
        let dst = workspace.path("dst")

        try LeakChecker.expectNoLeak {
            try fileSystem.copyItem(at: src, to: dst)
            try fileSystem.removeItem(at: dst)
        }

    }


    #if !canImport(WinSDK)
    @Test
    func `Copy collecting unsupported entries does not leak resources`() throws {

        let src = try workspace.makeFixture(at: "src", sampleTreeFixture)
        try workspace.makeFifo(at: src.appending("fifo"))
        let dst = workspace.path("dst")

        try LeakChecker.expectNoLeak {
            let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()
            #expect(report != nil)
            try fileSystem.removeItem(at: dst)
        }

    }
    #endif


    #if canImport(WinSDK)
    @Test
    func `Copy collecting unsupported entries does not leak resources`() throws {

        let junctionTarget = try workspace.makeDirectory(at: "junction-target")
        let src = try workspace.makeFixture(at: "src", sampleTreeFixture)
        try workspace.makeJunction(at: src.appending("junction"), pointingTo: junctionTarget)
        let dst = workspace.path("dst")

        try LeakChecker.expectNoLeak {
            let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()
            #expect(report != nil)
            try fileSystem.removeItem(at: dst)
        }

    }
    #endif


    @Test
    func `Aborted copy does not leak resources`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "clash": [
                        "child.txt": .file(contents: "src child")
                    ]
                ]
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "sub": [
                    "clash": .file(contents: "dst clash")
                ]
            ]
        )

        try LeakChecker.expectNoLeak {
            #expect(throws: PlatformError.self) {
                try fileSystem.copyItem(
                    at: src,
                    to: dst,
                    options: .init(existingTarget: .overwrite),
                    errorStrategy: .abortOnError
                )
            }
        }

    }


    @Test(arguments: [.overwrite, .skip] as [ExistingTargetOption])
    func `Copy merging into an existing tree does not leak resources`(
        option: ExistingTargetOption
    ) throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file"),
                "link": .symlink(target: "file.txt"),
                "sub": [
                    "nested.txt": .file(contents: "src nested"),
                    "new.txt": .file(contents: "src new"),
                    "deeper": [
                        "deep.txt": .file(contents: "src deep")
                    ],
                    "fresh": [
                        "fresh.txt": .file(contents: "src fresh")
                    ],
                ],
            ]
        )
        let dst = workspace.path("dst")

        // The destination is made anew for every copy, so each one merges into existing directories
        // on two levels and makes a new directory inside one of them.
        try LeakChecker.expectNoLeak {
            try workspace.makeFixture(
                at: "dst",
                [
                    "file.txt": .file(contents: "dst file"),
                    "sub": [
                        "nested.txt": .file(contents: "dst nested"),
                        "keep.txt": .file(contents: "dst keep"),
                        "deeper": [
                            "deep.txt": .file(contents: "dst deep"),
                            "keep.txt": .file(contents: "dst deeper keep"),
                        ],
                    ],
                    "only-dst": [
                        "only.txt": .file(contents: "dst only")
                    ],
                ]
            )
            try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: option))
            try fileSystem.removeItem(at: dst)
        }

    }


    // The copy ends at its root in its first step, once it has made the directory context and, on
    // Windows, opened the existing target, which is the source root. It reports nothing there, so
    // the test checks that the first step completes the copy.
    @Test(arguments: [.overwrite, .skip] as [ExistingTargetOption])
    func `Copy of a directory onto itself does not leak resources`(
        option: ExistingTargetOption
    ) throws {

        let src = try workspace.makeFixture(at: "src", sampleTreeFixture)

        // Nothing is written, so every copy starts from the same tree.
        try LeakChecker.expectNoLeak {
            var handler = CopyItemHandler(
                srcRootPath: src,
                dstRootPath: src,
                options: .init(existingTarget: option),
                errorStrategy: .collectAndReturn
            )
            // Required: the result of a copy that has not completed cannot be read.
            try #require(handler.copyStep() == .completed)
            #expect(handler.reportResult().makeItemErrorReport() == nil)
        }

    }


    // The source directory found to be the destination root is left out once its basic info has been
    // read, on Windows through a handle opened on it.
    @Test
    func `Copy reaching its destination root inside the source does not leak resources`() throws {

        // No link, which the copy could only make with the privilege to create links.
        let src = try workspace.makeFixture(
            at: "src",
            [
                "file": .file(contents: "contents"),
                "sub": [
                    "nested": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = src.appending("copy")
        // Far above the steps the copy takes: one that missed its destination root would copy into
        // its own output level after level.
        let stepLimit = 100

        try LeakChecker.expectNoLeak {
            var handler = CopyItemHandler(
                srcRootPath: src,
                dstRootPath: dst,
                errorStrategy: .collectAndReturn
            )
            var steps = 1
            while handler.copyStep() == .paused {
                steps += 1
                try #require(steps <= stepLimit, "The copy did not complete within \(stepLimit) steps")
            }
            let report = handler.reportResult().makeItemErrorReport()
            #expect(
                report?.errors.contains {
                    $0.itemRelativePath == "copy"
                        && $0.operation == .copyContents
                        && $0.kind == .invalidInput
                } == true
            )
            try fileSystem.removeItem(at: dst)
        }

    }


    // The existing directory of the destination found to be the source root is left out, on Windows
    // once it has been opened.
    @Test(arguments: [.overwrite, .skip] as [ExistingTargetOption])
    func `Copy meeting its source root inside the destination does not leak resources`(
        option: ExistingTargetOption
    ) throws {

        let dst = try workspace.makeFixture(at: "dst", ["sub": ["sub": [:]]])
        let src = dst.appending("sub")

        // The source holds only the directory whose target is the source root, so no copy adds an
        // entry and the copies repeat on the same tree.
        try LeakChecker.expectNoLeak {
            let report = fileSystem.copyItem(
                at: src,
                to: dst,
                options: .init(existingTarget: option),
                errorStrategy: .collectAndReturn
            ).makeItemErrorReport()
            #expect(
                report?.errors.contains {
                    $0.itemRelativePath == "sub"
                        && $0.operation == .copyContents
                        && $0.kind == .invalidInput
                } == true
            )
        }

    }


    @Test
    func `Copy reporting a sub-tree error does not leak resources`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "a-file": .file(contents: "a"),
                "locked": [
                    "inner": .file(contents: "inner contents")
                ],
                "z-file": .file(contents: "z"),
            ]
        )
        let locked = src.appending("locked")
        let dst = workspace.path("dst")
        // Registered first: on Windows the denial is installed before the check that may cancel
        // the test.
        defer { restoreListing(of: locked) }
        // The directory carries no named stream: on Windows denying FILE_LIST_DIRECTORY also denies
        // reading its streams, which would take the copy down a second failure path.
        try denyListing(of: locked)

        try LeakChecker.expectNoLeak {
            let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()
            #expect(
                report?.errors.contains {
                    $0.itemRelativePath == "locked"
                        && $0.operation == .copyContents
                        && $0.kind == .permissionDenied
                } == true
            )
            restoreListing(of: dst.appending("locked"))
            try fileSystem.removeItem(at: dst)
        }

    }


    @Test
    func `Copy skipped or aborted by item callback does not leak resources`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file"),
                "skipped-dir": [
                    "inner.txt": .file(contents: "inner"),
                ],
                "sub": [
                    "deep": [
                        "nested.txt": .file(contents: "nested"),
                    ],
                ],
            ]
        )
        let dst = workspace.path("dst")

        try LeakChecker.expectNoLeak {
            try fileSystem.copyItem(at: src, to: dst) { item in
                if item.name == "skipped-dir" { return .skip }
                if item.relativePath == "sub/deep" { return .abort }
                return .copy
            }
            try fileSystem.removeItem(at: dst)
        }

    }


    @Test
    func `Move does not leak resources`() throws {

        let file = try workspace.makeFile(at: "file-a.txt", contents: "contents")
        let movedFile = workspace.path("file-b.txt")
        let directory = try workspace.makeDirectory(at: "dir-a")
        let movedDirectory = workspace.path("dir-b")

        try LeakChecker.expectNoLeak {
            try fileSystem.moveItem(at: file, to: movedFile)
            try fileSystem.moveItem(at: movedFile, to: file)
            try fileSystem.moveItem(at: directory, to: movedDirectory)
            try fileSystem.moveItem(at: movedDirectory, to: directory)
        }

    }


    @Test
    func `Failed move does not leak resources`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        let existingDst = try workspace.makeFile(at: "existing.txt", contents: "occupied")
        let missing = workspace.path("missing")

        try LeakChecker.expectNoLeak {
            #expect(throws: PlatformError.self) {
                try fileSystem.moveItem(at: missing, to: workspace.path("dst.txt"))
            }
            #expect(throws: PlatformError.self) {
                try fileSystem.moveItem(at: src, to: existingDst, onExistingTarget: .error)
            }
        }

    }

}
