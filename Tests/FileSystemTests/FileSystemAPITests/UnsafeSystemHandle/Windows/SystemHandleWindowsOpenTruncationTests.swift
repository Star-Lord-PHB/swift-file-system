#if canImport(WinSDK)

import Testing
import Foundation
import SystemPackage
import SwiftFileSystem
import PlatformCLib



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// How `open` truncates an existing file on Windows.
    ///
    /// `never(truncate: true)` opens the file with `OPEN_EXISTING` and then empties it through the
    /// handle, as `CreateFileW` does for `TRUNCATE_EXISTING`, but without asking for `GENERIC_WRITE`:
    /// the handle keeps the access it asks for. Access that can append but not write data is opened
    /// with `FILE_WRITE_DATA` as well, and the handle is reduced to its own access after the
    /// truncation. Access that can do neither fails at the truncation. Only the data of the file is
    /// emptied.
    ///
    /// `createIfMissing(truncate: true)` overwrites the file with `CREATE_ALWAYS` and the access as
    /// given.
    ///
    /// The tests assert the access of a handle through what it can do: an append-only handle writes
    /// at the end of the file whatever offset a write gives, and can't set the size of the file.
    @Suite("Open truncation")
    struct OpenTruncationTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.OpenTruncationTests {

    // Installs a protected DACL that denies everyone FILE_WRITE_DATA and allows everything else,
    // and cancels the test where the current token is not bound by the deny entry.
    private func denyWritingData(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: [
                .init(permission: .writeData, accessMode: .denyAccess, trustee: .everyone),
                .init(permission: .genericAll, trustee: .everyone),
            ]),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(
            .writeData,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }

}



// `never(truncate: true)`
extension UnsafeSystemHandleAPITests.WindowsTests.OpenTruncationTests {

    // The handle is reduced to the append-only access after the truncation, so Windows still
    // writes at the end of the file, even for a write at offset 0.
    @Test
    func `never(truncate: true) with append-only access empties the file and keeps writes at the end`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .appendOnly, creation: .never(truncate: true))
        )
        let written = try Array("AB".utf8).withUnsafeBytes { try handle.write(contentsOf: $0) }
        let writtenAtOffset = try Array("X".utf8).withUnsafeBytes { try handle.pwrite(contentsOf: $0, to: 0) }
        try handle.close()

        #expect(written == 2)
        #expect(writtenAtOffset == 1)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("ABX".utf8))

    }


    // Setting the size needs FILE_WRITE_DATA, which the handle was opened with for the truncation
    // only.
    @Test
    func `never(truncate: true) with append-only access gives a handle that cannot set the file size`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .appendOnly, creation: .never(truncate: true))
        )
        let error = #expect(throws: LowLevelError.self) {
            try handle.truncate(to: 0)
        }
        try handle.close()

        #expect(error?.systemCode == .accessDenied)

    }


    // The handle opened for the truncation is never inheritable; only the reduced handle takes the
    // inheritance that closeOnExec asks for.
    @Test(arguments: [false, true])
    func `closeOnExec controls the inheritance of the handle of never(truncate: true) with append-only access`(
        closeOnExec: Bool
    ) throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .appendOnly, creation: .never(truncate: true), closeOnExec: closeOnExec)
        )

        var handleFlags = 0 as DWORD

        try #require(GetHandleInformation(handle.unsafeRawHandle, &handleFlags))
        #expect(((handleFlags & DWORD(HANDLE_FLAG_INHERIT)) != 0) == !closeOnExec)

        try handle.close()

    }


    // `CreateFileW` adds DELETE for delete-on-close, and the reduced handle keeps it: marking the
    // file for deletion through the handle needs DELETE. The handle is still reduced: setting the
    // size needs FILE_WRITE_DATA.
    @Test
    func `never(truncate: true) with append-only access and delete-on-close gives a handle that can delete the file but not set its size`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .appendOnly,
                creation: .never(truncate: true),
                flags: .windows.deleteOnClose
            )
        )
        let resizeError = #expect(throws: LowLevelError.self) {
            try handle.truncate(to: 0)
        }
        #expect(throws: Never.self) {
            try handle.unlink()
        }
        try handle.close()

        #expect(resizeError?.systemCode == .accessDenied)

    }


    // The file is opened with FILE_WRITE_DATA as well to empty it, so the DACL must grant it,
    // although an append-only open alone would not need it.
    @Test
    func `never(truncate: true) with append-only access fails with access denied when the DACL denies writing data and leaves the file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        try denyWritingData(at: path)

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(access: .appendOnly, creation: .never(truncate: true))
            )
        }

        #expect(error?.kind == .permissionDenied)
        #expect(error?.systemCode == .accessDenied)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("contents".utf8))

    }


    // No GENERIC_WRITE is added for the truncation: the open succeeds and emptying the file through
    // a handle without FILE_WRITE_DATA fails.
    @Test(arguments: [.readOnly, .minimal] as [UnsafeSystemHandle.OpenOptions.PlatformAccess])
    func `never(truncate: true) with access that can neither write nor append data fails with access denied and leaves the file`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess
    ) throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(access: access, creation: .never(truncate: true))
            )
        }

        #expect(error?.kind == .permissionDenied)
        #expect(error?.systemCode == .accessDenied)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("contents".utf8))

    }


    // Emptying the data through the handle is not an overwrite, which would delete the alternate
    // data streams and extended attributes of the file.
    @Test
    func `never(truncate: true) empties the data and keeps the alternate data streams and extended attributes`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        try Support.writeWindowsAlternateDataStream("s", contents: Data("stream".utf8), at: path)
        try Support.writeWindowsExtendedAttributes(["SAMPLE": Data([1, 2, 3])], at: path)

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .never(truncate: true))
        )
        try handle.close()

        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)
        #expect(try Support.captureWindowsAlternateDataStreams(at: path) == ["s": Data("stream".utf8)])
        #expect(try Support.captureWindowsExtendedAttributes(at: path) == ["SAMPLE": Data([1, 2, 3])])

    }


    // An overwrite refuses a hidden or system file unless the open gives the same attribute;
    // emptying the data through the handle has no such check.
    @Test(arguments: [.windows(.isHidden), .windows(.isSystem)] as [PlatformFileAttributes])
    func `never(truncate: true) empties a hidden or system file without the same attribute`(
        attribute: PlatformFileAttributes
    ) throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        defer { Support.clearNativeWindowsAttributes(at: path) }
        try Support.addNativeWindowsAttributes(attribute, at: path)

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .never(truncate: true))
        )
        try handle.close()

        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)

    }


    // Backup semantics let the open reach a directory, whose allocation size can't be set. The
    // failed open closes the handle it opened, which could write (for append-only access it is the
    // one opened with FILE_WRITE_DATA as well): an open of the directory that doesn't let others
    // write then meets no open that can write. Other processes reading the directory don't take
    // part in that check.
    @Test(arguments: [.readWrite, .appendOnly] as [UnsafeSystemHandle.OpenOptions.PlatformAccess])
    func `never(truncate: true) with backup semantics fails with invalid parameter on a directory and leaves no handle open`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess
    ) throws {

        let path = try workspace.makeDirectory(at: "dir")

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: access,
                    creation: .never(truncate: true),
                    flags: .windows.backupSemantics
                )
            )
        }

        #expect(error?.systemCode == .invalidParameter)
        #expect(throws: Never.self) {
            let unshared = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .readOnly,
                    flags: .windows.backupSemantics,
                    windowsShareMode: [.read, .delete]
                )
            )
            try unshared.close()
        }

    }


    // The truncation and the reduction to the append-only access work on an overlapped handle as
    // well.
    @Test
    func `never(truncate: true) with append-only access empties the file for overlapped I/O`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .appendOnly,
                creation: .never(truncate: true),
                flags: .windows.overlappedIO
            )
        )
        try handle.close()

        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)

    }


    // The open doesn't create the file, so the security descriptor given for a created file is
    // ignored. Its protected DACL differs from the inherited one of the file, so applying it would
    // show.
    @Test
    func `never(truncate: true) empties the file and ignores a creation security descriptor`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        let securityBefore = try Support.ItemMetadata.captureSecurity(at: path)
        let descriptor = WindowsRawSecurityDescriptor(
            control: .daclProtected,
            dacl: .acl(WindowsRawAcl(entries: [
                .init(
                    permission: .init(rawValue: FILE_GENERIC_READ | FILE_GENERIC_WRITE),
                    trustee: .everyone
                )
            ]))
        )

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .never(truncate: true)),
            creationPermissions: descriptor
        )
        try handle.close()

        let securityAfter = try Support.ItemMetadata.captureSecurity(at: path)

        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)
        Support.expectWindowsSecurity(securityAfter, matches: securityBefore)

    }

}



// `createIfMissing(truncate: true)`
extension UnsafeSystemHandleAPITests.WindowsTests.OpenTruncationTests {

    // `CREATE_ALWAYS` takes the access as given, so the handle has no FILE_WRITE_DATA and Windows
    // writes at the end of the file, even for a write at offset 0.
    @Test
    func `createIfMissing(truncate: true) with append-only access empties the file and keeps writes at the end`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .appendOnly, creation: .createIfMissing(truncate: true))
        )
        let written = try Array("AB".utf8).withUnsafeBytes { try handle.write(contentsOf: $0) }
        let writtenAtOffset = try Array("X".utf8).withUnsafeBytes { try handle.pwrite(contentsOf: $0, to: 0) }
        try handle.close()

        #expect(written == 2)
        #expect(writtenAtOffset == 1)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("ABX".utf8))

    }


    // The overwrite empties the file even with read access, and the handle keeps that access.
    @Test
    func `createIfMissing(truncate: true) with read access empties the file and gives a handle that cannot write`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .readOnly, creation: .createIfMissing(truncate: true))
        )
        let error = #expect(throws: LowLevelError.self) {
            try Array("AB".utf8).withUnsafeBytes { try handle.write(contentsOf: $0) }
        }
        try handle.close()

        #expect(error?.systemCode == .accessDenied)
        #expect(try Data(contentsOf: URL(filePath: path.string)).isEmpty)

    }


    // The overwrite needs the DACL to grant FILE_WRITE_DATA, whatever access the open asks for.
    @Test(arguments: [.readOnly, .appendOnly] as [UnsafeSystemHandle.OpenOptions.PlatformAccess])
    func `createIfMissing(truncate: true) fails with access denied when the DACL denies writing data and leaves the file`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess
    ) throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        try denyWritingData(at: path)

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(access: access, creation: .createIfMissing(truncate: true))
            )
        }

        #expect(error?.kind == .permissionDenied)
        #expect(error?.systemCode == .accessDenied)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("contents".utf8))

    }

}


#endif
