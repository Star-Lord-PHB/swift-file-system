import Testing
import SwiftFileSystem
import SwiftAsyncFileSystem



extension AsyncFileHandleAPITests.MetadataTests {

    @Suite("Forwarding")
    struct ForwardingTests {

        typealias Support = AsyncFileHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: The metadata family is one protocol extension shared by every async handle kind and
// view; each method is executor dispatch of the synchronous extension on `SyncHandleAdapter`, so
// the forwarding and cancellation contracts are proven once here on the read handle, the
// least privileged kind: on Windows every setter reopens for the rights it needs, so this is
// the path with the most machinery behind it. The platform-conditional shells (POSIX
// permissions, Linux inode flags, Windows security) live in their own suites, and the
// per-kind plumbing is covered by the all-handle-types suite. `SwiftFileSystem` is imported
// for the path-based `FileInfo` oracle only.
extension AsyncFileHandleAPITests.MetadataTests.ForwardingTests {

    private var sampleAccessTime: FileTimeSpec {
        .init(seconds: 1_706_745_678, nanoseconds: 123_456_700)
    }


    private var sampleModificationTime: FileTimeSpec {
        .init(seconds: 1_696_543_210, nanoseconds: 234_567_800)
    }


    @Test
    func `info matches path-based FileInfo`() async throws {

        let path = try workspace.makeFile(at: "file", contents: "file contents")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        let actual = try await handle.info()
        let expected = try FileInfo(forItemAt: path)

        #expect(actual == expected)

        try await handle.close()

    }


    @Test
    func `type returns regular`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        #expect(try await handle.type() == .regular)

        try await handle.close()

    }


    @Test
    func `times matches independently captured times`() async throws {

        let path = try workspace.makeFile(at: "file", contents: "file contents")
        let handle = try await AsyncReadFileHandle(forFileAt: path)
        let expected = try Support.ItemMetadata.Times.capture(at: path)

        let actual = try await handle.times()

        Support.expectTimestampEquals(
            .init(fileTimeSpec: actual.lastAccess),
            expected.access,
            comment: "Access time"
        )
        Support.expectTimestampEquals(
            .init(fileTimeSpec: actual.lastModification),
            expected.modification,
            comment: "Modification time"
        )
        Support.expectTimestampEquals(
            .init(fileTimeSpec: actual.lastChange),
            expected.statusChange,
            comment: "Status-change time"
        )
        Support.expectTimestampEquals(
            actual.creation.map { .init(fileTimeSpec: $0) },
            expected.creation,
            comment: "Creation time"
        )

        try await handle.close()

    }


    @Test
    func `setTimes forwards distinct access and modification times`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        try await handle.setTimes(access: sampleAccessTime, modification: sampleModificationTime)

        try await handle.close()

        let timesAfterSet = try Support.ItemMetadata.Times.capture(at: path)
        Support.expectTimestampEquals(
            timesAfterSet.access,
            .init(fileTimeSpec: sampleAccessTime),
            comment: "Access time"
        )
        Support.expectTimestampEquals(
            timesAfterSet.modification,
            .init(fileTimeSpec: sampleModificationTime),
            comment: "Modification time"
        )

    }


    @Test
    func `attributes matches captured attributes`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        let actual = try await handle.attributes()
        let expected = try Support.ItemMetadata.captureAttributes(at: path).values

        #expect(actual == expected)

        try await handle.close()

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
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        try await handle.setAttributes(requestedAttributes)

        try await handle.close()

        #expect(
            try Support.ItemMetadata.captureAttributes(at: path).values
                .contains(expectedAttribute)
        )

    }


    @Test
    func `owner matches captured ownership`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        let actual = try await handle.owner()
        let expected = try Support.ItemMetadata.captureSecurity(at: path).ownership

        #expect(actual.owner == expected.owner)
        #expect(actual.group == expected.group)

        try await handle.close()

    }


    @Test
    func `extended attribute operations forward to synchronous handle`() async throws {

        let path = try workspace.makeFile(at: "ea-async-handle")
        try Support.requireExtendedAttributesAvailable(at: path)

        let handle = try await AsyncReadFileHandle(forFileAt: path)
        let alpha = PlatformExtendedAttributeName.user("sfs.async.handle.alpha")
        let beta = PlatformExtendedAttributeName.user("sfs.async.handle.beta")
        let alphaValue = ByteBuffer(Array("handle-alpha".utf8))
        let betaValue = ByteBuffer([0x0A, 0x0B])

        #expect(try await handle.extendedAttribute(named: alpha) == nil)

        try await handle.setExtendedAttribute(named: alpha, value: alphaValue)
        try await handle.setExtendedAttribute(named: beta, value: betaValue.bytes)

        #expect(try await handle.extendedAttribute(named: alpha) == alphaValue)
        #expect(try FileSystem().extendedAttribute(ofItemAt: path, name: beta) == betaValue)

        let names = try await handle.extendedAttributeNames(scope: .user)
        #expect(names.contains(alpha))
        #expect(names.contains(beta))

        let all = try await handle.extendedAttributes(scope: .user)
        #expect(all[alpha] == alphaValue)
        #expect(all[beta] == betaValue)

        let batch = try await handle.extendedAttributes(named: [beta, .user("sfs.async.handle.missing")])
        #expect(batch == [beta: betaValue])

        try await handle.removeExtendedAttribute(named: alpha)
        #expect(try await handle.extendedAttribute(named: alpha) == nil)

        struct ClosureError: Error, Equatable {}
        let betaViaClosure = try await handle.withExtendedAttribute(named: beta) { span in
            if let span { ByteBuffer(span) } else { nil }
        } as ByteBuffer?
        #expect(betaViaClosure == betaValue)
        let alphaMissing = try await handle.withExtendedAttribute(named: alpha) { $0 == nil }
        #expect(alphaMissing)
        await #expect(throws: ClosureError.self) {
            try await handle.withExtendedAttribute(named: beta) { _ in
                throw ClosureError()
            }
        }

        try await handle.close()

    }

}



// Pre-cancelled contract of every cross-platform metadata shell. The handle is open, so a
// body that ran would succeed; the `.cancelled` kind is the body-never-ran proof.
extension AsyncFileHandleAPITests.MetadataTests.ForwardingTests {

    @Test
    func `Pre-cancelled info reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.info()
        }

    }


    @Test
    func `Pre-cancelled type reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.type()
        }

    }


    @Test
    func `Pre-cancelled times reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.times()
        }

    }


    @Test
    func `Pre-cancelled setTimes reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)
        let accessTime = sampleAccessTime

        await Support.expectPreCancelled {
            try await handle.setTimes(access: accessTime)
        }

    }


    @Test
    func `Pre-cancelled attributes reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.attributes()
        }

    }


    @Test
    func `Pre-cancelled setAttributes reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.setAttributes([])
        }

    }


    @Test
    func `Pre-cancelled owner reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.owner()
        }

    }


    @Test
    func `Pre-cancelled setOwner reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let currentGroup = try Support.ItemMetadata.captureSecurity(at: path).ownership.group
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.setOwner(owner: nil, group: currentGroup)
        }

    }


    @Test
    func `Pre-cancelled extendedAttribute reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.extendedAttribute(named: .user("tag"))
        }

    }


    @Test
    func `Pre-cancelled withExtendedAttribute reports cancellation without running closure`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.withExtendedAttribute(named: .user("tag")) { _ in
                Issue.record("Closure must not execute when task is already cancelled")
            }
        }

    }


    @Test
    func `Pre-cancelled setExtendedAttribute reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.setExtendedAttribute(named: .user("tag"), value: ByteBuffer([1]))
        }

    }


    @Test
    func `Pre-cancelled removeExtendedAttribute reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.removeExtendedAttribute(named: .user("tag"))
        }

    }


    @Test
    func `Pre-cancelled extendedAttributeNames reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.extendedAttributeNames()
        }

    }


    @Test
    func `Pre-cancelled extendedAttributes by scope reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.extendedAttributes()
        }

    }


    @Test
    func `Pre-cancelled extendedAttributes by names reports cancellation`() async throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try await AsyncReadFileHandle(forFileAt: path)

        await Support.expectPreCancelled {
            try await handle.extendedAttributes(named: [.user("tag")])
        }

    }

}
