#if canImport(Darwin) || os(Linux) || os(Android)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.PosixTests {

    @Suite("Extended attributes")
    struct PosixXattrTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.PosixTests.PosixXattrTests {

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
        on handle: borrowing UnsafeSystemHandle,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let probeName = Self.attrName("probe")
        var byte = 0x42 as UInt8
        let result = handle.withUnsafeRawHandle { fd in
            withUnsafeBytes(of: &byte) { ptr in
                #if canImport(Darwin)
                fsetxattr(fd, probeName, ptr.baseAddress, ptr.count, 0, 0)
                #else
                fsetxattr(fd, probeName, ptr.baseAddress, ptr.count, 0)
                #endif
            }
        }
        if result == 0 {
            _ = handle.withUnsafeRawHandle { fd in
                #if canImport(Darwin)
                fremovexattr(fd, probeName, 0)
                #else
                fremovexattr(fd, probeName)
                #endif
            }
            return
        }
        let err = errno
        try #require(
            err == ENOTSUP || err == EOPNOTSUPP || err == ENOSYS,
            "Native fsetxattr probe failed with errno \(err)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Extended attributes are not supported on the workspace file system (errno \(err))",
            sourceLocation: sourceLocation
        )
    }

    private func nativeGetXattr(
        fd: CInt,
        name: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data? {
        #if canImport(Darwin)
        let size = fgetxattr(fd, name, nil, 0, 0, 0)
        if size < 0, errno == ENOATTR { return nil }
        #else
        let size = fgetxattr(fd, name, nil, 0)
        if size < 0, errno == ENODATA { return nil }
        #endif
        try #require(size >= 0, "Native fgetxattr size failed with errno \(errno)", sourceLocation: sourceLocation)
        var data = Data(count: size)
        if size > 0 {
            let read = data.withUnsafeMutableBytes { ptr in
                #if canImport(Darwin)
                fgetxattr(fd, name, ptr.baseAddress, ptr.count, 0, 0)
                #else
                fgetxattr(fd, name, ptr.baseAddress, ptr.count)
                #endif
            }
            try #require(read == size, "Native fgetxattr read failed with errno \(errno)", sourceLocation: sourceLocation)
        }
        return data
    }


    @Test
    func `Pointer overloads set, query size, read, overwrite and remove attributes`() throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .readWrite)
        try requireXattrSupported(on: handle)

        let name = Self.attrName("ptr")
        let initial = Array("hello-world".utf8)
        try initial.withUnsafeBytes { ptr in
            try handle.setExtendedAttribute(named: name, value: ptr)
        }

        // Verify via independent native oracle.
        let oracleData = try handle.withUnsafeRawHandle { fd in
            try nativeGetXattr(fd: fd, name: name)
        }
        #expect(oracleData == Data(initial))

        // Size & read via pointer overload.
        let size = try handle.extendedAttributeSize(for: name)
        #expect(size == initial.count)

        var out = [UInt8](repeating: 0, count: size)
        let readCount = try out.withUnsafeMutableBytes { ptr in
            try handle.readExtendedAttribute(named: name, into: ptr)
        }
        #expect(readCount == initial.count)
        #expect(out == initial)

        // Overwrite with empty value (0 bytes is preserved on POSIX).
        try handle.setExtendedAttribute(named: name, value: UnsafeRawBufferPointer(start: nil, count: 0))
        #expect(try handle.extendedAttributeSize(for: name) == 0)

        let emptyRead = try handle.readExtendedAttribute(
            named: name,
            into: UnsafeMutableRawBufferPointer(start: nil, count: 0)
        )
        #expect(emptyRead == 0)

        // Remove and verify absence.
        try handle.removeExtendedAttribute(named: name)
        let missingError = #expect(throws: LowLevelError.self) {
            _ = try handle.extendedAttributeSize(for: name)
        }
        #expect(missingError?.kind == .extendedAttributeNotFound)
        #if canImport(Darwin)
        #expect(missingError?.systemCode == .attributeNotFound)
        #else
        #expect(missingError?.systemCode == .noDataAvailable)
        #endif

    }


    @Test
    func `Span overloads set, query size, read and remove attributes`() throws {

        let path = try workspace.makeFile(at: "file-span")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .readWrite)
        try requireXattrSupported(on: handle)

        let nameData = Data(Self.attrName("span").utf8)
        let payload = Data([0x00, 0x11, 0x22, 0xFF, 0x7F])

        try handle.setExtendedAttribute(named: nameData.bytes, value: payload.bytes)
        #expect(try handle.extendedAttributeSize(for: nameData.bytes) == payload.count)

        // inout MutableRawSpan overload
        var buf1 = Data(count: payload.count)
        var span1 = buf1.mutableBytes
        let read1 = try handle.readExtendedAttribute(named: nameData.bytes, into: &span1)
        #expect(read1 == payload.count)
        #expect(buf1 == payload)

        // consuming MutableRawSpan overload
        var buf2 = Data(count: payload.count)
        let read2 = try handle.readExtendedAttribute(named: nameData.bytes, into: buf2.mutableBytes)
        #expect(read2 == payload.count)
        #expect(buf2 == payload)

        // Empty value via RawSpan
        let emptyValue = Data()
        try handle.setExtendedAttribute(named: nameData.bytes, value: emptyValue.bytes)
        #expect(try handle.extendedAttributeSize(for: nameData.bytes) == 0)

        try handle.removeExtendedAttribute(named: nameData.bytes)
        let afterRemove = #expect(throws: LowLevelError.self) {
            let n = Data(Self.attrName("span").utf8)
            try handle.removeExtendedAttribute(named: n.bytes)
        }
        #expect(afterRemove?.kind == .extendedAttributeNotFound)

    }


    @Test
    func `Reading into a buffer that is too small reports insufficientBuffer`() throws {

        let path = try workspace.makeFile(at: "small-buf")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .readWrite)
        try requireXattrSupported(on: handle)

        let name = Self.attrName("large")
        let value = Array("0123456789".utf8)
        try value.withUnsafeBytes { ptr in
            try handle.setExtendedAttribute(named: name, value: ptr)
        }

        // Non-empty buffer smaller than value -> ERANGE mapped to .insufficientBuffer.
        let smallErr = #expect(throws: LowLevelError.self) {
            var small = [UInt8](repeating: 0, count: 4)
            _ = try small.withUnsafeMutableBytes { ptr in
                try handle.readExtendedAttribute(named: name, into: ptr)
            }
        }
        #expect(smallErr?.kind == .insufficientBuffer)
        #expect(smallErr?.systemCode == .resultTooLarge)

        // Empty buffer on a non-empty attribute -> .insufficientBuffer without fabricated systemCode
        // (both XNU and Linux treat size == 0 as a size query even with a non-null pointer).
        let emptyErr = #expect(throws: LowLevelError.self) {
            var empty = Data()
            let n = Data(Self.attrName("large").utf8)
            _ = try handle.readExtendedAttribute(named: n.bytes, into: empty.mutableBytes)
        }
        #expect(emptyErr?.kind == .insufficientBuffer)
        #expect(emptyErr?.systemCode == nil)

    }


    @Test
    func `Create and replace flags enforce existence preconditions`() throws {

        let path = try workspace.makeFile(at: "flags")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .readWrite)
        try requireXattrSupported(on: handle)

        let name = Self.attrName("flag-test")

        // Replace on missing attribute fails with extendedAttributeNotFound.
        let replaceMissing = #expect(throws: LowLevelError.self) {
            let v = Data("v1".utf8)
            let n = Data(Self.attrName("flag-test").utf8)
            #if canImport(Darwin)
            try handle.setExtendedAttribute(named: n.bytes, value: v.bytes, options: .replace)
            #else
            try handle.setExtendedAttribute(named: n.bytes, value: v.bytes, flags: .replace)
            #endif
        }
        #expect(replaceMissing?.kind == .extendedAttributeNotFound)

        // Create succeeds when absent.
        let v1 = Data("v1".utf8)
        let nData = Data(name.utf8)
        #if canImport(Darwin)
        try handle.setExtendedAttribute(named: nData.bytes, value: v1.bytes, options: .create)
        #else
        try handle.setExtendedAttribute(named: nData.bytes, value: v1.bytes, flags: .create)
        #endif

        // Create fails with alreadyExists when already present.
        let createExisting = #expect(throws: LowLevelError.self) {
            let v = Data("v2".utf8)
            let n = Data(Self.attrName("flag-test").utf8)
            #if canImport(Darwin)
            try handle.setExtendedAttribute(named: n.bytes, value: v.bytes, options: .create)
            #else
            try handle.setExtendedAttribute(named: n.bytes, value: v.bytes, flags: .create)
            #endif
        }
        #expect(createExisting?.kind == .alreadyExists)
        #expect(createExisting?.systemCode == .fileExists)

        // Replace succeeds when present.
        let v2 = Data("v2".utf8)
        #if canImport(Darwin)
        try handle.setExtendedAttribute(named: nData.bytes, value: v2.bytes, options: .replace)
        #else
        try handle.setExtendedAttribute(named: nData.bytes, value: v2.bytes, flags: .replace)
        #endif

        let oracle = try handle.withUnsafeRawHandle { fd in
            try nativeGetXattr(fd: fd, name: name)
        }
        #expect(oracle == v2)

    }


    @Test
    func `Listing via owning container and single-syscall buffer with View agree`() throws {

        let path = try workspace.makeFile(at: "list-file")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .readWrite)
        try requireXattrSupported(on: handle)

        let nameA = Self.attrName("alpha")
        let nameB = Self.attrName("beta")
        let val = Data("x".utf8)
        let nameAData = Data(nameA.utf8)
        let nameBData = Data(nameB.utf8)
        try handle.setExtendedAttribute(named: nameAData.bytes, value: val.bytes)
        try handle.setExtendedAttribute(named: nameBData.bytes, value: val.bytes)

        // Owning list
        let owned = try handle.listExtendedAttributes()
        let ownedNames = Set(owned.view.map { Self.bytesOf($0) })
        #expect(ownedNames.contains(Array(nameA.utf8)))
        #expect(ownedNames.contains(Array(nameB.utf8)))

        // Single-syscall size + read into buffer + View(rawBytes:)
        let listSize = try handle.extendedAttributeListSize()
        #expect(listSize == owned.byteCount)

        var rawBuf = Data(count: listSize)
        let written = try handle.listExtendedAttributes(into: rawBuf.mutableBytes)
        #expect(written == listSize)

        if let parsedView = PosixRawExtendedAttributeNameList.View(rawBytes: rawBuf.bytes) {
            let parsedNames = Set(parsedView.map { Self.bytesOf($0) })
            #expect(parsedNames == ownedNames)
        } else {
            Issue.record("Expected valid name-list bytes from flistxattr")
        }

        // Too-small list buffer reports insufficientBuffer.
        let smallListErr = #expect(throws: LowLevelError.self) {
            var tiny = Data(count: 1)
            _ = try handle.listExtendedAttributes(into: tiny.mutableBytes)
        }
        #expect(smallListErr?.kind == .insufficientBuffer)
        #expect(smallListErr?.systemCode == .resultTooLarge)

        // Empty list buffer when attributes exist also reports insufficientBuffer.
        let emptyListErr = #expect(throws: LowLevelError.self) {
            var empty = Data()
            _ = try handle.listExtendedAttributes(into: empty.mutableBytes)
        }
        #expect(emptyListErr?.kind == .insufficientBuffer)

        // Can feed a listed RawSpan name directly back into readExtendedAttribute.
        var roundTripped = false
        try owned.view.forEach { listedName throws(LowLevelError) in
            if Self.bytesOf(listedName) == Array(nameA.utf8) {
                var readBack = Data(count: 1)
                let count = try handle.readExtendedAttribute(named: listedName, into: readBack.mutableBytes)
                #expect(count == 1)
                #expect(readBack == val)
                roundTripped = true
            }
        }
        #expect(roundTripped)

    }


    @Test
    func `RawSpan name containing an embedded NUL byte fails with invalidInput`() throws {

        let path = try workspace.makeFile(at: "bad-name")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .readWrite)

        let sizeErr = #expect(throws: LowLevelError.self) {
            let bad = Data([0x75, 0x00, 0x61])
            _ = try handle.extendedAttributeSize(for: bad.bytes)
        }
        #expect(sizeErr?.kind == .invalidInput)
        #expect(sizeErr?.systemCode == nil)

        let setErr = #expect(throws: LowLevelError.self) {
            let bad = Data([0x75, 0x00, 0x61])
            let val = Data([1])
            try handle.setExtendedAttribute(named: bad.bytes, value: val.bytes)
        }
        #expect(setErr?.kind == .invalidInput)
        #expect(setErr?.systemCode == nil)

    }


    #if canImport(Darwin)
    @Test
    func `Darwin symlink opened with O_SYMLINK holds its own extended attributes`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: "target")

        let linkHandle = try UnsafeSystemHandle.posixOpen(at: link, access: .readOnly, flags: .symlink)
        let targetHandle = try UnsafeSystemHandle.posixOpen(at: target, access: .readOnly)

        let name = Self.attrName("link-only")
        let linkValue = Data("on-link".utf8)
        let nameData = Data(name.utf8)
        try linkHandle.setExtendedAttribute(named: nameData.bytes, value: linkValue.bytes)

        var readBuf = Data(count: linkValue.count)
        let count = try linkHandle.readExtendedAttribute(named: nameData.bytes, into: readBuf.mutableBytes)
        #expect(count == linkValue.count)
        #expect(readBuf == linkValue)

        let targetMissing = #expect(throws: LowLevelError.self) {
            _ = try targetHandle.extendedAttributeSize(for: name)
        }
        #expect(targetMissing?.kind == .extendedAttributeNotFound)

    }
    #endif


    #if os(Linux) || os(Android)
    @Test
    func `Linux O_PATH descriptor fails xattr operations with EBADF`() throws {

        let path = try workspace.makeFile(at: "opath-file")
        let handle = try UnsafeSystemHandle.posixOpen(at: path, access: .path)

        let error = #expect(throws: LowLevelError.self) {
            _ = try handle.listExtendedAttributes()
        }
        #expect(error?.kind == .invalidHandle)
        #expect(error?.systemCode == .badFileDescriptor)

    }
    #endif

}

#endif
