import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests {

    @Suite("Creation")
    struct CreationTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CreationTests {

    private var noReplacementPolicy: Support.ItemComparisonPolicy {
        .init(fields: [.logicalContents, .fileIdentifier])
    }


    /// A kind of link that can lead to a directory.
    enum DirectoryLink: String, CaseIterable {
        case symlink
        #if canImport(WinSDK)
        case junction
        #endif
    }


    /// Makes a link of kind `kind` named `link` to the existing directory `target`.
    private func makeLink(
        _ kind: DirectoryLink,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        switch kind {
            case .symlink:
                try workspace.makeSymlink(
                    at: "link",
                    pointingTo: target,
                    sourceLocation: sourceLocation
                )
            #if canImport(WinSDK)
            case .junction:
                try workspace.makeJunction(
                    at: "link",
                    pointingTo: target,
                    sourceLocation: sourceLocation
                )
            #endif
        }
    }


    /// Runs `body` while the item at `path` denies all access, and cancels the test where the
    /// process is not bound by that.
    private func withAccessDenied(
        toItemAt path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> Void
    ) throws {
        #if canImport(WinSDK)
        // The item cannot be opened by path again once it denies access, so this handle stays
        // open to give the access back.
        let handle = path.withPlatformString {
            CreateFileW(
                $0,
                DWORD(READ_CONTROL) | DWORD(WRITE_DAC),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS),
                nil
            )
        }
        try #require(
            handle != INVALID_HANDLE_VALUE,
            "CreateFileW failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(handle) }
        let denying = try Support.makeWindowsSecurityDescriptor(
            fromSddl: "D:P",
            sourceLocation: sourceLocation
        )
        let granting = try Support.makeWindowsSecurityDescriptor(
            fromSddl: "D:P(A;OICI;FA;;;WD)",
            sourceLocation: sourceLocation
        )
        try #require(
            denying.withUnsafeSdPtr {
                SetKernelObjectSecurity(handle, DWORD(DACL_SECURITY_INFORMATION), $0)
            },
            "SetKernelObjectSecurity failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
        defer {
            _ = granting.withUnsafeSdPtr {
                SetKernelObjectSecurity(handle, DWORD(DACL_SECURITY_INFORMATION), $0)
            }
        }
        try Support.requireAccessDenied(
            .readAttributes,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        #else
        try Support.requirePermissionChecksEnforced(sourceLocation: sourceLocation)
        try #require(
            path.withPlatformString { chmod($0, 0o000) } == 0,
            "chmod failed with errno \(errno)",
            sourceLocation: sourceLocation
        )
        defer { _ = path.withPlatformString { chmod($0, 0o755) } }
        #endif
        try body()
    }


    @Test
    func `Creates an empty file`() throws {

        let path = workspace.path("file")

        try fileSystem.createFile(at: path)

        let metadata = try Support.ItemMetadata.capture(at: path)
        #expect(metadata.type == .typeRegular)
        #expect(metadata.size == 0)
        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)

    }


    @Test
    func `Creates a file with content`() throws {

        let path = workspace.path("file")
        let content = ByteBuffer("Hello, Swift!".utf8)

        try fileSystem.createFile(at: path, contents: content)

        let metadata = try Support.ItemMetadata.capture(at: path)
        #expect(metadata.type == .typeRegular)
        #expect(metadata.size == UInt64(content.count))
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data(content))

    }


    @Test
    func `Creates a file with RawSpan content`() throws {

        let path = workspace.path("file")
        let content = ByteBuffer("Hello, RawSpan!".utf8)

        try fileSystem.createFile(at: path, contents: content.bytes)

        let metadata = try Support.ItemMetadata.capture(at: path)
        #expect(metadata.type == .typeRegular)
        #expect(metadata.size == UInt64(content.count))
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data(content))

    }


    @Test
    func `Creates an empty file with explicit nil or empty RawSpan contents`() throws {

        let nilPath = workspace.path("nil-contents")
        let emptySpanPath = workspace.path("empty-span-contents")

        try fileSystem.createFile(at: nilPath, contents: nil)
        try fileSystem.createFile(at: emptySpanPath, contents: RawSpan())

        for path in [nilPath, emptySpanPath] {
            let metadata = try Support.ItemMetadata.capture(at: path)
            #expect(metadata.type == .typeRegular)
            #expect(metadata.size == 0)
            #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)
        }

    }


    @Test
    func `Replace option creates missing file`() throws {

        let path = workspace.path("file")
        let content = ByteBuffer("new content".utf8)

        try fileSystem.createFile(
            at: path,
            replaceExisting: true,
            contents: content
        )

        let metadata = try Support.ItemMetadata.capture(at: path)
        #expect(metadata.type == .typeRegular)
        #expect(metadata.size == UInt64(content.count))
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data(content))

    }


    @Test
    func `Replace truncates existing file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "old content")

        try fileSystem.createFile(at: path, replaceExisting: true)

        let metadata = try Support.ItemMetadata.capture(at: path)
        #expect(metadata.type == .typeRegular)
        #expect(metadata.size == 0)
        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)

    }


    @Test
    func `Replace writes new file content`() throws {

        let path = try workspace.makeFile(at: "file", contents: "old content")
        let newContent = ByteBuffer("new content".utf8)

        try fileSystem.createFile(at: path, replaceExisting: true, contents: newContent)

        let metadata = try Support.ItemMetadata.capture(at: path)
        #expect(metadata.type == .typeRegular)
        #expect(metadata.size == UInt64(newContent.count))
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data(newContent))

    }


    @Test
    func `Replacing a directory with a file fails and preserves the directory`() throws {

        let directory = try workspace.makeDirectory(at: "directory")
        let child = try workspace.makeFile(
            at: "directory/child",
            contents: "existing contents"
        )
        let directorySnapshot = try Support.ItemSnapshot.capture(at: directory)
        let childSnapshot = try Support.ItemSnapshot.capture(at: child)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createFile(
                at: directory,
                replaceExisting: true,
                contents: ByteBuffer("replacement content".utf8)
            )
        }

        #expect(error?.kind.maybe(.isADirectory) == true)
        try Support.expectItem(at: directory, matches: directorySnapshot, using: noReplacementPolicy)
        try Support.expectItem(at: child, matches: childSnapshot, using: noReplacementPolicy)

    }


    @Test
    func `No-replace creation fails and preserves existing file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "original content")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createFile(
                at: path,
                contents: ByteBuffer("replacement content".utf8)
            )
        }

        #expect(error?.kind == .alreadyExists)
        try Support.expectItem(at: path, matches: snapshot, using: noReplacementPolicy)

    }


    @Test
    func `File creation fails when parent is missing`() throws {

        let parent = workspace.path("missing-parent")
        let path = workspace.path("missing-parent/file")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createFile(at: path)
        }

        #expect(error?.kind == .notFound)
        #expect(!fileSystem.itemExists(at: parent))
        #expect(!fileSystem.itemExists(at: path))

    }


    @Test
    func `Creates a directory`() throws {

        let path = workspace.path("directory")

        try fileSystem.createDirectory(at: path)

        #expect(try Support.ItemMetadata.capture(at: path).type == .typeDirectory)

    }


    @Test
    func `Directory creation fails when parent is missing`() throws {

        let parent = workspace.path("missing-parent")
        let path = workspace.path("missing-parent/directory")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(at: path)
        }

        #expect(error?.kind == .notFound)
        #expect(!fileSystem.itemExists(at: parent))
        #expect(!fileSystem.itemExists(at: path))

    }


    @Test
    func `Directory creation without intermediates fails and preserves existing dir`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(at: path)
        }

        #expect(error?.kind == .alreadyExists)
        try Support.expectItem(at: path, matches: snapshot, using: noReplacementPolicy)

    }


    @Test
    func `Creates missing intermediate dirs`() throws {

        let first = workspace.path("a")
        let second = workspace.path("a/b")
        let leaf = workspace.path("a/b/c")

        try fileSystem.createDirectory(
            at: leaf,
            withIntermediateDirectories: true
        )

        #expect(try Support.ItemMetadata.capture(at: first).type == .typeDirectory)
        #expect(try Support.ItemMetadata.capture(at: second).type == .typeDirectory)
        #expect(try Support.ItemMetadata.capture(at: leaf).type == .typeDirectory)

    }


    @Test(arguments: [
        ("missing/../leaf", "leaf"),
        ("missing/./leaf", "missing/leaf"),
        ("missing/leaf/.", "missing/leaf"),
    ] as [(String, FilePath)])
    func `Directory creation with intermediates creates the leaf dir of a path with dot components`(
        path: String,
        leaf: FilePath
    ) throws {

        // `workspace.path` would remove the dot components itself.
        try fileSystem.createDirectory(
            at: workspace.root.appending(path),
            withIntermediateDirectories: true
        )

        #expect(try Support.ItemMetadata.capture(at: workspace.path(leaf)).type == .typeDirectory)

    }


    @Test
    func `Directory creation with intermediates is a no-op for existing dir`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        try fileSystem.createDirectory(
            at: path,
            withIntermediateDirectories: true
        )

        try Support.expectItem(at: path, matches: snapshot, using: noReplacementPolicy)

    }


    @Test
    func `Directory creation with intermediates fails for existing file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "original content")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(
                at: path,
                withIntermediateDirectories: true
            )
        }

        #expect(error?.kind == .alreadyExists)
        try Support.expectItem(at: path, matches: snapshot, using: noReplacementPolicy)

    }


    @Test(arguments: DirectoryLink.allCases)
    func `Creates missing intermediate dirs below a link to a directory`(kind: DirectoryLink) throws {

        let target = try workspace.makeDirectory(at: "target")
        let link = try makeLink(kind, pointingTo: target)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)

        try fileSystem.createDirectory(
            at: link.appending("a/b"),
            withIntermediateDirectories: true
        )

        #expect(try Support.ItemMetadata.capture(at: target.appending("a")).type == .typeDirectory)
        #expect(try Support.ItemMetadata.capture(at: target.appending("a/b")).type == .typeDirectory)
        try Support.expectItem(at: link, matches: linkSnapshot, using: noReplacementPolicy)

    }


    @Test(arguments: DirectoryLink.allCases)
    func `Directory creation with intermediates is a no-op for a link to an existing dir`(
        kind: DirectoryLink
    ) throws {

        let target = try workspace.makeDirectory(at: "target")
        let link = try makeLink(kind, pointingTo: target)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)
        let targetSnapshot = try Support.ItemSnapshot.capture(at: target)

        try fileSystem.createDirectory(
            at: link,
            withIntermediateDirectories: true
        )

        try Support.expectItem(at: link, matches: linkSnapshot, using: noReplacementPolicy)
        try Support.expectItem(at: target, matches: targetSnapshot, using: noReplacementPolicy)

    }


    @Test
    func `Directory creation with intermediates fails for a symlink to a file`() throws {

        let target = try workspace.makeFile(at: "target", contents: "original content")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)
        let targetSnapshot = try Support.ItemSnapshot.capture(at: target)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(
                at: link,
                withIntermediateDirectories: true
            )
        }

        #expect(error?.kind == .alreadyExists)
        try Support.expectItem(at: link, matches: linkSnapshot, using: noReplacementPolicy)
        try Support.expectItem(at: target, matches: targetSnapshot, using: noReplacementPolicy)

    }


    @Test(arguments: DirectoryLink.allCases, ["link", "link/a/b"] as [FilePath])
    func `Directory creation with intermediates fails for a dangling link`(
        kind: DirectoryLink,
        path: FilePath
    ) throws {

        let target = try workspace.makeDirectory(at: "target")
        let link = try makeLink(kind, pointingTo: target)
        try FileManager.default.removeItem(atPath: target.string)
        let snapshot = try Support.ItemSnapshot.capture(at: link)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(
                at: workspace.path(path),
                withIntermediateDirectories: true
            )
        }

        #expect(error?.kind == .alreadyExists)
        try Support.expectItemNotExistNoFollow(at: target)
        try Support.expectItem(at: link, matches: snapshot, using: noReplacementPolicy)

    }


    @Test(arguments: ["link", "link/a/b"] as [FilePath])
    func `Directory creation with intermediates fails for a symlink loop`(path: FilePath) throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "link")
        let snapshot = try Support.ItemSnapshot.capture(at: link)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(
                at: workspace.path(path),
                withIntermediateDirectories: true
            )
        }

        #expect(error?.kind == .pathResolutionFailed)
        try Support.expectItem(at: link, matches: snapshot, using: noReplacementPolicy)

    }


    @Test(arguments: ["link", "link/a/b"] as [FilePath])
    func `Directory creation with intermediates fails for a symlink to an inaccessible dir`(
        path: FilePath
    ) throws {

        let locked = try workspace.makeDirectory(at: "locked")
        #if canImport(WinSDK)
        let target = locked
        #else
        // A directory that denies access can still be found, but nothing in it can.
        let target = try workspace.makeDirectory(at: "locked/target")
        #endif
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let snapshot = try Support.ItemSnapshot.capture(at: link)

        try withAccessDenied(toItemAt: locked) {

            let error = #expect(throws: PlatformError.self) {
                try fileSystem.createDirectory(
                    at: workspace.path(path),
                    withIntermediateDirectories: true
                )
            }

            #expect(error?.kind == .permissionDenied)

        }

        try Support.expectItem(at: link, matches: snapshot, using: noReplacementPolicy)

    }


    @Test
    func `Directory creation with intermediates is a no-op for a dir that denies access`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        try withAccessDenied(toItemAt: path) {
            try fileSystem.createDirectory(
                at: path,
                withIntermediateDirectories: true
            )
        }

        try Support.expectItem(at: path, matches: snapshot, using: noReplacementPolicy)

    }


    @Test
    func `Directory creation with intermediates fails for a file that denies access`() throws {

        let path = try workspace.makeFile(at: "file", contents: "original content")
        let snapshot = try Support.ItemSnapshot.capture(at: path)

        try withAccessDenied(toItemAt: path) {

            let error = #expect(throws: PlatformError.self) {
                try fileSystem.createDirectory(
                    at: path,
                    withIntermediateDirectories: true
                )
            }

            #expect(error?.kind == .alreadyExists)

        }

        try Support.expectItem(at: path, matches: snapshot, using: noReplacementPolicy)

    }

}



#if canImport(WinSDK)
// No filter handles the reparse tag of these items, so following them fails with
// `ERROR_CANT_ACCESS_FILE`. The workspace's own removal through Foundation may not delete them.
extension FileSystemAPITests.CreationTests {

    @Test
    func `Directory creation with intermediates is a no-op for a dir with an unhandled reparse tag`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        defer { _ = path.withPlatformString { RemoveDirectoryW($0) } }
        try Support.setUnhandledReparseTag(on: path)

        try fileSystem.createDirectory(
            at: path,
            withIntermediateDirectories: true
        )

        #expect(try Support.itemExistsNoFollow(at: path))

    }


    @Test
    func `Directory creation with intermediates fails for a file with an unhandled reparse tag`() throws {

        let path = try workspace.makeFile(at: "file", contents: "original content")
        defer { _ = path.withPlatformString { DeleteFileW($0) } }
        try Support.setUnhandledReparseTag(on: path)

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.createDirectory(
                at: path,
                withIntermediateDirectories: true
            )
        }

        #expect(error?.kind == .alreadyExists)
        #expect(try Support.itemExistsNoFollow(at: path))

    }

}
#endif
