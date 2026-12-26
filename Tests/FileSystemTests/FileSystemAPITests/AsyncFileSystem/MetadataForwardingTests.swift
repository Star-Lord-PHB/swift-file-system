import Testing
import SwiftFileSystem
import SwiftAsyncFileSystem



extension AsyncFileSystemAPITests {

    @Suite("Metadata forwarding")
    struct MetadataForwardingTests {

        typealias Support = AsyncFileSystemAPITests.Support

        let fileSystem = FileSystem()
        let asyncFileSystem = AsyncFileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension AsyncFileSystemAPITests.MetadataForwardingTests {

    @Test
    func `info forwards the follow-symlinks option`() async throws {

        let missingTarget = workspace.path("missing-target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: missingTarget)

        let linkInfo = try await asyncFileSystem.info(ofItemAt: link, followSymlink: false)

        let expectedInfo = try fileSystem.info(ofItemAt: link, followSymlink: false)
        #expect(linkInfo == expectedInfo)

    }


    @Test
    func `info passes through the missing-item error`() async throws {

        let path = workspace.path("missing")

        let error = await #expect(throws: PlatformError.self) {
            try await asyncFileSystem.info(ofItemAt: path)
        }

        #expect(error?.kind == .notFound)

    }


    @Test
    func `setTimes forwards distinct access and modification times`() async throws {

        let path = try workspace.makeFile(at: "file")
        let accessTime = FileTimeSpec(seconds: 1_706_745_678, nanoseconds: 123_456_700)
        let modificationTime = FileTimeSpec(seconds: 1_696_543_210, nanoseconds: 234_567_800)

        try await asyncFileSystem.setTimes(
            forItemAt: path,
            access: accessTime,
            modification: modificationTime
        )

        let timesAfterSet = try Support.ItemMetadata.Times.capture(at: path)
        Support.expectTimestampEquals(
            timesAfterSet.access,
            .init(fileTimeSpec: accessTime),
            comment: "Access time"
        )
        Support.expectTimestampEquals(
            timesAfterSet.modification,
            .init(fileTimeSpec: modificationTime),
            comment: "Modification time"
        )

    }


    @Test
    func `setAttributes forwards attributes`() async throws {

        let path = try workspace.makeFile(at: "file")
        #if canImport(WinSDK)
        var requestedAttributes = try Support.ItemMetadata.captureAttributes(at: path).values
        requestedAttributes.insert(.windows(.isHidden))
        let expectedAttribute = PlatformFileAttributes.windows(.isHidden)
        #elseif os(Linux) || os(Android)
        let requestedAttributes = .linux(.noDump) as PlatformFileAttributes
        let expectedAttribute = PlatformFileAttributes.linux(.noDump)
        #else
        let requestedAttributes = .bsd(.noDump) as PlatformFileAttributes
        let expectedAttribute = PlatformFileAttributes.bsd(.noDump)
        #endif
        try Support.requireAttributeQueryAvailable(for: expectedAttribute, at: path)

        try await asyncFileSystem.setAttributes(forItemAt: path, attributes: requestedAttributes)

        #expect(
            try Support.ItemMetadata.captureAttributes(at: path).values
                .contains(expectedAttribute)
        )

    }


    @Test
    func `canAccess forwards a non-default access mode`() async throws {

        let path = try workspace.makeFile(at: "file")

        #expect(try await asyncFileSystem.canAccess(itemAt: path, for: [.read]))

    }


    @Test
    func `owner matches the synchronous result`() async throws {

        let path = try workspace.makeFile(at: "file")

        let ownership = try await asyncFileSystem.owner(ofItemAt: path)

        let expectedOwnership = try fileSystem.owner(ofItemAt: path)
        #expect(ownership.owner == expectedOwnership.owner)
        #expect(ownership.group == expectedOwnership.group)

    }


    @Test
    func `extended attribute operations forward to synchronous FileSystem`() async throws {

        let path = try workspace.makeFile(at: "ea-async")
        try Support.requireExtendedAttributesAvailable(at: path)

        let alpha = PlatformExtendedAttributeName.user("sfs.async.alpha")
        let beta = PlatformExtendedAttributeName.user("sfs.async.beta")
        let alphaValue = ByteBuffer(Array("async-alpha".utf8))
        let betaValue = ByteBuffer([0x01, 0x02, 0x03])

        #expect(try await asyncFileSystem.extendedAttribute(ofItemAt: path, name: alpha) == nil)

        try await asyncFileSystem.setExtendedAttribute(forItemAt: path, name: alpha, value: alphaValue)
        try await asyncFileSystem.setExtendedAttribute(forItemAt: path, name: beta, value: betaValue.bytes)

        #expect(try await asyncFileSystem.extendedAttribute(ofItemAt: path, name: alpha) == alphaValue)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: beta) == betaValue)

        let names = try await asyncFileSystem.extendedAttributeNames(ofItemAt: path, scope: .user)
        #expect(names.contains(alpha))
        #expect(names.contains(beta))

        let all = try await asyncFileSystem.extendedAttributes(ofItemAt: path, scope: .user)
        #expect(all[alpha] == alphaValue)
        #expect(all[beta] == betaValue)

        let batch = try await asyncFileSystem.extendedAttributes(ofItemAt: path, names: [alpha, .user("sfs.async.missing")])
        #expect(batch == [alpha: alphaValue])

        try await asyncFileSystem.removeExtendedAttribute(forItemAt: path, name: alpha)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: alpha) == nil)

        // Verify followSymlink: false forwarding on a symlink.
        let link = try workspace.makeSymlink(at: "ea-async-link", pointingTo: path)
        #expect(try await asyncFileSystem.extendedAttribute(ofItemAt: link, name: beta, followSymlink: true) == betaValue)
        #expect(try await asyncFileSystem.extendedAttribute(ofItemAt: link, name: beta, followSymlink: false) == nil)
        #expect(try await asyncFileSystem.extendedAttributes(ofItemAt: link, names: [beta], followSymlink: false).isEmpty)

        // Verify withExtendedAttribute forwarding (present, absent, followSymlink, and closure error propagation).
        struct ClosureError: Error, Equatable {}
        let readViaClosure = try await asyncFileSystem.withExtendedAttribute(
            ofItemAt: path,
            name: beta
        ) { span in
            if let span { ByteBuffer(span) } else { nil }
        } as ByteBuffer?
        #expect(readViaClosure == betaValue)
        let missingViaClosure = try await asyncFileSystem.withExtendedAttribute(
            ofItemAt: link,
            name: beta,
            followSymlink: false
        ) { $0 == nil }
        #expect(missingViaClosure)

        await #expect(throws: ClosureError.self) {
            try await asyncFileSystem.withExtendedAttribute(ofItemAt: path, name: beta) { _ in
                throw ClosureError()
            }
        }

    }

}
