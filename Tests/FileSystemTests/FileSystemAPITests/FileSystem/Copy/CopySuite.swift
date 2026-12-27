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
    /// tests in Metadata/BSD. On Windows the directory keeps its whole security descriptor, its
    /// DACL, owner and group; Metadata/Windows checks that it is left unchanged.
    static var overwrittenExistingDirPolicy: FileSystemTestSupport.ItemComparisonPolicy {
        #if canImport(Darwin) || os(FreeBSD)
        .copiedItem.excluding(.creationTime)
        #elseif canImport(WinSDK)
        .copiedItem.excluding([.permissions, .ownership])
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


    /// Keeps the copy from entering the directory at `path`, cancelling the test where the
    /// process is not bound by what keeps it out: POSIX takes every permission away, and Windows
    /// installs a protected DACL that denies everyone listing it and allows everything else.
    static func makeUnenterable(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(permission: .listDirectory, accessMode: .denyAccess, trustee: .everyone),
            .init(permission: .genericAll, trustee: .everyone),
        ])
        try FileSystemTestSupport.setProtectedNativeWindowsDacl(
            dacl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try FileSystemTestSupport.requireListingDenied(at: path, sourceLocation: sourceLocation)
        #else
        try FileSystemTestSupport.requirePermissionChecksEnforced(sourceLocation: sourceLocation)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: path.string
        )
        #endif
    }


    /// Gives the directory at `path` back the access `makeUnenterable(at:)` takes away, which a
    /// copy of it takes too, so that the workspace can be removed.
    static func restoreAccess(at path: FilePath) {
        #if canImport(WinSDK)
        let dacl = WindowsRawAcl(entries: [
            .init(permission: .genericAll, trustee: .everyone)
        ])
        try? FileSystemTestSupport.setProtectedNativeWindowsDacl(dacl, at: path, followSymlink: false)
        #else
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: path.string
        )
        #endif
    }


    /// The errors a copy with the default options reports for a source directory at `path` that
    /// `makeUnenterable(at:)` keeps it from entering: its contents, and what else fails to be read
    /// through a handle to it. Linux and Android read the flags of a directory when they cache its
    /// metadata, before entering it. Apple platforms, Linux, Android and FreeBSD read its extended
    /// attributes (and Apple platforms its ACL) when they commit its copy, which `committed` says
    /// the copy got to.
    static func unenterableDirectoryErrors(
        at path: FilePath,
        committed: Bool
    ) -> [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)] {
        #if canImport(Darwin)
        let commitErrors = [
            (path, .copyExtendedAttributes, .permissionDenied),
            (path, .copyDarwinACL, .permissionDenied),
        ] as [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)]
        return [(path, .copyContents, .permissionDenied)] + (committed ? commitErrors : [])
        #elseif os(Linux) || os(Android)
        let commitErrors = [
            (path, .copyExtendedAttributes, .permissionDenied),
        ] as [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)]
        return [(path, .copyAttributes, .permissionDenied), (path, .copyContents, .permissionDenied)]
            + (committed ? commitErrors : [])
        #elseif os(FreeBSD)
        let commitErrors = [
            (path, .copyExtendedAttributes, .permissionDenied),
        ] as [(FilePath, RecursiveCopyResult.ItemOperation, PlatformErrorKind)]
        return [(path, .copyContents, .permissionDenied)] + (committed ? commitErrors : [])
        #else
        return [(path, .copyContents, .permissionDenied)]
        #endif
    }


    /// Policy for the copy of a source directory that `makeUnenterable(at:)` kept the copy from
    /// entering, once `restoreAccess(at:)` has opened it to the test: it took the restricted
    /// permissions of its source, which the earlier snapshot does not have. On Windows writing the
    /// DACL of a directory also pushes its access time, that of the source after the snapshot,
    /// which the copy carries over, and that of the copy after the copy.
    static var unenterableDirectoryPolicy: FileSystemTestSupport.ItemComparisonPolicy {
        #if canImport(WinSDK)
        .copiedItem.excluding([.permissions, .accessTime])
        #else
        .copiedItem.excluding(.permissions)
        #endif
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

    #if canImport(WinSDK)
    /// System items of SYSTEM and TrustedInstaller that a test may copy from. A test only ever reads
    /// them.
    static let windowsSystemFileCandidates: [FilePath] = [
        #"C:\Windows\System32\drivers\etc\hosts"#,
        #"C:\Windows\System32\drivers\etc\services"#,
        #"C:\Windows\System32\drivers\etc\protocol"#,
    ]
    static let windowsSystemDirectoryCandidates: [FilePath] = [
        #"C:\Windows\System32\drivers\etc"#,
    ]


    /// Returns the first of `candidates` that suits the test, belongs to another owner than the one
    /// the process gives its own items (`TokenOwner`) and can be read, cancelling the test when there
    /// is none. The read is checked as the copy opens: a file without backup semantics, a directory
    /// with them.
    ///
    /// The candidates are system items, which a test only ever reads. An owner the process may still
    /// assign is no reason to skip a candidate here: `requireOwnerNotAssignable` cancels for it.
    static func requireReadableItemOfAnotherUser(
        among candidates: [FilePath],
        where isSuitable: (FilePath) -> Bool = { _ in true },
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let tokenOwner = try FileSystemTestSupport.currentTokenOwner(sourceLocation: sourceLocation)
        let item = candidates.first { candidate in
            guard
                isSuitable(candidate),
                let security = try? FileSystemTestSupport.ItemMetadata.captureSecurity(at: candidate),
                security.owner.rawId != tokenOwner
            else { return false }
            let attributes = candidate.withPlatformString { GetFileAttributesW($0) }
            guard attributes != INVALID_FILE_ATTRIBUTES else { return false }
            let isDirectory = attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
            let handle = candidate.withPlatformString { candidatePointer in
                CreateFileW(
                    candidatePointer,
                    DWORD(READ_CONTROL) | DWORD(FILE_READ_DATA),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                    nil,
                    DWORD(OPEN_EXISTING),
                    isDirectory ? DWORD(FILE_FLAG_BACKUP_SEMANTICS) : 0,
                    nil
                )
            }
            guard let handle, handle != INVALID_HANDLE_VALUE else { return false }
            CloseHandle(handle)
            return true
        }
        guard let item else {
            try Test.cancel(
                "None of \(candidates) is a suitable, readable item of another owner",
                sourceLocation: sourceLocation
            )
        }
        return item
    }


    /// The owner and group the process gives the items it creates in `directory`, read from a probe
    /// file created there and removed again. Expected default identities are taken from here rather
    /// than from the token: over SMB or in a container the token does not tell.
    static func defaultIdentity(
        in directory: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FileSystemTestSupport.ItemMetadata.Security.Ownership {
        let probe = directory.appending("default-identity-probe-\(UUID().uuidString)")
        try #require(
            FileManager.default.createFile(atPath: probe.string, contents: nil),
            sourceLocation: sourceLocation
        )
        defer { try? FileManager.default.removeItem(atPath: probe.string) }
        return try FileSystemTestSupport.ItemMetadata.captureSecurity(
            at: probe,
            sourceLocation: sourceLocation
        ).ownership
    }


    /// An owner the process may give an item other than the one it gives its new items in `directory`,
    /// cancelling the test when there is none: the user for an elevated token, an owner group such as
    /// Administrators in a container, none for a plain user.
    static func requireAssignableOwner(
        otherThanDefaultIn directory: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> PlatformIdentity {
        let defaultOwner = try defaultIdentity(in: directory, sourceLocation: sourceLocation).owner.rawId
        return try FileSystemTestSupport.requireReplacementOwner(
            excluding: defaultOwner,
            sourceLocation: sourceLocation
        )
    }


    /// The Modify rights in SDDL, for the entries of DACL fixtures: everything but `WRITE_DAC`,
    /// `WRITE_OWNER` and `FILE_DELETE_CHILD`.
    static let windowsModifyRights = "0x1301bf"


    /// Installs on the directory at `path` a protected DACL that grants the current user full control
    /// of the directory itself only, and gives the items later created in it nothing but the
    /// inheritable entries of `inheritableEntries`, in SDDL. Restore with
    /// `restoreEveryoneFullAccess(at:)`.
    static func restrictNewItems(
        inDirectoryAt path: FilePath,
        to inheritableEntries: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let user = try FileSystemTestSupport.currentUserIdentity(sourceLocation: sourceLocation).rawId
        let dacl = try FileSystemTestSupport.makeWindowsDacl(
            fromSddl: "D:P(A;;FA;;;\(user.string))\(inheritableEntries)",
            sourceLocation: sourceLocation
        )
        try FileSystemTestSupport.setProtectedNativeWindowsDacl(
            dacl,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    /// Gives everyone full access to the directory at `path` through a protected DACL, so that the
    /// workspace can remove it whatever the test leaves behind; call from a `defer`. The directory is
    /// opened with `WRITE_DAC` alone, which a fixture denying `READ_CONTROL` still grants. Only the
    /// directory itself is sure to take it: an item in it whose DACL grants no `WRITE_DAC` keeps its
    /// own and is removed through the `FILE_DELETE_CHILD` of the directory.
    ///
    /// The propagating `SetSecurityInfo` reads the current security descriptor of a directory first,
    /// which takes `READ_CONTROL`; where it fails, the DACL is written alone through
    /// `SetKernelObjectSecurity`, without reaching the items in the directory.
    static func restoreEveryoneFullAccess(at path: FilePath) {
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            )
        ])
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(WRITE_DAC),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return }
        defer { CloseHandle(handle) }
        dacl.withUnsafePACL { daclPointer in
            let result = SetSecurityInfo(
                handle,
                SE_FILE_OBJECT,
                DWORD(DACL_SECURITY_INFORMATION) | DWORD(PROTECTED_DACL_SECURITY_INFORMATION),
                nil,
                nil,
                daclPointer,
                nil
            )
            guard result != ERROR_SUCCESS else { return }
            var descriptor = SECURITY_DESCRIPTOR()
            guard
                InitializeSecurityDescriptor(&descriptor, DWORD(SECURITY_DESCRIPTOR_REVISION)),
                SetSecurityDescriptorDacl(&descriptor, true, daclPointer, false),
                SetSecurityDescriptorControl(
                    &descriptor,
                    SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED),
                    SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED)
                )
            else { return }
            _ = SetKernelObjectSecurity(handle, DWORD(DACL_SECURITY_INFORMATION), &descriptor)
        }
    }


    /// Asserts that the item at `path` has the DACL of `reference`, an item of the same shape created
    /// natively for the comparison: the same entries, protection and auto-inheritance.
    static func expectDacl(
        at path: FilePath,
        matchesNativeReferenceAt reference: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let actual = try FileSystemTestSupport.ItemMetadata.captureSecurity(
            at: path,
            sourceLocation: sourceLocation
        ).permissions
        let expected = try FileSystemTestSupport.ItemMetadata.captureSecurity(
            at: reference,
            sourceLocation: sourceLocation
        ).permissions
        FileSystemTestSupport.expectWindowsAcl(actual.dacl, matches: expected.dacl, sourceLocation: sourceLocation)
        #expect(actual.isProtected == expected.isProtected, sourceLocation: sourceLocation)
        #expect(actual.isAutoInherited == expected.isAutoInherited, sourceLocation: sourceLocation)
    }


    /// Opens the item at `path` for `access`, sharing it only as `share` allows, and keeps it open
    /// until the returned holder is released. The open uses backup semantics, so `path` may name a
    /// directory, and does not follow a symbolic link; `path` may also be the path form
    /// `item:name:$DATA` of a named stream.
    ///
    /// Sharing only applies between opens with data access or `DELETE`: a holder with
    /// `FILE_READ_ATTRIBUTES` alone keeps no open out.
    static func holdWindowsItem(
        at path: FilePath,
        access: DWORD,
        share: DWORD,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsItemHolder {
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                access,
                share,
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        let error = GetLastError()
        let heldHandle = try #require(
            handle == INVALID_HANDLE_VALUE ? nil : handle,
            "Opening \(path) failed with error \(error)",
            sourceLocation: sourceLocation
        )
        return WindowsItemHolder(handle: heldHandle)
    }


    /// An item held open through a handle of its own; releasing it closes the handle.
    final class WindowsItemHolder {

        private var handle: HANDLE?


        fileprivate init(handle: HANDLE) {
            self.handle = handle
        }


        func release() {
            if let handle {
                CloseHandle(handle)
            }
            handle = nil
        }


        deinit {
            release()
        }

    }
    #endif

}
