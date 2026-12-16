import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Root errors")
    struct RootErrorTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.RootErrorTests {

    @Test
    func `A missing source copies nothing under every strategy`() throws {

        let src = workspace.path("missing-src")
        let dstAbort = workspace.path("dst-abort")
        let dstThrow = workspace.path("dst-throw")
        let dstReturn = workspace.path("dst-return")
        let dstIgnore = workspace.path("dst-ignore")

        let abortError = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(at: src, to: dstAbort, errorStrategy: .abortOnError)
        }
        #expect(abortError?.kind == .notFound)

        let thrownReport = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: dstThrow)
        }
        try CopyTests.expectReport(
            thrownReport,
            srcRoot: src,
            dstRoot: dstThrow,
            errors: [("", .getSrcMetadata, .notFound)]
        )

        let returnedReport = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()
        try CopyTests.expectReport(
            returnedReport,
            srcRoot: src,
            dstRoot: dstReturn,
            errors: [("", .getSrcMetadata, .notFound)]
        )

        try fileSystem.copyItem(at: src, to: dstIgnore, errorStrategy: .ignoreAll)

        for dst in [dstAbort, dstThrow, dstReturn, dstIgnore] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    @Test
    func `A missing source copies nothing without an error under every strategy ignoring getSrcMetadata`() throws {

        let src = workspace.path("missing-src")
        let dstAbort = workspace.path("dst-abort")
        let dstThrow = workspace.path("dst-throw")
        let dstReturn = workspace.path("dst-return")

        try fileSystem.copyItem(
            at: src,
            to: dstAbort,
            errorStrategy: .abortOnError(ignoringErrorsOf: .getSrcMetadata)
        )

        try fileSystem.copyItem(
            at: src,
            to: dstThrow,
            errorStrategy: .collectAndThrow(ignoringErrorsOf: .getSrcMetadata)
        )

        let result = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            errorStrategy: .collectAndReturn(ignoringErrorsOf: .getSrcMetadata)
        )
        #expect(result.itemErrors == nil)

        for dst in [dstAbort, dstThrow, dstReturn] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    @Test
    func `An unsupported root copies nothing under every strategy`() throws {

        #if canImport(WinSDK)
        // A junction: a name-surrogate reparse point that is not a symlink.
        let junctionTarget = try workspace.makeDirectory(at: "junction-target")
        let src = try workspace.makeJunction(at: "src-junction", pointingTo: junctionTarget)
        #else
        let src = try workspace.makeFifo(at: "src-fifo")
        #endif
        let dstAbort = workspace.path("dst-abort")
        let dstThrow = workspace.path("dst-throw")
        let dstReturn = workspace.path("dst-return")
        let dstIgnore = workspace.path("dst-ignore")

        let abortError = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(at: src, to: dstAbort, errorStrategy: .abortOnError)
        }
        #expect(abortError?.kind == .unsupported)

        let thrownReport = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: dstThrow)
        }
        try CopyTests.expectReport(
            thrownReport,
            srcRoot: src,
            dstRoot: dstThrow,
            errors: [("", .copyContents, .unsupported)]
        )

        let returnedReport = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()
        try CopyTests.expectReport(
            returnedReport,
            srcRoot: src,
            dstRoot: dstReturn,
            errors: [("", .copyContents, .unsupported)]
        )

        try fileSystem.copyItem(at: src, to: dstIgnore, errorStrategy: .ignoreAll)

        for dst in [dstAbort, dstThrow, dstReturn, dstIgnore] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    #if canImport(WinSDK)
    @Test(arguments: [.afUnix, .lxFifo, .lxChr, .lxBlk] as [WindowsReparseTag])
    func `A root with the reparse tag of a Unix domain socket or a WSL special file is unsupported`(tag: WindowsReparseTag) throws {

        let src = try workspace.makeFile(at: "src")
        let dst = workspace.path("dst")
        // The workspace's own removal through Foundation may not delete it.
        defer { _ = src.withPlatformString { DeleteFileW($0) } }
        try Support.setUnhandledReparseTag(tag, on: src)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(at: src, to: dst, errorStrategy: .abortOnError)
        }

        #expect(error?.kind == .unsupported)
        try Support.expectItemNotExistNoFollow(at: dst)

    }
    #endif


    @Test
    func `An unsupported root copies nothing without an error under every strategy ignoring copyContents`() throws {

        #if canImport(WinSDK)
        // A junction: a name-surrogate reparse point that is not a symlink.
        let junctionTarget = try workspace.makeDirectory(at: "junction-target")
        let src = try workspace.makeJunction(at: "src-junction", pointingTo: junctionTarget)
        #else
        let src = try workspace.makeFifo(at: "src-fifo")
        #endif
        let dstAbort = workspace.path("dst-abort")
        let dstThrow = workspace.path("dst-throw")
        let dstReturn = workspace.path("dst-return")

        try fileSystem.copyItem(
            at: src,
            to: dstAbort,
            errorStrategy: .abortOnError(ignoringErrorsOf: .copyContents)
        )

        try fileSystem.copyItem(
            at: src,
            to: dstThrow,
            errorStrategy: .collectAndThrow(ignoringErrorsOf: .copyContents)
        )

        let result = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            errorStrategy: .collectAndReturn(ignoringErrorsOf: .copyContents)
        )
        #expect(result.itemErrors == nil)

        for dst in [dstAbort, dstThrow, dstReturn] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    @Test
    func `A missing destination parent copies nothing under every strategy`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dstAbort = workspace.path("missing-abort/dst")
        let dstThrow = workspace.path("missing-throw/dst")
        let dstReturn = workspace.path("missing-return/dst")
        let dstIgnore = workspace.path("missing-ignore/dst")

        let abortError = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(at: src, to: dstAbort, errorStrategy: .abortOnError)
        }
        #expect(abortError?.kind == .notFound)

        let thrownReport = try CopyTests.requireThrownReport {
            try fileSystem.copyItem(at: src, to: dstThrow)
        }
        try CopyTests.expectReport(
            thrownReport,
            srcRoot: src,
            dstRoot: dstThrow,
            errors: [("", .copyContents, .notFound)]
        )

        let returnedReport = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()
        try CopyTests.expectReport(
            returnedReport,
            srcRoot: src,
            dstRoot: dstReturn,
            errors: [("", .copyContents, .notFound)]
        )

        try fileSystem.copyItem(at: src, to: dstIgnore, errorStrategy: .ignoreAll)

        for dst in [dstAbort, dstThrow, dstReturn, dstIgnore] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    @Test
    func `A missing destination parent copies nothing without an error under every strategy ignoring copyContents`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dstAbort = workspace.path("missing-abort/dst")
        let dstThrow = workspace.path("missing-throw/dst")
        let dstReturn = workspace.path("missing-return/dst")

        try fileSystem.copyItem(
            at: src,
            to: dstAbort,
            errorStrategy: .abortOnError(ignoringErrorsOf: .copyContents)
        )

        try fileSystem.copyItem(
            at: src,
            to: dstThrow,
            errorStrategy: .collectAndThrow(ignoringErrorsOf: .copyContents)
        )

        let result = fileSystem.copyItem(
            at: src,
            to: dstReturn,
            errorStrategy: .collectAndReturn(ignoringErrorsOf: .copyContents)
        )
        #expect(result.itemErrors == nil)

        for dst in [dstAbort, dstThrow, dstReturn] {
            try Support.expectItemNotExistNoFollow(at: dst)
        }

    }


    #if canImport(WinSDK)
    /// The kind of the source root.
    enum SourceKind: String, CaseIterable {
        case file
        case fileLink
        case directory
    }


    @Test(arguments: SourceKind.allCases)
    func `Copying to a missing volume root reports copyContents notFound at the root`(sourceKind: SourceKind) throws {

        // A volume root has no last component, so a file or a symbolic link has no parent directory to make its
        // temporary item in. No volume has the zero GUID.
        let dst = #"\\?\Volume{00000000-0000-0000-0000-000000000000}\"# as FilePath
        let src = switch sourceKind {
            case .file: try workspace.makeFile(at: "src", contents: "src file")
            case .fileLink:
                try workspace.makeSymlink(
                    at: "src",
                    pointingTo: workspace.makeFile(at: "target", contents: "target file")
                )
            case .directory: try workspace.makeDirectory(at: "src")
        }

        let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()
        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyContents, .notFound)])

    }
    #endif


    @Test
    func `Aborting when the root cannot be entered leaves its copy empty and without its source times`() throws {

        /// Collects every error, and aborts the copy at the first that leaves out the contents of
        /// an item.
        struct AbortOnContents: FileOperationOptions.RecursiveCopyErrorStrategyProtocol {
            func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
                (collectError: true, abort: error.operation == .copyContents)
            }
            func reportResult(_ result: RecursiveCopyResult) throws(Never) -> RecursiveCopyResult {
                result
            }
        }

        let src = try workspace.makeFixture(
            at: "src",
            [
                "inner": .file(contents: "inner contents")
            ]
        )
        let dst = workspace.path("dst")
        defer {
            CopyTests.restoreAccess(at: src)
            CopyTests.restoreAccess(at: dst)
        }
        try CopyTests.makeUnenterable(at: src)
        let srcTimes = try FileSystemTestSupport.ItemMetadata.Times.capture(at: src)

        let report = fileSystem.copyItem(at: src, to: dst, errorStrategy: AbortOnContents()).makeItemErrorReport()
        // The copy of the root takes the restricted permissions of its source, also when it aborts
        CopyTests.restoreAccess(at: dst)

        try CopyTests.expectReport(
            report,
            srcRoot: src,
            dstRoot: dst,
            errors: CopyTests.unenterableDirectoryErrors(at: "", committed: false)
        )
        #expect(try CopyTests.entryCount(of: dst) == 0)
        #expect(try FileSystemTestSupport.ItemMetadata.Times.capture(at: dst).modification != srcTimes.modification)

    }


    // On Linux and Android the copy fails to read the flags of the root before it creates its copy,
    // and gets past that only because the metadata steps are ignored; elsewhere the contents of the
    // root are the first to fail
    @Test
    func `Aborting ignoring metadata when the root cannot be entered throws permission denied and leaves its copy empty`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "inner": .file(contents: "inner contents")
            ]
        )
        let dst = workspace.path("dst")
        defer {
            CopyTests.restoreAccess(at: src)
            CopyTests.restoreAccess(at: dst)
        }
        try CopyTests.makeUnenterable(at: src)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.copyItem(
                at: src,
                to: dst,
                errorStrategy: .abortOnError(ignoringErrorsOf: .metadata)
            )
        }
        // The copy of the root takes the restricted permissions of its source, also when it aborts
        CopyTests.restoreAccess(at: dst)

        #expect(error?.kind == .permissionDenied)
        #expect(try CopyTests.entryCount(of: dst) == 0)

    }


    @Test
    func `Existing-target error returns a report instead of throwing`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file")
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "keep.txt": .file(contents: "dst keep")
            ]
        )
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        let report = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .error),
            errorStrategy: .collectAndReturn
        ).makeItemErrorReport()

        try CopyTests.expectReport(report, srcRoot: src, dstRoot: dst, errors: [("", .copyContents, .alreadyExists)])
        try Support.expectTree(at: dst, matches: dstSnapshot, using: .unchanged)

    }

}
