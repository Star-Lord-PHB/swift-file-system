#if canImport(WinSDK)

import Foundation
import PlatformCLib
import Testing
import SwiftFileSystem
import SwiftAsyncFileSystem



extension AsyncFileSystemAPITests {

    /// The Windows-only shells plus the security-descriptor value flow that is unique to the
    /// async surface: the `Sendable` owned descriptors crossing into the four `@concurrent`
    /// borrowing convenience overloads (which derive and forward the view) and the owned
    /// descriptor coming back from `securityInfo`.
    @Suite("Windows security forwarding")
    struct WindowsSecurityForwardingTests {

        typealias Support = AsyncFileSystemAPITests.Support

        let fileSystem = FileSystem()
        let asyncFileSystem = AsyncFileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.grantWindowsFullControlToCurrentUser(at: workspace.root)
        }

    }

}



extension AsyncFileSystemAPITests.WindowsSecurityForwardingTests {

    private static func makeSampleTargetDacl() -> WindowsRawAcl {
        .init(entries: [
            .init(
                permission: .init(
                    rawValue: FILE_GENERIC_READ | FILE_GENERIC_WRITE | FILE_GENERIC_EXECUTE
                ),
                trustee: .everyone
            )
        ])
    }


    private static func makeSampleTargetSecurityDescriptor() -> WindowsRawSecurityDescriptor {
        return WindowsRawSecurityDescriptor(
            control: .daclProtected,
            dacl: .acl(makeSampleTargetDacl())
        )
    }


    private func expectSampleTargetSecurity(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let security = try Support.ItemMetadata.captureSecurity(
            at: path,
            sourceLocation: sourceLocation
        )
        let expectedDacl = try Support.parseWindowsRawAcl(
            Self.makeSampleTargetDacl(),
            sourceLocation: sourceLocation
        )

        #expect(
            security.permissions.isProtected,
            sourceLocation: sourceLocation
        )
        Support.expectWindowsAcl(
            security.permissions.dacl,
            matches: expectedDacl,
            sourceLocation: sourceLocation
        )
    }


    @Test
    func `createFile forwards an absolute security descriptor`() async throws {

        let path = workspace.path("file")
        let security = Self.makeSampleTargetSecurityDescriptor()

        try await asyncFileSystem.createFile(at: path, permissions: security)

        try expectSampleTargetSecurity(at: path)

    }


    @Test
    func `createDirectory forwards an absolute security descriptor`() async throws {

        let path = workspace.path("directory")
        let security = Self.makeSampleTargetSecurityDescriptor()

        try await asyncFileSystem.createDirectory(at: path, permissions: security)

        try expectSampleTargetSecurity(at: path)

    }


    @Test
    func `createFile forwards a self-relative security descriptor`() async throws {

        let path = workspace.path("file")
        let security = Self.makeSampleTargetSecurityDescriptor().makeSelfRelative()

        try await asyncFileSystem.createFile(at: path, permissions: security)

        try expectSampleTargetSecurity(at: path)

    }


    @Test
    func `createFile forwards security descriptor with RawSpan and ByteBuffer contents`() async throws {

        let security = Self.makeSampleTargetSecurityDescriptor()
        let content = ByteBuffer("async windows content".utf8)
        let ownedSpanPath = workspace.path("owned-span")
        let ownedBufferPath = workspace.path("owned-buffer")
        let viewSpanPath = workspace.path("view-span")
        let viewBufferPath = workspace.path("view-buffer")

        try await asyncFileSystem.createFile(at: ownedSpanPath, permissions: security, contents: content.bytes)
        try await asyncFileSystem.createFile(at: ownedBufferPath, permissions: security, contents: content)
        try await asyncFileSystem.createFile(at: viewSpanPath, permissions: security.view, contents: content.bytes)
        try await asyncFileSystem.createFile(at: viewBufferPath, permissions: security.view, contents: content)

        for path in [ownedSpanPath, ownedBufferPath, viewSpanPath, viewBufferPath] {
            try expectSampleTargetSecurity(at: path)
            #expect(try Data(contentsOf: URL(filePath: path.string)) == Data(content))
        }

    }


    @Test
    func `createDirectory forwards a self-relative security descriptor`() async throws {

        let path = workspace.path("directory")
        let security = Self.makeSampleTargetSecurityDescriptor().makeSelfRelative()

        try await asyncFileSystem.createDirectory(at: path, permissions: security)

        try expectSampleTargetSecurity(at: path)

    }


    // NOTE: the item has a label and a resource attribute, so a default that leaves them out differs
    // from Win32's.
    @Test
    func `securityInfo matches Win32`() async throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setNativeWindowsSacl(
            fromSddl: "S:(ML;;NW;;;LW)(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))",
            members: [.mandatoryLabel, .resourceAttributes],
            at: path
        )

        let descriptor = try await asyncFileSystem.securityInfo(ofItemAt: path)

        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try Support.captureWindowsSecuritySnapshot(at: path)
        Support.expectWindowsSecurity(actual, matches: expected)

    }


    @Test
    func `securityInfo forwards the queried members`() async throws {

        let path = try workspace.makeFile(at: "file")
        let members = .owner as WindowsSecurityInfoMembers

        let descriptor = try await asyncFileSystem.securityInfo(ofItemAt: path, querying: members)

        // The system answers an owner-only query without group or DACL, so a dropped
        // `querying` forward (falling back to allExceptAuditEntries) fails expectWindowsSecurity here.
        let actual = try Support.parseWindowsSecurityDescriptor(descriptor)
        let expected = try Support.captureWindowsSecuritySnapshot(at: path, querying: members)
        Support.expectWindowsSecurity(actual, matches: expected, comparing: members)

    }


    @Test
    func `setSecurityInfo forwards a DACL replacement`() async throws {

        let path = try workspace.makeFile(at: "file")
        try Support.setProtectedNativeWindowsDacl(
            .init(entries: [
                .init(permission: .genericRead, trustee: .users)
            ]),
            at: path,
            followSymlink: false
        )
        let expectedDacl = try Support.parseWindowsRawAcl(Self.makeSampleTargetDacl())

        try await asyncFileSystem.setSecurityInfo(
            forItemAt: path,
            with: .init(dacl: .replace(Self.makeSampleTargetDacl()))
        )

        let securityAfterSet = try Support.ItemMetadata.captureSecurity(at: path)
        Support.expectWindowsAcl(
            securityAfterSet.permissions.dacl,
            matches: expectedDacl
        )

    }


    @Test
    func `Pre-cancelled security-descriptor createFile reports cancellation`() async throws {

        let path = workspace.path("file")
        let asyncFileSystem = self.asyncFileSystem

        await Support.expectPreCancelled {
            let security = Self.makeSampleTargetSecurityDescriptor()
            return try await asyncFileSystem.createFile(at: path, permissions: security)
        }

        try Support.expectItemNotExistNoFollow(at: path)

    }


    @Test
    func `Pre-cancelled security-descriptor createDirectory reports cancellation`() async throws {

        let path = workspace.path("directory")
        let asyncFileSystem = self.asyncFileSystem

        await Support.expectPreCancelled {
            let security = Self.makeSampleTargetSecurityDescriptor()
            return try await asyncFileSystem.createDirectory(at: path, permissions: security)
        }

        try Support.expectItemNotExistNoFollow(at: path)

    }


    @Test
    func `Pre-cancelled securityInfo reports cancellation`() async throws {

        let path = workspace.path("missing")
        let asyncFileSystem = self.asyncFileSystem

        await Support.expectPreCancelled {
            _ = try await asyncFileSystem.securityInfo(ofItemAt: path)
        }

    }


    @Test
    func `Pre-cancelled setSecurityInfo reports cancellation`() async throws {

        let path = workspace.path("missing")
        let asyncFileSystem = self.asyncFileSystem

        await Support.expectPreCancelled {
            try await asyncFileSystem.setSecurityInfo(forItemAt: path, with: .init(dacl: .null))
        }

    }

}

#endif
