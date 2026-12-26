#if canImport(Darwin) || os(Linux) || os(Android)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension InternalFSAPITests {

    @Suite("POSIX extended attributes")
    struct PosixXattrTests {

        typealias Support = InternalFSAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension InternalFSAPITests.PosixXattrTests {

    private static var testAttrPrefix: String {
        #if canImport(Darwin)
        "com.example.sfs."
        #else
        "user.sfs."
        #endif
    }

    private static func attrName(_ suffix: String) -> String {
        testAttrPrefix + suffix
    }

    private static func bytesOf(_ span: RawSpan) -> [UInt8] {
        span.withUnsafeBytes { Array($0) }
    }

    /// Cancels the test if the workspace file system doesn't support user extended attributes.
    private func requireXattrSupported(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let probeName = Self.attrName("probe")
        var byte = 0x42 as UInt8
        let result = withUnsafeBytes(of: &byte) { ptr in
            path.withPlatformString { pathPtr in
                #if canImport(Darwin)
                setxattr(pathPtr, probeName, ptr.baseAddress, ptr.count, 0, 0)
                #else
                setxattr(pathPtr, probeName, ptr.baseAddress, ptr.count, 0)
                #endif
            }
        }
        if result == 0 {
            _ = path.withPlatformString { pathPtr in
                #if canImport(Darwin)
                removexattr(pathPtr, probeName, 0)
                #else
                removexattr(pathPtr, probeName)
                #endif
            }
            return
        }
        let err = errno
        try #require(
            err == ENOTSUP || err == EOPNOTSUPP || err == ENOSYS,
            "Native setxattr probe failed with errno \(err)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Extended attributes are not supported on the workspace file system (errno \(err))",
            sourceLocation: sourceLocation
        )
    }

    private func nativeGetXattr(
        at path: FilePath,
        name: String,
        followSymlink: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data? {
        #if canImport(Darwin)
        let options = followSymlink ? (0 as CInt) : XATTR_NOFOLLOW
        let size = path.withPlatformString { getxattr($0, name, nil, 0, 0, options) }
        if size < 0, errno == ENOATTR { return nil }
        #else
        let size = path.withPlatformString {
            followSymlink ? getxattr($0, name, nil, 0) : lgetxattr($0, name, nil, 0)
        }
        if size < 0, errno == ENODATA { return nil }
        #endif
        try #require(size >= 0, "Native getxattr size failed with errno \(errno)", sourceLocation: sourceLocation)
        var data = Data(count: size)
        if size > 0 {
            let read = data.withUnsafeMutableBytes { ptr in
                path.withPlatformString { pathPtr in
                    #if canImport(Darwin)
                    getxattr(pathPtr, name, ptr.baseAddress, ptr.count, 0, options)
                    #else
                    followSymlink
                        ? getxattr(pathPtr, name, ptr.baseAddress, ptr.count)
                        : lgetxattr(pathPtr, name, ptr.baseAddress, ptr.count)
                    #endif
                }
            }
            try #require(read == size, "Native getxattr read failed with errno \(errno)", sourceLocation: sourceLocation)
        }
        return data
    }


    @Test
    func `Regular file set, query size, read, overwrite with empty value, and remove`() throws {

        let path = try workspace.makeFile(at: "file")
        try requireXattrSupported(at: path)

        let name = Self.attrName("basic")
        let initial = Array("hello-path-xattr".utf8)
        try initial.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: path, name: name, value: ptr, followSymlink: true)
        }

        #expect(try nativeGetXattr(at: path, name: name, followSymlink: true) == Data(initial))

        let size = try InternalFS.getExtendedAttributeSize(forItemAt: path, name: name, followSymlink: true)
        #expect(size == initial.count)

        var out = [UInt8](repeating: 0, count: size)
        let readCount = try out.withUnsafeMutableBytes { ptr in
            try InternalFS.readExtendedAttribute(forItemAt: path, name: name, into: ptr, followSymlink: true)
        }
        #expect(readCount == initial.count)
        #expect(out == initial)

        // Overwrite with an empty value (0 bytes is preserved on POSIX).
        try InternalFS.setExtendedAttribute(
            forItemAt: path,
            name: name,
            value: UnsafeRawBufferPointer(start: nil, count: 0),
            followSymlink: true
        )
        #expect(try InternalFS.getExtendedAttributeSize(forItemAt: path, name: name, followSymlink: true) == 0)
        #expect(
            try InternalFS.readExtendedAttribute(
                forItemAt: path,
                name: name,
                into: UnsafeMutableRawBufferPointer(start: nil, count: 0),
                followSymlink: true
            ) == 0
        )

        // Remove and verify absence.
        try InternalFS.removeExtendedAttribute(forItemAt: path, name: name, followSymlink: true)
        let missingError = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(forItemAt: path, name: name, followSymlink: true)
        }
        #expect(missingError?.kind == .extendedAttributeNotFound)
        #if canImport(Darwin)
        #expect(missingError?.systemCode == .attributeNotFound)
        #else
        #expect(missingError?.systemCode == .noDataAvailable)
        #endif

    }


    @Test
    func `Directory supports set, query, read, list, and remove`() throws {

        let dir = try workspace.makeDirectory(at: "dir")
        try requireXattrSupported(at: dir)

        let name = Self.attrName("dir-attr")
        let payload = Array("directory-value".utf8)
        try payload.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: dir, name: name, value: ptr, followSymlink: false)
        }

        let size = try InternalFS.getExtendedAttributeSize(forItemAt: dir, name: name, followSymlink: false)
        #expect(size == payload.count)

        var out = [UInt8](repeating: 0, count: size)
        let read = try out.withUnsafeMutableBytes { ptr in
            try InternalFS.readExtendedAttribute(forItemAt: dir, name: name, into: ptr, followSymlink: false)
        }
        #expect(read == payload.count)
        #expect(out == payload)

        let names = try InternalFS.listExtendedAttributes(forItemAt: dir, followSymlink: false)
            .map { String(decoding: Self.bytesOf($0), as: UTF8.self) }
        #expect(names.contains(name))

        try InternalFS.removeExtendedAttribute(forItemAt: dir, name: name, followSymlink: false)
        let removedError = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(forItemAt: dir, name: name, followSymlink: false)
        }
        #expect(removedError?.kind == .extendedAttributeNotFound)

    }


    @Test
    func `Reading into a buffer that is too small reports insufficientBuffer`() throws {

        let path = try workspace.makeFile(at: "small-buf")
        try requireXattrSupported(at: path)

        let name = Self.attrName("large")
        let value = Array("0123456789".utf8)
        try value.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: path, name: name, value: ptr, followSymlink: true)
        }

        let smallErr = #expect(throws: LowLevelError.self) {
            var small = [UInt8](repeating: 0, count: 4)
            _ = try small.withUnsafeMutableBytes { ptr in
                try InternalFS.readExtendedAttribute(forItemAt: path, name: name, into: ptr, followSymlink: true)
            }
        }
        #expect(smallErr?.kind == .insufficientBuffer)
        #expect(smallErr?.systemCode == .resultTooLarge)

        let emptyErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.readExtendedAttribute(
                forItemAt: path,
                name: name,
                into: UnsafeMutableRawBufferPointer(start: nil, count: 0),
                followSymlink: true
            )
        }
        #expect(emptyErr?.kind == .insufficientBuffer)
        #expect(emptyErr?.systemCode == nil)

    }


    @Test
    func `Create and replace flags enforce existence preconditions`() throws {

        let path = try workspace.makeFile(at: "flags")
        try requireXattrSupported(at: path)

        let name = Self.attrName("flag-test")
        let v1 = Array("v1".utf8)
        let v2 = Array("v2".utf8)

        let replaceMissing = #expect(throws: LowLevelError.self) {
            try v1.withUnsafeBytes { ptr in
                #if canImport(Darwin)
                try InternalFS.setExtendedAttribute(
                    forItemAt: path, name: name, value: ptr, options: .replace, followSymlink: true
                )
                #else
                try InternalFS.setExtendedAttribute(
                    forItemAt: path, name: name, value: ptr, flags: .replace, followSymlink: true
                )
                #endif
            }
        }
        #expect(replaceMissing?.kind == .extendedAttributeNotFound)

        try v1.withUnsafeBytes { ptr in
            #if canImport(Darwin)
            try InternalFS.setExtendedAttribute(
                forItemAt: path, name: name, value: ptr, options: .create, followSymlink: true
            )
            #else
            try InternalFS.setExtendedAttribute(
                forItemAt: path, name: name, value: ptr, flags: .create, followSymlink: true
            )
            #endif
        }

        let createExisting = #expect(throws: LowLevelError.self) {
            try v2.withUnsafeBytes { ptr in
                #if canImport(Darwin)
                try InternalFS.setExtendedAttribute(
                    forItemAt: path, name: name, value: ptr, options: .create, followSymlink: true
                )
                #else
                try InternalFS.setExtendedAttribute(
                    forItemAt: path, name: name, value: ptr, flags: .create, followSymlink: true
                )
                #endif
            }
        }
        #expect(createExisting?.kind == .alreadyExists)

        try v2.withUnsafeBytes { ptr in
            #if canImport(Darwin)
            try InternalFS.setExtendedAttribute(
                forItemAt: path, name: name, value: ptr, options: .replace, followSymlink: true
            )
            #else
            try InternalFS.setExtendedAttribute(
                forItemAt: path, name: name, value: ptr, flags: .replace, followSymlink: true
            )
            #endif
        }
        #expect(try nativeGetXattr(at: path, name: name, followSymlink: true) == Data(v2))

    }


    @Test
    func `List extended attributes via size, single-call buffer, and owning retrying helper`() throws {

        let path = try workspace.makeFile(at: "list")
        try requireXattrSupported(at: path)

        let nameA = Self.attrName("alpha")
        let nameB = Self.attrName("beta")
        try Array("a".utf8).withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: path, name: nameA, value: ptr, followSymlink: true)
        }
        try Array("b".utf8).withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: path, name: nameB, value: ptr, followSymlink: true)
        }

        let owning = try InternalFS.listExtendedAttributes(forItemAt: path, followSymlink: true)
        let owningNames = Set(owning.map { String(decoding: Self.bytesOf($0), as: UTF8.self) })
        #expect(owningNames.contains(nameA))
        #expect(owningNames.contains(nameB))

        let listSize = try InternalFS.getExtendedAttributeListSize(forItemAt: path, followSymlink: true)
        #expect(listSize > 0)

        var raw = Data(count: listSize)
        let written = try raw.withUnsafeMutableBytes { ptr in
            try InternalFS.listExtendedAttributes(forItemAt: path, into: ptr, followSymlink: true)
        }
        #expect(written == listSize)
        if let parsed = PosixRawExtendedAttributeNameList.View(rawBytes: raw.bytes.extracting(0 ..< written)) {
            let parsedNames = Set(parsed.map { String(decoding: Self.bytesOf($0), as: UTF8.self) })
            #expect(parsedNames == owningNames)
        } else {
            Issue.record("Expected valid wire format from listExtendedAttributes(into:)")
        }

        let tinyErr = #expect(throws: LowLevelError.self) {
            var tiny = [UInt8](repeating: 0, count: 1)
            _ = try tiny.withUnsafeMutableBytes { ptr in
                try InternalFS.listExtendedAttributes(forItemAt: path, into: ptr, followSymlink: true)
            }
        }
        #expect(tinyErr?.kind == .insufficientBuffer)
        #expect(tinyErr?.systemCode == .resultTooLarge)

        let emptyErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.listExtendedAttributes(
                forItemAt: path,
                into: UnsafeMutableRawBufferPointer(start: nil, count: 0),
                followSymlink: true
            )
        }
        #expect(emptyErr?.kind == .insufficientBuffer)
        #expect(emptyErr?.systemCode == nil)

    }


    @Test
    func `Symlink followSymlink controls whether operations target the link or its destination`() throws {

        let target = try workspace.makeFile(at: "target")
        try requireXattrSupported(at: target)
        let link = try workspace.makeSymlink(at: "link", pointingTo: "target")
        let dangling = try workspace.makeSymlink(at: "dangling", pointingTo: "missing-target")

        let targetAttr = Self.attrName("target-only")
        let targetVal = Array("on-target".utf8)
        try targetVal.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: link, name: targetAttr, value: ptr, followSymlink: true)
        }
        #expect(try nativeGetXattr(at: target, name: targetAttr, followSymlink: false) == Data(targetVal))
        #expect(try nativeGetXattr(at: link, name: targetAttr, followSymlink: false) == nil)

        // Following reads the target's attribute.
        let followedSize = try InternalFS.getExtendedAttributeSize(forItemAt: link, name: targetAttr, followSymlink: true)
        #expect(followedSize == targetVal.count)

        // Not following does not see the target's attribute.
        let noFollowReadErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(forItemAt: link, name: targetAttr, followSymlink: false)
        }
        #expect(noFollowReadErr?.kind == .extendedAttributeNotFound)

        // Following a dangling symlink fails with notFound.
        let danglingFollowErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeListSize(forItemAt: dangling, followSymlink: true)
        }
        #expect(danglingFollowErr?.kind == .notFound)

        #if canImport(Darwin)
        // Darwin supports user xattrs directly on symlinks (including dangling ones).
        let linkAttr = Self.attrName("link-only")
        let linkVal = Array("on-link".utf8)
        try linkVal.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: link, name: linkAttr, value: ptr, followSymlink: false)
        }
        #expect(try nativeGetXattr(at: link, name: linkAttr, followSymlink: false) == Data(linkVal))
        #expect(try nativeGetXattr(at: target, name: linkAttr, followSymlink: false) == nil)

        // Passing XATTR_NOFOLLOW manually in rawValue must still follow when followSymlink is true.
        let manualNoFollow = DarwinXattrOptions(rawValue: XATTR_NOFOLLOW)
        #expect(
            try InternalFS.getExtendedAttributeSize(
                forItemAt: link, name: targetAttr, options: manualNoFollow, followSymlink: true
            ) == targetVal.count
        )
        let notOnTarget = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(
                forItemAt: link, name: linkAttr, options: manualNoFollow, followSymlink: true
            )
        }
        #expect(notOnTarget?.kind == .extendedAttributeNotFound)

        // Dangling symlink with followSymlink: false succeeds on the link itself.
        try linkVal.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: dangling, name: linkAttr, value: ptr, followSymlink: false)
        }
        let danglingNames = try InternalFS.listExtendedAttributes(forItemAt: dangling, followSymlink: false)
            .map { String(decoding: Self.bytesOf($0), as: UTF8.self) }
        #expect(danglingNames.contains(linkAttr))
        try InternalFS.removeExtendedAttribute(forItemAt: dangling, name: linkAttr, followSymlink: false)
        #else
        // Linux forbids `user.*` xattrs on symlinks (`EPERM`), while listing/reading with `followSymlink: false`
        // acts on the symlink itself rather than failing with ENOENT on a dangling link.
        let setOnLinkErr = #expect(throws: LowLevelError.self) {
            try targetVal.withUnsafeBytes { ptr in
                try InternalFS.setExtendedAttribute(forItemAt: link, name: targetAttr, value: ptr, followSymlink: false)
            }
        }
        #expect(setOnLinkErr?.kind == .permissionDenied)

        let danglingList = try InternalFS.listExtendedAttributes(forItemAt: dangling, followSymlink: false)
        let danglingNames = danglingList.map { String(decoding: Self.bytesOf($0), as: UTF8.self) }
        #expect(!danglingNames.contains(targetAttr))
        let danglingGetErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(forItemAt: dangling, name: targetAttr, followSymlink: false)
        }
        #expect(danglingGetErr?.kind == .extendedAttributeNotFound)
        #endif

    }


    @Test
    func `Missing path reports notFound`() throws {

        let missing = workspace.path("does-not-exist")
        let name = Self.attrName("any")

        for follow in [true, false] {
            let err = #expect(throws: LowLevelError.self) {
                _ = try InternalFS.getExtendedAttributeSize(forItemAt: missing, name: name, followSymlink: follow)
            }
            #expect(err?.kind == .notFound)
        }

    }


    @Test
    func `Path-based xattr calls on a FIFO without a writer do not block`() throws {

        let fifo = try workspace.makeFifo(at: "fifo")
        let name = Self.attrName("fifo-probe")

        // Path-based syscalls don't open the FIFO, so they must return immediately instead of blocking.
        for follow in [false, true] {
            let sizeResult = Result { () throws(LowLevelError) in
                try InternalFS.getExtendedAttributeListSize(forItemAt: fifo, followSymlink: follow)
            }
            switch sizeResult {
                case .success(let size):
                    #expect(size >= 0)
                case .failure(let error):
                    #expect(error.kind == .unsupported || error.kind == .permissionDenied)
            }

            let getErr = #expect(throws: LowLevelError.self) {
                _ = try InternalFS.getExtendedAttributeSize(forItemAt: fifo, name: name, followSymlink: follow)
            }
            #expect(
                getErr?.kind == .extendedAttributeNotFound
                    || getErr?.kind == .unsupported
                    || getErr?.kind == .permissionDenied
            )
        }

    }


    @Test
    func `Non-Unicode path name targets the exact byte path rather than a U+FFFD sibling`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)

        let seed = try workspace.makeFile(at: "seed")
        try requireXattrSupported(at: seed)

        let rawName = Support.nonUnicodeName("xattr-file")
        let siblingName = Support.nameAfterLossyStringConversion(of: rawName)
        let targetPath = try workspace.renameNatively(seed, to: rawName)
        let siblingPath = try workspace.makeFile(at: FilePath(root: nil, [siblingName]))

        let attr = Self.attrName("raw-path")
        let value = Array("exact-bytes".utf8)
        try value.withUnsafeBytes { ptr in
            try InternalFS.setExtendedAttribute(forItemAt: targetPath, name: attr, value: ptr, followSymlink: false)
        }

        #expect(try nativeGetXattr(at: targetPath, name: attr, followSymlink: false) == Data(value))
        #expect(try nativeGetXattr(at: siblingPath, name: attr, followSymlink: false) == nil)

        var out = [UInt8](repeating: 0, count: value.count)
        let read = try out.withUnsafeMutableBytes { ptr in
            try InternalFS.readExtendedAttribute(forItemAt: targetPath, name: attr, into: ptr, followSymlink: false)
        }
        #expect(read == value.count)
        #expect(out == value)

        try InternalFS.removeExtendedAttribute(forItemAt: targetPath, name: attr, followSymlink: false)
        #expect(try nativeGetXattr(at: targetPath, name: attr, followSymlink: false) == nil)

    }


    @Test
    func `RawSpan path overloads set, query size, read, list, remove, and reject invalid names`() throws {

        let path = try workspace.makeFile(at: "span-xattr")
        try requireXattrSupported(at: path)

        let attrBuf = ByteBuffer(Self.attrName("span-key").utf8)
        let payloadBuf = ByteBuffer("span-payload".utf8)
        try InternalFS.setExtendedAttribute(
            forItemAt: path,
            name: attrBuf.bytes,
            value: payloadBuf.bytes,
            followSymlink: true
        )

        #expect(
            try InternalFS.getExtendedAttributeSize(
                forItemAt: path,
                name: attrBuf.bytes,
                followSymlink: true
            ) == payloadBuf.count
        )

        var readBuf = ByteBuffer(count: payloadBuf.count)
        let bytesRead = try InternalFS.readExtendedAttribute(
            forItemAt: path,
            name: attrBuf.bytes,
            into: readBuf.mutableBytes,
            followSymlink: true
        )
        #expect(bytesRead == payloadBuf.count)
        #expect(readBuf == payloadBuf)

        let listSize = try InternalFS.getExtendedAttributeListSize(forItemAt: path, followSymlink: true)
        var listBuf = ByteBuffer(count: listSize)
        let listBytes = try InternalFS.listExtendedAttributes(
            forItemAt: path,
            into: listBuf.mutableBytes,
            followSymlink: true
        )
        if let listedView = PosixRawExtendedAttributeNameList.View(rawBytes: listBuf.bytes.extracting(0 ..< listBytes)) {
            #expect(listedView.contains { Self.bytesOf($0) == Array(attrBuf) })
        } else {
            Issue.record("Expected valid wire format from listExtendedAttributes(into:)")
        }

        try InternalFS.removeExtendedAttribute(
            forItemAt: path,
            name: attrBuf.bytes,
            followSymlink: true
        )
        let missingErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(
                forItemAt: path,
                name: attrBuf.bytes,
                followSymlink: true
            )
        }
        #expect(missingErr?.kind == .extendedAttributeNotFound)

        // Empty and embedded-NUL names fail with invalidInput.
        let emptyErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributeSize(
                forItemAt: path,
                name: RawSpan(),
                followSymlink: true
            )
        }
        #expect(emptyErr?.kind == .invalidInput)
        #expect(emptyErr?.systemCode == nil)

        let badBuf = ByteBuffer([0x75, 0x00, 0x61])
        let nulErr = #expect(throws: LowLevelError.self) {
            try InternalFS.removeExtendedAttribute(
                forItemAt: path,
                name: badBuf.bytes,
                followSymlink: true
            )
        }
        #expect(nulErr?.kind == .invalidInput)
        #expect(nulErr?.systemCode == nil)

    }

}

#endif
