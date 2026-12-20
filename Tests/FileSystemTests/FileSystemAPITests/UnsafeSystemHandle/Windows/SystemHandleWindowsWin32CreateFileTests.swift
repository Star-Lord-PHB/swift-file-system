#if canImport(WinSDK)

import Testing
import Foundation
import SwiftFileSystem
import PlatformCLib


private typealias Disposition = UnsafeSystemHandle.Win32CreationDisposition
private typealias Flags = UnsafeSystemHandle.Win32CreateFileFlags
private typealias ShareMode = UnsafeSystemHandle.WindowsShareMode



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// `win32CreateFile` and the native types it takes: their native values, and that an open passes its arguments
    /// to `CreateFileW` without adding anything, unlike the truncation of the cross-platform open. The kernel
    /// semantics of each flag aren't tested.
    @Suite("win32CreateFile")
    struct Win32CreateFileTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.Win32CreateFileTests {

    // A protected DACL for the creation security descriptor tests.
    private static var sampleDacl: WindowsRawAcl {
        .init(entries: [
            .init(
                permission: .init(rawValue: FILE_GENERIC_READ | FILE_GENERIC_WRITE),
                trustee: .everyone
            )
        ])
    }

}



// MARK: - Values

extension UnsafeSystemHandleAPITests.WindowsTests.Win32CreateFileTests {

    @Test(arguments: [
        (.createNew, DWORD(CREATE_NEW)),
        (.createAlways, DWORD(CREATE_ALWAYS)),
        (.openExisting, DWORD(OPEN_EXISTING)),
        (.openAlways, DWORD(OPEN_ALWAYS)),
        (.truncateExisting, DWORD(TRUNCATE_EXISTING)),
    ] as [(Disposition, DWORD)])
    func `Creation dispositions wrap their native values`(
        creation: UnsafeSystemHandle.Win32CreationDisposition,
        expected: DWORD
    ) {

        #expect(creation.rawValue == expected)

    }


    @Test(arguments: [
        (.backupSemantics, DWORD(FILE_FLAG_BACKUP_SEMANTICS)),
        (.deleteOnClose, DWORD(FILE_FLAG_DELETE_ON_CLOSE)),
        (.noBuffering, DWORD(FILE_FLAG_NO_BUFFERING)),
        (.openReparsePoint, DWORD(FILE_FLAG_OPEN_REPARSE_POINT)),
        (.overlappedIO, DWORD(FILE_FLAG_OVERLAPPED)),
        (.randomAccess, DWORD(FILE_FLAG_RANDOM_ACCESS)),
        (.sequentialScan, DWORD(FILE_FLAG_SEQUENTIAL_SCAN)),
        (.writeThrough, DWORD(FILE_FLAG_WRITE_THROUGH)),
        (.attributeHidden, DWORD(FILE_ATTRIBUTE_HIDDEN)),
        (.attributeReadOnly, DWORD(FILE_ATTRIBUTE_READONLY)),
        (.attributeSystem, DWORD(FILE_ATTRIBUTE_SYSTEM)),
        (.attributeTemporary, DWORD(FILE_ATTRIBUTE_TEMPORARY)),
    ] as [(Flags, DWORD)])
    func `Flags and attributes wrap their native values`(
        flags: UnsafeSystemHandle.Win32CreateFileFlags,
        expected: DWORD
    ) {

        #expect(flags.rawValue == expected)

    }


    @Test(arguments: [
        (.read, DWORD(FILE_SHARE_READ)),
        (.write, DWORD(FILE_SHARE_WRITE)),
        (.delete, DWORD(FILE_SHARE_DELETE)),
    ] as [(ShareMode, DWORD)])
    func `Share mode members wrap their native flags`(
        shareMode: UnsafeSystemHandle.WindowsShareMode,
        expected: DWORD
    ) {

        #expect(shareMode.rawValue == expected)

    }


    // NOTE: ~0 sets every bit, including those that no member has.
    @Test
    func `Share mode, flags and creation disposition keep native values without a member`() {

        #expect(ShareMode(rawValue: ~0).rawValue == ~0 as DWORD)
        #expect(Flags(rawValue: ~0).rawValue == ~0 as DWORD)
        #expect(Disposition(rawValue: ~0).rawValue == ~0 as DWORD)

    }

}



// MARK: - Open

extension UnsafeSystemHandleAPITests.WindowsTests.Win32CreateFileTests {

    // NOTE: FILE_READ_ATTRIBUTES and SYNCHRONIZE come from CreateFileW itself, not from the library.
    @Test
    func `Default open grants the given access plus FILE_READ_ATTRIBUTES and SYNCHRONIZE and isn't inheritable`() throws {

        let path = try workspace.makeFile(at: "file")

        let handle = try UnsafeSystemHandle.win32CreateFile(at: path, access: [.readData, .writeAttributes])

        let grantedAccess = try handle.grantedAccess()
        var handleFlags = 0 as DWORD
        let gotHandleFlags = GetHandleInformation(handle.unsafeRawHandle, &handleFlags)

        try handle.close()

        try #require(gotHandleFlags)
        #expect(grantedAccess == [.readData, .writeAttributes, .readAttributes, .synchronize])
        #expect((handleFlags & DWORD(HANDLE_FLAG_INHERIT)) == 0)

    }


    @Test
    func `Default creation reports notFound for a missing file and creates nothing`() throws {

        let path = workspace.path("missing")

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.win32CreateFile(at: path, access: .genericRead)
        }

        #expect(error?.kind == .notFound)
        #expect(!FileManager.default.fileExists(atPath: path.string))

    }


    @Test
    func `truncateExisting with GENERIC_WRITE empties a file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello")

        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .genericWrite,
            creation: .truncateExisting
        )

        try handle.close()

        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data())

    }


    // NOTE: CreateFileW checks for the GENERIC_WRITE bit itself; the library doesn't add it as the cross-platform
    // open does for its truncation.
    @Test
    func `truncateExisting without the GENERIC_WRITE bit reports invalidParameter and leaves the file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "Hello")

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.win32CreateFile(
                at: path,
                access: .mappedGenericWrite,
                creation: .truncateExisting
            )
        }

        #expect(error?.systemCode == .invalidParameter)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("Hello".utf8))

    }


    @Test
    func `Flags reach the open, so attributeHidden hides a created file`() throws {

        let path = workspace.path("file")

        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .genericWrite,
            creation: .createNew,
            flags: .attributeHidden
        )

        try handle.close()

        #expect(try Support.ItemMetadata.captureAttributes(at: path).values.contains(.windows(.isHidden)))

    }


    @Test(arguments: [true, false])
    func `inheritable controls handle inheritance`(inheritable: Bool) throws {

        let path = try workspace.makeFile(at: "file")

        let handle = try UnsafeSystemHandle.win32CreateFile(at: path, access: .genericRead, inheritable: inheritable)

        var handleFlags = 0 as DWORD
        let gotHandleFlags = GetHandleInformation(handle.unsafeRawHandle, &handleFlags)

        try handle.close()

        try #require(gotHandleFlags)
        #expect(((handleFlags & DWORD(HANDLE_FLAG_INHERIT)) != 0) == inheritable)

    }


    @Test
    func `Default share mode admits a concurrent open for reading, writing and deleting`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let first = try UnsafeSystemHandle.win32CreateFile(at: path, access: [.genericRead, .genericWrite])
        let second = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: [.genericRead, .genericWrite, .delete]
        )

        var buffer = Data(count: 8)
        let bytesRead = try second.read(into: buffer.mutableBytes)

        try second.close()
        try first.close()

        #expect(bytesRead == 8)
        #expect(buffer == Data("contents".utf8))

    }


    @Test
    func `Empty share mode rejects a concurrent open`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let exclusive = try UnsafeSystemHandle.win32CreateFile(at: path, access: .genericRead, shareMode: [])

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.win32CreateFile(at: path, access: .genericRead)
        }

        try exclusive.close()

        #expect(error?.systemCode == .sharingViolation)

    }


    @Test
    func `A creation security descriptor view applies to a created file`() throws {

        let path = workspace.path("file")
        let descriptor = WindowsRawSecurityDescriptor(
            control: .daclProtected,
            dacl: .acl(Self.sampleDacl)
        )

        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .genericWrite,
            creation: .createNew,
            creationPermissions: descriptor.view
        )

        try handle.close()

        let security = try Support.ItemMetadata.captureSecurity(at: path)

        #expect(security.permissions.isProtected)
        Support.expectWindowsAcl(
            security.permissions.dacl,
            matches: try Support.parseWindowsRawAcl(Self.sampleDacl)
        )

    }


    @Test
    func `A borrowed creation security descriptor applies to a created file`() throws {

        let path = workspace.path("file")
        let descriptor = WindowsRawSecurityDescriptor(
            control: .daclProtected,
            dacl: .acl(Self.sampleDacl)
        )

        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .genericWrite,
            creation: .createNew,
            creationPermissions: descriptor
        )

        try handle.close()

        let security = try Support.ItemMetadata.captureSecurity(at: path)

        #expect(security.permissions.isProtected)
        Support.expectWindowsAcl(
            security.permissions.dacl,
            matches: try Support.parseWindowsRawAcl(Self.sampleDacl)
        )

    }

}

#endif
