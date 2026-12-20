#if !canImport(WinSDK)

import Testing
import Foundation
import SwiftFileSystem
import PlatformCLib



extension UnsafeSystemHandleAPITests.PosixTests {

    private func effectiveCreationMask() throws -> FilePermissions {
        let probe = workspace.path("creation-mask-probe")
        let result = probe.withPlatformString { path in
            mkdir(path, mode_t(0o777))
        }
        try #require(
            result == 0,
            "Failed to create permission probe with errno \(errno)"
        )
        return try capturePermissions(at: probe)
    }


    private func capturePermissions(at path: FilePath) throws -> FilePermissions {
        try Support.ItemMetadata.captureSecurity(at: path).permissions
    }


    @Test
    func `Default creation permissions respect umask`() throws {

        let mask = try effectiveCreationMask()
        let path = workspace.path("file")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .createIfMissing())
        )

        try handle.close()

        #expect(try capturePermissions(at: path) == FilePermissions(rawValue: 0o644).intersection(mask))

    }


    @Test
    func `Custom creation permissions respect umask`() throws {

        let mask = try effectiveCreationMask()
        let requested = FilePermissions(rawValue: 0o760)
        let path = workspace.path("file")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .createIfMissing()),
            creationPermissions: requested
        )

        try handle.close()

        #expect(try capturePermissions(at: path) == requested.intersection(mask))

    }


    @Test
    func `Creation permissions are ignored for an existing file`() throws {

        let initial = FilePermissions(rawValue: 0o640)
        let path = try workspace.makeFile(at: "file", contents: "keep")

        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: initial.rawValue)],
            ofItemAtPath: path.string
        )

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .createIfMissing()),
            creationPermissions: FilePermissions(rawValue: 0o777)
        )

        try handle.close()

        #expect(try capturePermissions(at: path) == initial)

    }


    @Test
    func `A file created with empty permissions rejects reopen`() throws {

        try Support.requirePermissionChecksEnforced()

        let path = workspace.path("file")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .writeOnly, creation: .createIfMissing()),
            creationPermissions: []
        )

        // The already-open descriptor is not subject to the file mode.
        let payload = Data("Hello".utf8)

        try #expect(handle.write(contentsOf: payload.bytes) == 5)
        try handle.close()

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .writeOnly))
        }

        #expect(error?.kind == .permissionDenied)
        #expect(error?.systemCode == .permissionDenied)

    }


    @Test
    func `posixOpen default creation permissions respect umask`() throws {

        let mask = try effectiveCreationMask()
        let path = workspace.path("file")

        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .writeOnly, flags: .create)

        try handle.close()

        #expect(try capturePermissions(at: path) == FilePermissions(rawValue: 0o644).intersection(mask))

    }


    @Test
    func `posixOpen custom creation permissions respect umask`() throws {

        let mask = try effectiveCreationMask()
        let requested = FilePermissions(rawValue: 0o760)
        let path = workspace.path("file")

        let handle = try UnsafeSystemHandle.posixOpen(
            at: path,
            access: .writeOnly,
            flags: .create,
            creationPermissions: requested
        )

        try handle.close()

        #expect(try capturePermissions(at: path) == requested.intersection(mask))

    }


    @Test
    func `posixOpen(relativeTo:) default creation permissions respect umask`() throws {

        let mask = try effectiveCreationMask()
        let directoryPath = try workspace.makeDirectory(at: "dir")

        let directory = try UnsafeSystemHandle.posixOpen(at: directoryPath, access: .readOnly, flags: .directory)
        let handle = try UnsafeSystemHandle.posixOpen(
            at: "file",
            relativeTo: directory,
            access: .writeOnly,
            flags: .create
        )

        try handle.close()
        try directory.close()

        #expect(
            try capturePermissions(at: workspace.path("dir/file"))
                == FilePermissions(rawValue: 0o644).intersection(mask)
        )

    }

}

#endif
