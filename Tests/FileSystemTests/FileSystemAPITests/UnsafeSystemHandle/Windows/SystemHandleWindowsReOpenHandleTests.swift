#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// `ReOpenHandle` (CFileSystem) behind
    /// `reOpen(at:withAccess:openOptions:creation:truncate:shareMode:)` and `reOpenForDir()`:
    /// reopening an open file or directory handle as a new file object with exactly the requested
    /// access rights. Directories reopen the way `openat(fd, ".")` does on POSIX, which the
    /// handle-based directory listing builds on; files reopen for the metadata setters that need
    /// rights the original open did not request. A relative name opens an entry of a directory or
    /// a named stream of an item, which `creation`, `truncate` and `shareMode` create, empty and
    /// share as the copy of named streams needs.
    @Suite("ReOpenHandle")
    struct ReOpenHandleTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.ReOpenHandleTests {

    private var sampleModificationTime: FileTimeSpec {
        .init(seconds: 1_696_543_210, nanoseconds: 234_567_800)
    }


    // Installs a protected DACL granting `permission` to everyone. The rights are chosen per test;
    // `.delete` is always included so the workspace can remove the item afterwards.
    private func installProtectedDacl(
        granting permission: WindowsAccessMask,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: [
                WindowsExplicitAccess(
                    permission: permission.union(.delete),
                    inheritance: .noInheritance,
                    trustee: .everyone
                )
            ]),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    @Test
    func `Directory reopen returns a new handle to the same directory`() throws {

        let path = try workspace.makeDirectory(at: "dir")
        let handle = try UnsafeSystemHandle.openDir(at: path)
        let sourceRawHandle = handle.unsafeRawHandle

        let reopened = try handle.reOpenForDir()
        let reopenedRawHandle = reopened.unsafeRawHandle

        #expect(reopenedRawHandle != sourceRawHandle)
        #expect(try reopened.type() == .directory)
        #expect(try reopened.info().fileIdentifier == handle.info().fileIdentifier)

        try reopened.close()
        try handle.close()

    }


    @Test
    func `Directory reopen follows the directory across a rename`() throws {

        let path = try workspace.makeDirectory(at: "dir")
        let movedPath = workspace.path("moved")
        let handle = try UnsafeSystemHandle.openDir(at: path)
        let identifier = try handle.info().fileIdentifier

        try FileManager.default.moveItem(atPath: path.string, toPath: movedPath.string)
        try #require(!FileManager.default.fileExists(atPath: path.string))

        let reopened = try handle.reOpenForDir()

        #expect(try reopened.info().fileIdentifier == identifier)

        try reopened.close()
        try handle.close()

    }


    @Test
    func `Reopened directory handle can query directory entries`() throws {

        let path = try workspace.makeFixture(
            at: "dir",
            [
                "file": .file(contents: "contents")
            ]
        )
        let handle = try UnsafeSystemHandle.openDir(at: path)

        let reopened = try handle.reOpenForDir()

        let bufferSize = 65536
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        let queried = GetFileInformationByHandleEx(
            reopened.unsafeRawHandle,
            FileIdExtdDirectoryRestartInfo,
            buffer,
            DWORD(bufferSize)
        )
        let error = GetLastError()
        #expect(queried, "GetFileInformationByHandleEx failed with Win32 error \(error)")

        try reopened.close()
        try handle.close()

    }


    @Test
    func `Reopened handle is not inheritable`() throws {

        let path = try workspace.makeDirectory(at: "dir")
        let handle = try UnsafeSystemHandle.openDir(at: path)

        let reopened = try handle.reOpenForDir()

        var handleFlags = 0 as DWORD
        try #require(GetHandleInformation(reopened.unsafeRawHandle, &handleFlags))
        #expect((handleFlags & DWORD(HANDLE_FLAG_INHERIT)) == 0)

        try reopened.close()
        try handle.close()

    }


    // The reopened handle carries its own rights: a read-only source cannot set times, the handle
    // reopened for attribute writes can, and both name the same file.
    @Test
    func `File reopen lends the requested rights on the same file`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let modificationTime = sampleModificationTime

        let sourceError = #expect(throws: LowLevelError.self) {
            try source.setTimes(modification: modificationTime)
        }
        #expect(sourceError?.kind == .permissionDenied)

        let reopened = try source.reOpen(withAccess: [.readAttributes, .writeAttributes])

        try reopened.setTimes(modification: modificationTime)

        #expect(try reopened.info().fileIdentifier == source.info().fileIdentifier)
        Support.expectTimestampEquals(
            try Support.ItemMetadata.Times.capture(at: path).modification,
            .init(fileTimeSpec: modificationTime),
            comment: "Modification time"
        )

        try reopened.close()
        try source.close()

    }


    // Unlike `CreateFileW`, the reopen requests nothing behind the caller's back: on a DACL without
    // SYNCHRONIZE the exact mask opens while the same mask plus SYNCHRONIZE is denied. The whole
    // per-call reopen design rests on this.
    @Test
    func `Reopen requests nothing beyond the given mask`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        try installProtectedDacl(granting: [.readControl, .writeDAC], at: path)

        let exact = try source.reOpen(withAccess: [.readControl])
        try exact.close()

        let error = #expect(throws: LowLevelError.self) {
            _ = try source.reOpen(withAccess: [.readControl, .synchronize])
        }
        #expect(error?.kind == .permissionDenied)

        try source.close()

    }


    // Rights are checked against the DACL current at reopen time, not the one the source handle
    // was opened under; the source handle itself keeps the rights it was granted.
    @Test
    func `Reopen runs a fresh access check against the current DACL`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        try installProtectedDacl(granting: [.readControl, .synchronize], at: path)

        let error = #expect(throws: LowLevelError.self) {
            _ = try source.reOpen(withAccess: [.writeAttributes])
        }
        #expect(error?.kind == .permissionDenied)
        #expect(try source.info().size == 8)

        try source.close()

    }


    @Test
    func `Directory option on a file handle reports not a directory`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))

        let error = #expect(throws: LowLevelError.self) {
            _ = try source.reOpen(withAccess: [.readAttributes], openOptions: .directoryFile)
        }
        #expect(error?.systemCode == .invalidDirectoryName)
        #expect(error?.kind == .notADirectory)

        try source.close()

    }


    @Test
    func `Reopen of a non-file handle reports an invalid handle`() throws {

        let raw: HANDLE? = ReOpenHandle(
            GetCurrentProcess(), nil, DWORD(FILE_READ_ATTRIBUTES),
            DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), ULONG(FILE_OPEN), 0
        )
        let error = GetLastError()

        #expect(raw == INVALID_HANDLE_VALUE)
        #expect(error == DWORD(ERROR_INVALID_HANDLE))

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.ReOpenHandleTests {

    enum StreamHolder: String, CaseIterable {
        case file
        case directory
    }


    // Creates `item` with unnamed contents (a file) or an entry (a directory), and a named stream
    // `s` holding `contents`.
    private func makeStreamHolder(
        _ holder: StreamHolder,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let path = switch holder {
            case .file: try workspace.makeFile(at: "item", contents: "unnamed contents")
            case .directory: try workspace.makeFixture(at: "item", ["child": .file(contents: "child")])
        }
        try Support.writeWindowsAlternateDataStream(
            "s",
            contents: Data("contents".utf8),
            at: path,
            sourceLocation: sourceLocation
        )
        return path
    }


    // Opens the item itself without following a link, the handle the copy opens streams relative
    // to.
    private func openNoFollow(_ path: FilePath) throws -> UnsafeSystemHandle {
        try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .none,
                followSymlink: false,
                platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                windowsExtraAccess: [.readAttributes]
            )
        )
    }


    // Without `truncate`, opening an existing named stream keeps its contents, whether or not the
    // open may create it.
    @Test(
        arguments: [.never, .createIfMissing] as [FileOperationOptions.CreateFile],
                   StreamHolder.allCases
    )
    func `Opening an existing stream keeps its contents`(
        creation: FileOperationOptions.CreateFile,
        holder: StreamHolder
    ) throws {

        let path = try makeStreamHolder(holder)
        let item = try openNoFollow(path)

        let stream = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.readData],
            openOptions: .nonDirectoryFile,
            creation: creation
        )
        try stream.close()
        try item.close()

        #expect(try Support.captureWindowsAlternateDataStreams(at: path) == ["s": Data("contents".utf8)])

    }


    // `truncate` empties an existing named stream in the same open, and the new handle writes it
    // from the start.
    @Test(
        arguments: [.never, .createIfMissing] as [FileOperationOptions.CreateFile],
                   StreamHolder.allCases
    )
    func `Truncation empties an existing stream as it opens`(
        creation: FileOperationOptions.CreateFile,
        holder: StreamHolder
    ) throws {

        let path = try makeStreamHolder(holder)
        let item = try openNoFollow(path)

        let stream = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.writeData, .synchronize],
            openOptions: [.nonDirectoryFile, .synchronousIONonAlert],
            creation: creation,
            truncate: true
        )
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: path) == ["s": 0])
        let written = try Array("xy".utf8).withUnsafeBytes { try stream.write(contentsOf: $0) }
        try stream.close()
        try item.close()

        #expect(written == 2)
        #expect(try Support.captureWindowsAlternateDataStreams(at: path) == ["s": Data("xy".utf8)])

    }


    // `.assertMissing` refuses an existing named stream, with or without `truncate`, and leaves it
    // as it was.
    @Test(arguments: [false, true], StreamHolder.allCases)
    func `Asserting a missing stream fails on an existing one`(
        truncate: Bool,
        holder: StreamHolder
    ) throws {

        let path = try makeStreamHolder(holder)
        let item = try openNoFollow(path)

        let error = #expect(throws: LowLevelError.self) {
            _ = try item.reOpen(
                at: ":s:$DATA",
                withAccess: [.writeData],
                openOptions: .nonDirectoryFile,
                creation: .assertMissing,
                truncate: truncate
            )
        }
        try item.close()

        #expect(error?.kind == .alreadyExists)
        #expect(try Support.captureWindowsAlternateDataStreams(at: path) == ["s": Data("contents".utf8)])

    }


    // `.never` opens only an existing named stream: a missing one is not found and not created,
    // with or without `truncate`.
    @Test(arguments: [false, true])
    func `Opening a missing stream without creation fails`(truncate: Bool) throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        let item = try openNoFollow(path)

        let error = #expect(throws: LowLevelError.self) {
            _ = try item.reOpen(
                at: ":s:$DATA",
                withAccess: [.writeData],
                openOptions: .nonDirectoryFile,
                truncate: truncate
            )
        }
        try item.close()

        #expect(error?.kind == .notFound)
        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: path).isEmpty)

    }


    // `.createIfMissing` and `.assertMissing` create a missing named stream empty, with or without
    // `truncate`.
    @Test(
        arguments: [.createIfMissing, .assertMissing] as [FileOperationOptions.CreateFile],
                   [false, true]
    )
    func `Creation creates a missing stream empty`(
        creation: FileOperationOptions.CreateFile,
        truncate: Bool
    ) throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        let item = try openNoFollow(path)

        let stream = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.writeData],
            openOptions: .nonDirectoryFile,
            creation: creation,
            truncate: truncate
        )
        try stream.close()
        try item.close()

        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: path) == ["s": 0])

    }


    // Emptying a named stream leaves the item alone: its unnamed contents or entries, its other
    // streams, its extended attributes and its attributes, but for ARCHIVE, which any write sets.
    @Test(arguments: StreamHolder.allCases)
    func `Truncating a stream leaves the item and its other streams alone`(holder: StreamHolder) throws {

        let path = try makeStreamHolder(holder)
        try Support.writeWindowsAlternateDataStream("other", contents: Data("other".utf8), at: path)
        try Support.writeWindowsExtendedAttributes(["SAMPLE": Data([1, 2, 3])], at: path)
        defer { Support.clearNativeWindowsAttributes(at: path) }
        try Support.addNativeWindowsAttributes([.windows.isHidden, .windows.isSystem], at: path)
        let attributesBefore = try Support.ItemMetadata.captureAttributes(at: path).values
        let item = try openNoFollow(path)

        let stream = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.writeData],
            openOptions: .nonDirectoryFile,
            truncate: true
        )
        try stream.close()
        try item.close()

        #expect(
            try Support.captureWindowsAlternateDataStreams(at: path)
                == ["s": Data(), "other": Data("other".utf8)]
        )
        #expect(try Support.captureWindowsExtendedAttributes(at: path) == ["SAMPLE": Data([1, 2, 3])])
        let attributesAfter = try Support.ItemMetadata.captureAttributes(at: path).values
        #expect(attributesAfter.isSuperset(of: attributesBefore))
        #expect(attributesAfter.subtracting(attributesBefore).isSubset(of: .windows.isArchive))
        switch holder {
            case .file:
                let contents = try Data(contentsOf: URL(filePath: path.string))
                #expect(contents == Data("unnamed contents".utf8))
            case .directory:
                #expect(try FileManager.default.contentsOfDirectory(atPath: path.string) == ["child"])
        }

    }


    // Relative to a link, `.openReparsePoint` keeps the open on the link itself: emptying its stream
    // leaves it a link to the same target, and the target's stream and the target directory as they
    // were. The target is relative: resolved through a directory link, the name would land in the
    // target directory.
    @Test(arguments: [false, true])
    func `Truncating a link's own stream leaves the link and its target alone`(
        directoryLink: Bool
    ) throws {

        let target = try directoryLink
            ? workspace.makeDirectory(at: "target")
            : workspace.makeFile(at: "target", contents: "target contents")
        try Support.writeWindowsAlternateDataStream("s", contents: Data("target".utf8), at: target)
        let link = try workspace.makeSymlink(at: "link", pointingTo: "target")
        try Support.writeWindowsAlternateDataStream("s", contents: Data("link".utf8), at: link)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)
        let item = try openNoFollow(link)

        let stream = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.writeData],
            openOptions: [.nonDirectoryFile, .openReparsePoint],
            truncate: true
        )
        try stream.close()
        try item.close()

        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: link) == ["s": 0])
        #expect(try Support.ItemSnapshot.capture(at: link).payload == linkSnapshot.payload)
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: target) == ["s": Data("target".utf8)]
        )
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: workspace.root.string).sorted()
                == ["link", "target"]
        )
        if directoryLink {
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.string).isEmpty)
        }

    }


    // An open that fails creates and empties nothing: on a READONLY item, creating a stream with
    // `truncate` and emptying an existing one are both denied.
    @Test(arguments: StreamHolder.allCases)
    func `A denied open leaves the streams of a READONLY item alone`(holder: StreamHolder) throws {

        let path = try makeStreamHolder(holder)
        defer { Support.clearNativeWindowsAttributes(at: path) }
        try Support.addNativeWindowsAttributes([.windows.isReadOnly], at: path)
        let item = try openNoFollow(path)

        let creationError = #expect(throws: LowLevelError.self) {
            _ = try item.reOpen(
                at: ":new:$DATA",
                withAccess: [.writeData],
                openOptions: .nonDirectoryFile,
                creation: .createIfMissing,
                truncate: true
            )
        }
        let truncationError = #expect(throws: LowLevelError.self) {
            _ = try item.reOpen(
                at: ":s:$DATA",
                withAccess: [.readData],
                openOptions: .nonDirectoryFile,
                truncate: true
            )
        }
        try item.close()

        #expect(creationError?.kind == .permissionDenied)
        #expect(truncationError?.kind == .permissionDenied)
        #expect(try Support.captureWindowsAlternateDataStreams(at: path) == ["s": Data("contents".utf8)])

    }


    // Emptying needs the DACL to grant FILE_WRITE_DATA even when the open asks only for other
    // rights.
    @Test(arguments: [false, true])
    func `Truncation needs the DACL to grant writing data`(granted: Bool) throws {

        let path = try workspace.makeFile(at: "file")
        try Support.writeWindowsAlternateDataStream("s", contents: Data("contents".utf8), at: path)
        let item = try openNoFollow(path)
        let access = [.readData, .readAttributes, .synchronize] as WindowsAccessMask
        try installProtectedDacl(granting: granted ? access.union(.writeData) : access, at: path)

        if granted {
            let stream = try item.reOpen(
                at: ":s:$DATA",
                withAccess: access,
                openOptions: .nonDirectoryFile,
                truncate: true
            )
            try stream.close()
        } else {
            let error = #expect(throws: LowLevelError.self) {
                _ = try item.reOpen(
                    at: ":s:$DATA",
                    withAccess: access,
                    openOptions: .nonDirectoryFile,
                    truncate: true
                )
            }
            #expect(error?.kind == .permissionDenied)
        }
        try item.close()

        #expect(try Support.captureWindowsAlternateDataStreamSizes(at: path) == ["s": granted ? 0 : 8])

    }


    // Relative to a directory handle, a name opens an entry of the directory: `.createIfMissing`
    // creates it, `.never` opens the existing one.
    @Test
    func `A name relative to a directory handle opens an entry`() throws {

        let path = try workspace.makeFixture(at: "dir", ["existing": .file(contents: "existing")])
        let directory = try UnsafeSystemHandle.openDir(at: path)

        let created = try directory.reOpen(
            at: "new",
            withAccess: [.writeData, .synchronize],
            openOptions: [.nonDirectoryFile, .synchronousIONonAlert],
            creation: .createIfMissing
        )
        _ = try Array("new contents".utf8).withUnsafeBytes { try created.write(contentsOf: $0) }
        try created.close()
        let existing = try directory.reOpen(at: "existing", withAccess: [.readAttributes])
        let existingIdentifier = try existing.info().fileIdentifier
        try existing.close()
        try directory.close()

        let newContents = try Data(contentsOf: URL(filePath: path.appending("new").string))
        #expect(newContents == Data("new contents".utf8))
        let nativeIdentifier = try Support.ItemMetadata.captureIdentifier(at: path.appending("existing"))
        #expect(nativeIdentifier == existingIdentifier)

    }


    // `shareMode` is the share access of the new open: with none, another open asking for data
    // access to the stream fails with a sharing violation, while one asking only for attributes
    // takes no part in the check.
    @Test
    func `shareMode sets the share access of the reopened stream`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.writeWindowsAlternateDataStream("s", contents: Data("contents".utf8), at: path)
        let item = try openNoFollow(path)
        let exclusive = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.readData],
            openOptions: .nonDirectoryFile,
            shareMode: []
        )

        let error = #expect(throws: LowLevelError.self) {
            _ = try item.reOpen(at: ":s:$DATA", withAccess: [.readData], openOptions: .nonDirectoryFile)
        }
        let attributesOnly = try item.reOpen(
            at: ":s:$DATA",
            withAccess: [.readAttributes],
            openOptions: .nonDirectoryFile
        )
        try attributesOnly.close()
        try exclusive.close()
        try item.close()

        #expect(error?.systemCode == .sharingViolation)
        #expect(error?.kind == .unknown)

    }

}

#endif
