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


    @Test
    func `Missing item fails with notFound across all non-empty operations`() throws {

        let missing = workspace.path("missing-file")

        let getErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(ofItemAt: missing, name: Self.alphaName)
        }
        #expect(getErr?.kind == .notFound)
        #expect(getErr?.operation == .fetchMeta(missing))

        let setErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(forItemAt: missing, name: Self.alphaName, value: ByteBuffer([1]))
        }
        #expect(setErr?.kind == .notFound)
        #expect(setErr?.operation == .setMeta(missing))

        let removeErr = #expect(throws: PlatformError.self) {
            try fileSystem.removeExtendedAttribute(forItemAt: missing, name: Self.alphaName)
        }
        #expect(removeErr?.kind == .notFound)
        #expect(removeErr?.operation == .setMeta(missing))

        let listErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributeNames(ofItemAt: missing)
        }
        #expect(listErr?.kind == .notFound)
        #expect(listErr?.operation == .fetchMeta(missing))

        let allErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: missing)
        }
        #expect(allErr?.kind == .notFound)
        #expect(allErr?.operation == .fetchMeta(missing))

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: missing, names: [Self.alphaName])
        }
        #expect(batchErr?.kind == .notFound)
        #expect(batchErr?.operation == .fetchMeta(missing))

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

        #if canImport(WinSDK)
        let tooLong = PlatformExtendedAttributeName.user(String(repeating: "a", count: 256))
        let longErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(ofItemAt: path, name: tooLong)
        }
        #expect(longErr?.kind == .invalidInput)
        #expect(longErr?.systemCode == nil)
        #endif

    }


    @Test
    func `Symlink follow vs no-follow respects platform semantics`() throws {

        let target = try workspace.makeFile(at: "target")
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

        // Dangling symlink with followSymlink: false still works.
        let dangling = try workspace.makeSymlink(at: "dangling", pointingTo: "no-such-target")
        try fileSystem.setExtendedAttribute(forItemAt: dangling, name: Self.betaName, value: linkValue, followSymlink: false)
        #expect(try fileSystem.extendedAttribute(ofItemAt: dangling, name: Self.betaName, followSymlink: false) == linkValue)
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


    #if canImport(WinSDK)
    @Test
    func `Windows dictionary keys match case-insensitively after NTFS uppercase normalization`() throws {

        let path = try workspace.makeFile(at: "win-case")
        try Support.requireExtendedAttributesAvailable(at: path)

        let mixedName = PlatformExtendedAttributeName.user("sfs.MixedCase")
        let upperName = PlatformExtendedAttributeName.user("SFS.MIXEDCASE")
        let value = ByteBuffer(Array("case-test".utf8))

        try fileSystem.setExtendedAttribute(forItemAt: path, name: mixedName, value: value)

        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: mixedName) == value)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: upperName) == value)

        let all = try fileSystem.extendedAttributes(ofItemAt: path)
        #expect(all[mixedName] == value)
        #expect(all[upperName] == value)

        let batch = try fileSystem.extendedAttributes(ofItemAt: path, names: [mixedName])
        #expect(batch[mixedName] == value)
        #expect(batch[upperName] == value)

        let names = try fileSystem.extendedAttributeNames(ofItemAt: path)
        #expect(names.contains(mixedName))
        #expect(names.contains(upperName))

    }
    #endif

    #if os(Linux) || os(Android)
    @Test
    func `Linux user scope filters out non-user namespaces while all scope includes them`() throws {

        let path = try workspace.makeFile(at: "linux-scope")
        try Support.requireExtendedAttributesAvailable(at: path)

        let userAttr = PlatformExtendedAttributeName.user("sfs.scope.user")
        let trustedAttr = PlatformExtendedAttributeName.raw("trusted.sfs.scope.admin")
        let userVal = ByteBuffer(Array("user-val".utf8))
        let trustedVal = ByteBuffer(Array("trusted-val".utf8))

        try fileSystem.setExtendedAttribute(forItemAt: path, name: userAttr, value: userVal)

        do {
            try fileSystem.setExtendedAttribute(forItemAt: path, name: trustedAttr, value: trustedVal)
        } catch {
            if error.kind == .permissionDenied || error.kind == .unsupported {
                try Test.cancel("Process lacks privileges to set trusted.* extended attributes (\(error))")
            }
            throw error
        }

        let userNames = try fileSystem.extendedAttributeNames(ofItemAt: path, scope: .user)
        #expect(userNames.contains(userAttr))
        #expect(!userNames.contains(trustedAttr))

        let allNames = try fileSystem.extendedAttributeNames(ofItemAt: path, scope: .all)
        #expect(allNames.contains(userAttr))
        #expect(allNames.contains(trustedAttr))

        let userMap = try fileSystem.extendedAttributes(ofItemAt: path, scope: .user)
        #expect(userMap[userAttr] == userVal)
        #expect(userMap[trustedAttr] == nil)

        let allMap = try fileSystem.extendedAttributes(ofItemAt: path, scope: .all)
        #expect(allMap[userAttr] == userVal)
        #expect(allMap[trustedAttr] == trustedVal)

        // Same check through a file handle.
        let handle = try ReadFileHandle(forFileAt: path)
        #expect(try !handle.extendedAttributeNames(scope: .user).contains(trustedAttr))
        #expect(try handle.extendedAttributeNames(scope: .all).contains(trustedAttr))
        #expect(try handle.extendedAttributes(scope: .user)[trustedAttr] == nil)
        #expect(try handle.extendedAttributes(scope: .all)[trustedAttr] == trustedVal)
        try handle.close()

    }


    @Test
    func `Non-UTF-8 POSIX extended attribute name round-trips losslessly through list, read, and remove`() throws {

        let path = try workspace.makeFile(at: "non-utf8-xattr")
        try Support.requireExtendedAttributesAvailable(at: path)

        let rawNameBytes: [UInt8] = Array("user.sfs.".utf8) + [0xFF, 0xFE, 0x80]
        let payload = ByteBuffer(Array("non-utf8-payload".utf8))
        let cName = rawNameBytes + [0 as UInt8]
        let setResult = cName.withUnsafeBytes { cNamePtr in
            payload.withUnsafeBytes { valPtr in
                path.withPlatformString { pathPtr in
                    setxattr(
                        pathPtr,
                        cNamePtr.baseAddress!.assumingMemoryBound(to: CChar.self),
                        valPtr.baseAddress,
                        valPtr.count,
                        0
                    )
                }
            }
        }
        if setResult != 0 {
            let err = errno
            try Test.cancel("File system rejected non-UTF-8 xattr name (errno \(err))")
        }

        let listed = try fileSystem.extendedAttributeNames(ofItemAt: path, scope: .user)
        let matched = try #require(listed.first { name in
            name.rawBytes.withUnsafeBytes { Array($0) } == rawNameBytes
        })
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: matched) == payload)
        #expect(try fileSystem.extendedAttributes(ofItemAt: path, names: [matched]) == [matched: payload])

        try fileSystem.removeExtendedAttribute(forItemAt: path, name: matched)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: matched) == nil)

    }
    #endif

    #endif

}
