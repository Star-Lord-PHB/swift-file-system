import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests {

    @Suite("Copy")
    struct CopyTests {}

}



// Helpers shared by more than one copy suite.
extension FileSystemAPITests.CopyTests {

    // The most bytes one content step transfers: the platform's block size. Block-related
    // assertions refer to this constant instead of spelling the size out.
    #if canImport(Darwin) || canImport(WinSDK)
    static let contentCopyChunkSize = 1 << 20
    #else
    static let contentCopyChunkSize = 8 << 20
    #endif


    /// Policy for an existing directory whose metadata the copy overwrites in place.
    ///
    /// On Darwin and FreeBSD the copy writes the creation time by lowering the destination's
    /// birth time, which cannot raise an older value; the direction semantics get their own
    /// tests in Metadata/BSD. On Windows the directory keeps its own DACL; Metadata/Windows
    /// checks that it is left unchanged.
    static var overwrittenExistingDirPolicy: FileSystemTestSupport.ItemComparisonPolicy {
        #if canImport(Darwin) || os(FreeBSD)
        .copiedItem.excluding(.creationTime)
        #elseif canImport(WinSDK)
        .copiedItem.excluding(.permissions)
        #else
        .copiedItem
        #endif
    }


    /// The number of entries in the directory at `directory`, temporary items included.
    static func entryCount(of directory: FilePath) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: directory.string).count
    }


    /// Asserts a report's root paths and its complete error list. The comparison is
    /// deliberately unordered (directory enumeration order is platform-dependent), and an
    /// item may legitimately appear once per failed operation.
    static func expectReport(
        _ report: RecursiveCopyResult.ItemErrorReport?,
        srcRoot: FilePath,
        dstRoot: FilePath,
        errors expectedErrors: [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let report = try #require(report, sourceLocation: sourceLocation)
        #expect(report.srcRootPath == srcRoot, sourceLocation: sourceLocation)
        #expect(report.dstRootPath == dstRoot, sourceLocation: sourceLocation)
        let collected = report.errors
            .map { "\($0.itemRelativePath.string) | \($0.operation) | \($0.kind)" }
            .sorted()
        let expected = expectedErrors
            .map { "\($0.0.string) | \($0.1) | \($0.2)" }
            .sorted()
        #expect(collected == expected, sourceLocation: sourceLocation)
    }


    /// Runs `body`, requiring it to fail with the `collectAndThrow` shape — a `PlatformError`
    /// with kind `.unknown` and a `recursiveCopy` operation wrapping the collected report —
    /// and returns the report.
    static func requireThrownReport(
        by body: () throws -> Void,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> RecursiveCopyResult.ItemErrorReport {
        let error = #expect(throws: PlatformError.self, sourceLocation: sourceLocation) {
            try body()
        }
        let platformError = try #require(error, sourceLocation: sourceLocation)
        #expect(platformError.kind == .unknown, sourceLocation: sourceLocation)
        let report = try #require(
            platformError.underlyingError as? RecursiveCopyResult.ItemErrorReport,
            sourceLocation: sourceLocation
        )
        #expect(
            platformError.operation == .recursiveCopy(
                srcRootPath: report.srcRootPath,
                dstRootPath: report.dstRootPath
            ),
            sourceLocation: sourceLocation
        )
        return report
    }


    #if !canImport(WinSDK)
    /// The groups the process belongs to, its effective group included.
    static func memberGroups(sourceLocation: SourceLocation = #_sourceLocation) throws -> [gid_t] {
        let groupCount = getgroups(0, nil)
        try #require(groupCount >= 0, sourceLocation: sourceLocation)
        var groups = [gid_t](repeating: 0, count: Int(groupCount))
        let fetchedCount = groups.withUnsafeMutableBufferPointer { getgroups(groupCount, $0.baseAddress) }
        try #require(fetchedCount == groupCount, sourceLocation: sourceLocation)
        return groups + [getegid()]
    }


    /// Returns the first of `candidates` that suits the test, belongs to another user and can be read
    /// by the process, cancelling the test when there is none. Root owns the system's items itself, so
    /// it always cancels.
    ///
    /// The candidates are system items, which a test only ever reads.
    static func requireReadableItemOfAnotherUser(
        among candidates: [FilePath],
        where isSuitable: (FilePath) -> Bool = { _ in true },
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let item = candidates.first { candidate in
            guard
                isSuitable(candidate),
                let security = try? FileSystemTestSupport.ItemMetadata.captureSecurity(at: candidate)
            else { return false }
            return security.owner.rawId != geteuid() && candidate.withPlatformString { access($0, R_OK) } == 0
        }
        guard let item else {
            try Test.cancel(
                "None of \(candidates) is a suitable, readable item of another user",
                sourceLocation: sourceLocation
            )
        }
        return item
    }


    /// Returns a workspace whose new items get a group the process is not in, cancelling the test when
    /// there is none.
    ///
    /// Darwin gives a new item the group of its parent, so there the workspace goes under `/private/tmp`,
    /// which is in the wheel group. Elsewhere it takes the default parent of workspaces, which only gives
    /// such items in the manual flow of `TESTING.md` where root prepares a set-GID parent in another group.
    /// Root may give an item any group, so it always cancels.
    static func requireWorkspaceInForeignGroup(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FileSystemTestSupport.Workspace {
        if geteuid() == 0 {
            try Test.cancel("Root may give an item any group", sourceLocation: sourceLocation)
        }
        #if canImport(Darwin)
        let parentDirectory = FilePath("/private/tmp")
        #else
        let parentDirectory = FileSystemTestSupport.Workspace.parentDirectory
        #endif
        let workspace = try FileSystemTestSupport.Workspace(parentDirectory: parentDirectory)
        let group = try FileSystemTestSupport.ItemMetadata.captureSecurity(
            at: workspace.root,
            sourceLocation: sourceLocation
        ).group.rawId
        if try memberGroups(sourceLocation: sourceLocation).contains(group) {
            try Test.cancel(
                "New items under \(parentDirectory) get a group the process is in",
                sourceLocation: sourceLocation
            )
        }
        return workspace
    }


    /// The set-group-ID bit a new directory in `parent` inherits, empty when it inherits none. Linux gives a new
    /// directory that of a set-GID parent, Darwin never does. The probe directory at a fixed path in `parent` is
    /// removed again.
    static func inheritedSetGIDBit(
        in parent: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePermissions {
        let probe = parent.appending("setgid-probe")
        try #require(probe.withPlatformString { mkdir($0, 0o755) } == 0, sourceLocation: sourceLocation)
        let inheritedBit = try FileSystemTestSupport.ItemMetadata.captureSecurity(
            at: probe,
            sourceLocation: sourceLocation
        ).permissions.intersection(.setGroupID)
        try #require(probe.withPlatformString { rmdir($0) } == 0, sourceLocation: sourceLocation)
        return inheritedBit
    }


    // Read once: `getpwnam` returns a shared buffer, and the tests run in parallel.
    private static let nobodyIDs: (uid: uid_t, gid: gid_t)? = getpwnam("nobody").map {
        (uid: $0.pointee.pw_uid, gid: $0.pointee.pw_gid)
    }


    /// The owner and group of the `nobody` user, which only root may give an item. Cancels the test for
    /// any other user, or when there is no such user.
    static func requireRootAndForeignIdentity(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (owner: PlatformIdentity, group: PlatformIdentity) {
        if geteuid() != 0 {
            try Test.cancel("Requires root to give an item another owner", sourceLocation: sourceLocation)
        }
        guard let nobodyIDs else {
            try Test.cancel("No 'nobody' user to give an item to", sourceLocation: sourceLocation)
        }
        return (
            owner: .init(rawId: nobodyIDs.uid, platformKind: .user),
            group: .init(rawId: nobodyIDs.gid, platformKind: .group)
        )
    }
    #endif

}
