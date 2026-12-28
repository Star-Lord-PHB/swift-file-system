import Foundation
import PlatformCLib
import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    @Suite("Extended attributes")
    struct ExtendedAttributeTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.ExtendedAttributeTests {

    private static var alphaName: PlatformExtendedAttributeName { .user("sfs.alpha") }
    private static var betaName: PlatformExtendedAttributeName { .user("sfs.beta") }
    private static var missingName: PlatformExtendedAttributeName { .user("sfs.missing") }

    #if canImport(Darwin) || os(Linux) || os(Android)
    private func nativeGetXattr(
        at path: FilePath,
        rawName: String,
        followSymlink: Bool
    ) -> Data? {
        let size = path.withPlatformString { pathPtr in
            #if canImport(Darwin)
            getxattr(pathPtr, rawName, nil, 0, 0, followSymlink ? 0 : XATTR_NOFOLLOW)
            #else
            followSymlink ? getxattr(pathPtr, rawName, nil, 0) : lgetxattr(pathPtr, rawName, nil, 0)
            #endif
        }
        guard size >= 0 else { return nil }
        guard size > 0 else { return Data() }
        var data = Data(count: size)
        let bytesRead = data.withUnsafeMutableBytes { buf in
            path.withPlatformString { pathPtr in
                #if canImport(Darwin)
                getxattr(pathPtr, rawName, buf.baseAddress, buf.count, 0, followSymlink ? 0 : XATTR_NOFOLLOW)
                #else
                followSymlink
                    ? getxattr(pathPtr, rawName, buf.baseAddress, buf.count)
                    : lgetxattr(pathPtr, rawName, buf.baseAddress, buf.count)
                #endif
            }
        }
        guard bytesRead >= 0 else { return nil }
        data.count = bytesRead
        return data
    }
    #endif


    #if os(OpenBSD)

    @Test
    func `All extended attribute operations report unsupported on OpenBSD`() throws {

        let path = try workspace.makeFile(at: "file")

        let getErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName)
        }
        #expect(getErr?.kind == .unsupported)
        #expect(getErr?.systemCode == nil)

        var withBodyCalled = false
        let withErr = #expect(throws: PlatformError.self) {
            try fileSystem.withExtendedAttribute(ofItemAt: path, name: Self.alphaName) { _ in
                withBodyCalled = true
            }
        }
        #expect(withErr?.kind == .unsupported)
        #expect(withErr?.systemCode == nil)
        #expect(!withBodyCalled)

        let setErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: ByteBuffer([1]))
        }
        #expect(setErr?.kind == .unsupported)
        #expect(setErr?.systemCode == nil)

        let removeErr = #expect(throws: PlatformError.self) {
            try fileSystem.removeExtendedAttribute(forItemAt: path, name: Self.alphaName)
        }
        #expect(removeErr?.kind == .unsupported)
        #expect(removeErr?.systemCode == nil)

        let listErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributeNames(ofItemAt: path)
        }
        #expect(listErr?.kind == .unsupported)
        #expect(listErr?.systemCode == nil)

        let allErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: path)
        }
        #expect(allErr?.kind == .unsupported)
        #expect(allErr?.systemCode == nil)

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: path, names: [])
        }
        #expect(batchErr?.kind == .unsupported)
        #expect(batchErr?.systemCode == nil)

    }

    #else

    @Test(arguments: [false, true])
    func `Regular file and directory set, read, overwrite, list, batch read, and remove`(isDirectory: Bool) throws {

        let path = isDirectory
            ? try workspace.makeDirectory(at: "ea-dir")
            : try workspace.makeFile(at: "ea-file", contents: "payload")
        try Support.requireExtendedAttributesAvailable(at: path)

        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == nil)
        #expect(try !fileSystem.extendedAttributeNames(ofItemAt: path).contains(Self.alphaName))

        // Set via ByteBuffer and RawSpan.
        let alphaValue = ByteBuffer(Array("hello-alpha".utf8))
        let betaRaw = Data([0x00, 0x01, 0x7F, 0xFF, 0x42])
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: alphaValue)
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.betaName, value: betaRaw.bytes)

        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == alphaValue)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.betaName) == ByteBuffer(betaRaw))

        // Cross-check with native oracle.
        #if canImport(Darwin) || os(Linux) || os(Android)
        #expect(nativeGetXattr(at: path, rawName: Self.alphaName.rawName, followSymlink: true) == Data("hello-alpha".utf8))
        #expect(nativeGetXattr(at: path, rawName: Self.betaName.rawName, followSymlink: true) == betaRaw)
        #elseif canImport(WinSDK)
        let nativeAll = try Support.captureWindowsExtendedAttributes(at: path)
        #expect(nativeAll["SFS.ALPHA"] == Data("hello-alpha".utf8))
        #expect(nativeAll["SFS.BETA"] == betaRaw)
        #endif

        // Overwrite with larger then smaller value.
        let larger = ByteBuffer(repeating: 0xAB, count: 1024)
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: larger)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == larger)

        let shorter = ByteBuffer([0x10, 0x20])
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: shorter)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == shorter)

        // List names and read all attributes (user and all scopes).
        let userNames = try fileSystem.extendedAttributeNames(ofItemAt: path, scope: .user)
        #expect(userNames.contains(Self.alphaName))
        #expect(userNames.contains(Self.betaName))

        let allNames = try fileSystem.extendedAttributeNames(ofItemAt: path, scope: .all)
        #expect(allNames.contains(Self.alphaName))
        #expect(allNames.contains(Self.betaName))

        let allUserAttrs = try fileSystem.extendedAttributes(ofItemAt: path, scope: .user)
        #expect(allUserAttrs[Self.alphaName] == shorter)
        #expect(allUserAttrs[Self.betaName] == ByteBuffer(betaRaw))
        #expect(allUserAttrs[Self.missingName] == nil)

        // Batch read with existing, missing, and duplicate names (Sequence / Set).
        let batch = try fileSystem.extendedAttributes(
            ofItemAt: path,
            names: [Self.alphaName, Self.missingName, Self.alphaName, Self.betaName]
        )
        #expect(batch.count == 2)
        #expect(batch[Self.alphaName] == shorter)
        #expect(batch[Self.betaName] == ByteBuffer(betaRaw))

        let batchFromSet = try fileSystem.extendedAttributes(
            ofItemAt: path,
            names: Set([Self.betaName, Self.missingName])
        )
        #expect(batchFromSet == [Self.betaName: ByteBuffer(betaRaw)])

        // Remove existing and verify idempotent remove on absent attribute.
        try fileSystem.removeExtendedAttribute(forItemAt: path, name: Self.alphaName)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == nil)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.betaName) == ByteBuffer(betaRaw))

        // Removing again is a no-op.
        try fileSystem.removeExtendedAttribute(forItemAt: path, name: Self.alphaName)
        try fileSystem.removeExtendedAttribute(forItemAt: path, name: Self.missingName)

    }


    @Test
    func `Empty value is preserved on POSIX and rejected as unsupported on Windows`() throws {

        let path = try workspace.makeFile(at: "empty-val")
        try Support.requireExtendedAttributesAvailable(at: path)

        let existing = ByteBuffer([0x01, 0x02])
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: existing)

        #if canImport(WinSDK)
        let err = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: ByteBuffer())
        }
        #expect(err?.kind == .unsupported)
        #expect(err?.systemCode == nil)
        // Existing value was not deleted.
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == existing)
        #else
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: ByteBuffer())
        let readBack = try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName)
        #expect(readBack == ByteBuffer())
        #expect(try fileSystem.extendedAttributeNames(ofItemAt: path).contains(Self.alphaName))
        let all = try fileSystem.extendedAttributes(ofItemAt: path)
        #expect(all[Self.alphaName] == ByteBuffer())
        #endif

    }


    @Test
    func `Batch read with empty names returns empty dictionary without touching missing path`() throws {

        let missingPath = workspace.path("does-not-exist")
        let result = try fileSystem.extendedAttributes(ofItemAt: missingPath, names: [])
        #expect(result.isEmpty)

    }


    @Test(arguments: [true, false])
    func `Missing item fails with notFound across all non-empty operations`(followSymlink: Bool) throws {

        let missing = workspace.path("missing-file")

        let getErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(
                ofItemAt: missing,
                name: Self.alphaName,
                followSymlink: followSymlink
            )
        }
        #expect(getErr?.kind == .notFound)
        #expect(getErr?.operation == .fetchExtendedAttribute(missing, attributeName: Self.alphaName, followSymlink: followSymlink))

        var withBodyCalled = false
        let withErr = #expect(throws: PlatformError.self) {
            try fileSystem.withExtendedAttribute(
                ofItemAt: missing,
                name: Self.alphaName,
                followSymlink: followSymlink
            ) { _ in
                withBodyCalled = true
            }
        }
        #expect(withErr?.kind == .notFound)
        #expect(withErr?.operation == .fetchExtendedAttribute(missing, attributeName: Self.alphaName, followSymlink: followSymlink))
        #expect(!withBodyCalled)

        let setErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(
                forItemAt: missing,
                name: Self.alphaName,
                value: ByteBuffer([1]),
                followSymlink: followSymlink
            )
        }
        #expect(setErr?.kind == .notFound)
        #expect(setErr?.operation == .setExtendedAttribute(missing, attributeName: Self.alphaName, followSymlink: followSymlink))

        let removeErr = #expect(throws: PlatformError.self) {
            try fileSystem.removeExtendedAttribute(
                forItemAt: missing,
                name: Self.alphaName,
                followSymlink: followSymlink
            )
        }
        #expect(removeErr?.kind == .notFound)
        #expect(removeErr?.operation == .removeExtendedAttribute(missing, attributeName: Self.alphaName, followSymlink: followSymlink))

        let listErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributeNames(ofItemAt: missing, followSymlink: followSymlink)
        }
        #expect(listErr?.kind == .notFound)
        #expect(listErr?.operation == .listExtendedAttributeNames(missing, scope: .user, followSymlink: followSymlink))

        let allErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: missing, followSymlink: followSymlink)
        }
        #expect(allErr?.kind == .notFound)
        #expect(allErr?.operation == .fetchExtendedAttributes(missing, scope: .user, followSymlink: followSymlink))

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(
                ofItemAt: missing,
                names: [Self.alphaName],
                followSymlink: followSymlink
            )
        }
        #expect(batchErr?.kind == .notFound)
        #expect(batchErr?.operation == .fetchExtendedAttributes(missing, followSymlink: followSymlink))

    }


    @Test
    func `Invalid attribute names fail with invalidInput`() throws {

        let path = try workspace.makeFile(at: "invalid-name")
        try Support.requireExtendedAttributesAvailable(at: path)

        let embeddedNul = PlatformExtendedAttributeName.user("bad\0name")
        #if os(FreeBSD)
        let emptyRaw = PlatformExtendedAttributeName.raw("", in: .user)
        #else
        let emptyRaw = PlatformExtendedAttributeName.raw("")
        #endif

        for invalid in [embeddedNul, emptyRaw] {
            let getErr = #expect(throws: PlatformError.self) {
                _ = try fileSystem.extendedAttribute(ofItemAt: path, name: invalid)
            }
            #expect(getErr?.kind == .invalidInput)
            #expect(getErr?.systemCode == nil)

            var withBodyCalled = false
            let withErr = #expect(throws: PlatformError.self) {
                try fileSystem.withExtendedAttribute(ofItemAt: path, name: invalid) { _ in
                    withBodyCalled = true
                }
            }
            #expect(withErr?.kind == .invalidInput)
            #expect(withErr?.systemCode == nil)
            #expect(!withBodyCalled)

            let setErr = #expect(throws: PlatformError.self) {
                try fileSystem.setExtendedAttribute(forItemAt: path, name: invalid, value: ByteBuffer([1]))
            }
            #expect(setErr?.kind == .invalidInput)
            #expect(setErr?.systemCode == nil)

            let removeErr = #expect(throws: PlatformError.self) {
                try fileSystem.removeExtendedAttribute(forItemAt: path, name: invalid)
            }
            #expect(removeErr?.kind == .invalidInput)
            #expect(removeErr?.systemCode == nil)

            let batchErr = #expect(throws: PlatformError.self) {
                _ = try fileSystem.extendedAttributes(ofItemAt: path, names: [Self.alphaName, invalid])
            }
            #expect(batchErr?.kind == .invalidInput)
            #expect(batchErr?.systemCode == nil)
        }

    }


    @Test(arguments: [false, true])
    func `Symlink follow vs no-follow respects platform semantics`(isDirectory: Bool) throws {

        let target = isDirectory
            ? try workspace.makeDirectory(at: "target-dir")
            : try workspace.makeFile(at: "target-file")
        try Support.requireExtendedAttributesAvailable(at: target)
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let targetValue = ByteBuffer(Array("on-target".utf8))
        try fileSystem.setExtendedAttribute(forItemAt: link, name: Self.alphaName, value: targetValue, followSymlink: true)

        #expect(try fileSystem.extendedAttribute(ofItemAt: target, name: Self.alphaName) == targetValue)
        #expect(try fileSystem.extendedAttribute(ofItemAt: link, name: Self.alphaName, followSymlink: true) == targetValue)
        #expect(try fileSystem.extendedAttribute(ofItemAt: link, name: Self.alphaName, followSymlink: false) == nil)

        #if canImport(Darwin) || canImport(WinSDK) || os(FreeBSD)
        let linkValue = ByteBuffer(Array("on-link".utf8))
        try fileSystem.setExtendedAttribute(forItemAt: link, name: Self.alphaName, value: linkValue, followSymlink: false)

        #expect(try fileSystem.extendedAttribute(ofItemAt: link, name: Self.alphaName, followSymlink: false) == linkValue)
        #expect(try fileSystem.extendedAttribute(ofItemAt: target, name: Self.alphaName) == targetValue)
        #expect(try fileSystem.extendedAttributeNames(ofItemAt: link, followSymlink: false).contains(Self.alphaName))

        try fileSystem.removeExtendedAttribute(forItemAt: link, name: Self.alphaName, followSymlink: false)
        #expect(try fileSystem.extendedAttribute(ofItemAt: link, name: Self.alphaName, followSymlink: false) == nil)
        #expect(try fileSystem.extendedAttribute(ofItemAt: target, name: Self.alphaName) == targetValue)
        #elseif os(Linux) || os(Android)
        // Linux VFS rejects user.* extended attributes on symlinks.
        let linkNames = try fileSystem.extendedAttributeNames(ofItemAt: link, scope: .user, followSymlink: false)
        #expect(linkNames.isEmpty)
        let err = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(
                forItemAt: link,
                name: Self.alphaName,
                value: ByteBuffer([1]),
                followSymlink: false
            )
        }
        #expect(err?.kind == .permissionDenied)
        #endif

    }


    @Test
    func `Dangling symlink fails when followed and targets the link itself when not followed`() throws {

        let probe = try workspace.makeFile(at: "probe")
        try Support.requireExtendedAttributesAvailable(at: probe)
        let dangling = try workspace.makeSymlink(at: "dangling", pointingTo: "no-such-target")

        let followGetErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(ofItemAt: dangling, name: Self.alphaName, followSymlink: true)
        }
        #expect(followGetErr?.kind == .notFound)

        let followListErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributeNames(ofItemAt: dangling, followSymlink: true)
        }
        #expect(followListErr?.kind == .notFound)

        let followSetErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(
                forItemAt: dangling,
                name: Self.alphaName,
                value: ByteBuffer([1]),
                followSymlink: true
            )
        }
        #expect(followSetErr?.kind == .notFound)

        #if canImport(Darwin) || canImport(WinSDK) || os(FreeBSD)
        let linkValue = ByteBuffer(Array("on-dangling-link".utf8))
        try fileSystem.setExtendedAttribute(
            forItemAt: dangling,
            name: Self.betaName,
            value: linkValue,
            followSymlink: false
        )
        #expect(try fileSystem.extendedAttribute(ofItemAt: dangling, name: Self.betaName, followSymlink: false) == linkValue)
        #expect(try fileSystem.extendedAttributeNames(ofItemAt: dangling, followSymlink: false).contains(Self.betaName))
        try fileSystem.removeExtendedAttribute(forItemAt: dangling, name: Self.betaName, followSymlink: false)
        #expect(try fileSystem.extendedAttribute(ofItemAt: dangling, name: Self.betaName, followSymlink: false) == nil)
        #elseif os(Linux) || os(Android)
        // Linux forbids `user.*` xattrs on symlinks (`EPERM`), while listing/reading with `followSymlink: false`
        // acts on the symlink itself rather than failing with ENOENT.
        #expect(try fileSystem.extendedAttributeNames(ofItemAt: dangling, scope: .user, followSymlink: false).isEmpty)
        #expect(try fileSystem.extendedAttribute(ofItemAt: dangling, name: Self.alphaName, followSymlink: false) == nil)
        let setErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(
                forItemAt: dangling,
                name: Self.alphaName,
                value: ByteBuffer([1]),
                followSymlink: false
            )
        }
        #expect(setErr?.kind == .permissionDenied)
        #endif

    }


    @Test
    func `Non-Unicode path name targets the exact path rather than a U+FFFD sibling`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)

        let seed = try workspace.makeFile(at: "seed")
        try Support.requireExtendedAttributesAvailable(at: seed)

        let rawName = Support.nonUnicodeName("ea-file")
        let siblingName = Support.nameAfterLossyStringConversion(of: rawName)
        let targetPath = try workspace.renameNatively(seed, to: rawName)
        #if canImport(WinSDK)
        defer {
            _ = targetPath.withPlatformString { DeleteFileW($0) }
        }
        #endif
        let siblingPath = try workspace.makeFile(at: FilePath(root: nil, [siblingName]))

        let value = ByteBuffer(Array("exact-path-bytes".utf8))
        try fileSystem.setExtendedAttribute(
            forItemAt: targetPath,
            name: Self.alphaName,
            value: value,
            followSymlink: false
        )

        #if canImport(Darwin) || os(Linux) || os(Android)
        #expect(nativeGetXattr(at: targetPath, rawName: Self.alphaName.rawName, followSymlink: false) == Data("exact-path-bytes".utf8))
        #expect(nativeGetXattr(at: siblingPath, rawName: Self.alphaName.rawName, followSymlink: false) == nil)
        #elseif canImport(WinSDK)
        #expect(try Support.captureWindowsExtendedAttributes(at: targetPath) == ["SFS.ALPHA": Data("exact-path-bytes".utf8)])
        #expect(try Support.captureWindowsExtendedAttributes(at: siblingPath).isEmpty)
        #endif

        #expect(try fileSystem.extendedAttribute(ofItemAt: targetPath, name: Self.alphaName, followSymlink: false) == value)
        #expect(try fileSystem.extendedAttribute(ofItemAt: siblingPath, name: Self.alphaName, followSymlink: false) == nil)
        #expect(try fileSystem.extendedAttributeNames(ofItemAt: targetPath, followSymlink: false).contains(Self.alphaName))

        try fileSystem.removeExtendedAttribute(forItemAt: targetPath, name: Self.alphaName, followSymlink: false)
        #if canImport(Darwin) || os(Linux) || os(Android)
        #expect(nativeGetXattr(at: targetPath, rawName: Self.alphaName.rawName, followSymlink: false) == nil)
        #elseif canImport(WinSDK)
        #expect(try Support.captureWindowsExtendedAttributes(at: targetPath).isEmpty)
        #endif

    }


    @Test
    func `withExtendedAttribute reads small, large, empty, and missing values and propagates closure errors`() throws {

        struct ClosureError: Error, Equatable {
            let tag: Int
        }
        struct NonCopyableResult: ~Copyable {
            let bytes: [UInt8]
        }

        let path = try workspace.makeFile(at: "with-ea")
        try Support.requireExtendedAttributesAvailable(at: path)

        // Missing attribute invokes closure once with `nil`.
        var callCount = 0
        let missingResult = try fileSystem.withExtendedAttribute(ofItemAt: path, name: Self.alphaName) { span in
            callCount += 1
            return span == nil ? "absent" : "present"
        }
        #expect(callCount == 1)
        #expect(missingResult == "absent")

        // Small value (hits the stack fast path) with a ~Copyable return type.
        let smallBytes = Array("small-ea-payload".utf8)
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: ByteBuffer(smallBytes))
        let nonCopyable = try fileSystem.withExtendedAttribute(
            ofItemAt: path,
            name: Self.alphaName
        ) { span in
            guard let span else { return NonCopyableResult(bytes: []) }
            return NonCopyableResult(bytes: span.withUnsafeBytes { Array($0) })
        }
        #expect(nonCopyable.bytes == smallBytes)

        // Large value exceeding the initial stack buffer exercises the resize/retry path.
        let largeBytes = (0 ..< 2048).map { UInt8($0 & 0xFF) }
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: ByteBuffer(largeBytes))
        var copied = [UInt8]()
        try fileSystem.withExtendedAttribute(ofItemAt: path, name: Self.alphaName) { span in
            guard let span else { return }
            copied = span.withUnsafeBytes { Array($0) }
        }
        #expect(copied == largeBytes)

        #if !canImport(WinSDK)
        // Empty value on POSIX passes a non-nil empty RawSpan (distinct from nil).
        try fileSystem.setExtendedAttribute(forItemAt: path, name: Self.alphaName, value: ByteBuffer())
        let emptyCount = try fileSystem.withExtendedAttribute(ofItemAt: path, name: Self.alphaName) { span in
            span?.byteCount
        }
        #expect(emptyCount == 0)
        #endif

        // Symlink followSymlink: true vs false.
        let link = try workspace.makeSymlink(at: "with-ea-link", pointingTo: path)
        let followedPresent = try fileSystem.withExtendedAttribute(
            ofItemAt: link,
            name: Self.alphaName,
            followSymlink: true
        ) { $0 != nil }
        let unfollowedPresent = try fileSystem.withExtendedAttribute(
            ofItemAt: link,
            name: Self.alphaName,
            followSymlink: false
        ) { $0 != nil }
        #expect(followedPresent)
        #expect(!unfollowedPresent)

        // Custom error thrown by the closure propagates unchanged (not wrapped in PlatformError).
        let customErr = #expect(throws: ClosureError.self) {
            try fileSystem.withExtendedAttribute(ofItemAt: path, name: Self.alphaName) { _ in
                throw ClosureError(tag: 42)
            }
        }
        #expect(customErr == ClosureError(tag: 42))

        // Even a LowLevelError thrown by the closure must propagate unchanged, not as PlatformError.
        let lowLevelErr = #expect(throws: LowLevelError.self) {
            try fileSystem.withExtendedAttribute(ofItemAt: path, name: Self.missingName) { _ in
                throw LowLevelError(kind: .invalidInput)
            }
        }
        #expect(lowLevelErr?.kind == .invalidInput)

    }

    #endif

}
