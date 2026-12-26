import Foundation
import Testing
import SwiftFileSystem



extension FileHandleAPITests.MetadataTests {

    @Suite("Extended attributes")
    struct HandleExtendedAttributeTests {

        typealias Support = FileHandleAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileHandleAPITests.MetadataTests.HandleExtendedAttributeTests {

    private static var alphaName: PlatformExtendedAttributeName { .user("sfs.handle.alpha") }
    private static var betaName: PlatformExtendedAttributeName { .user("sfs.handle.beta") }
    private static var missingName: PlatformExtendedAttributeName { .user("sfs.handle.missing") }


    #if os(OpenBSD)

    @Test
    func `All handle extended attribute operations report unsupported on OpenBSD`() throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try ReadFileHandle(forFileAt: path)

        let getErr = #expect(throws: PlatformError.self) {
            _ = try handle.extendedAttribute(named: Self.alphaName)
        }
        #expect(getErr?.kind == .unsupported)

        var withBodyCalled = false
        let withErr = #expect(throws: PlatformError.self) {
            try handle.withExtendedAttribute(named: Self.alphaName) { _ in
                withBodyCalled = true
            }
        }
        #expect(withErr?.kind == .unsupported)
        #expect(!withBodyCalled)

        let setErr = #expect(throws: PlatformError.self) {
            try handle.setExtendedAttribute(named: Self.alphaName, value: ByteBuffer([1]))
        }
        #expect(setErr?.kind == .unsupported)

        let removeErr = #expect(throws: PlatformError.self) {
            try handle.removeExtendedAttribute(named: Self.alphaName)
        }
        #expect(removeErr?.kind == .unsupported)

        let listErr = #expect(throws: PlatformError.self) {
            _ = try handle.extendedAttributeNames()
        }
        #expect(listErr?.kind == .unsupported)

        let allErr = #expect(throws: PlatformError.self) {
            _ = try handle.extendedAttributes()
        }
        #expect(allErr?.kind == .unsupported)

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try handle.extendedAttributes(named: [])
        }
        #expect(batchErr?.kind == .unsupported)

        try handle.close()

    }

    #else

    @Test
    func `ReadFileHandle supports full extended attribute CRUD, listing, and batch reads`() throws {

        let path = try workspace.makeFile(at: "read-handle-ea", contents: "content")
        try Support.requireExtendedAttributesAvailable(at: path)

        // ReadFileHandle lacks FILE_WRITE_EA on Windows, exercising on-demand reopen.
        let handle = try ReadFileHandle(forFileAt: path)

        #expect(try handle.extendedAttribute(named: Self.alphaName) == nil)
        #expect(try handle.extendedAttributes(named: []).isEmpty)

        let alphaValue = ByteBuffer(Array("from-read-handle".utf8))
        let betaRaw = Data([0xDE, 0xAD, 0xBE, 0xEF])
        try handle.setExtendedAttribute(named: Self.alphaName, value: alphaValue)
        try handle.setExtendedAttribute(named: Self.betaName, value: betaRaw.bytes)

        #expect(try handle.extendedAttribute(named: Self.alphaName) == alphaValue)
        #expect(try handle.extendedAttribute(named: Self.betaName) == ByteBuffer(betaRaw))
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: Self.alphaName) == alphaValue)

        let names = try handle.extendedAttributeNames(scope: .user)
        #expect(names.contains(Self.alphaName))
        #expect(names.contains(Self.betaName))

        let all = try handle.extendedAttributes(scope: .user)
        #expect(all[Self.alphaName] == alphaValue)
        #expect(all[Self.betaName] == ByteBuffer(betaRaw))

        let batch = try handle.extendedAttributes(named: [Self.betaName, Self.missingName, Self.betaName])
        #expect(batch == [Self.betaName: ByteBuffer(betaRaw)])

        try handle.removeExtendedAttribute(named: Self.alphaName)
        #expect(try handle.extendedAttribute(named: Self.alphaName) == nil)

        // Idempotent remove on absent attribute.
        try handle.removeExtendedAttribute(named: Self.alphaName)
        try handle.removeExtendedAttribute(named: Self.missingName)

        try handle.close()

    }


    @Test
    func `DirectoryHandle and sequential reader share the extended attribute extension`() throws {

        let dirPath = try workspace.makeDirectory(at: "ea-dir-handle")
        try Support.requireExtendedAttributesAvailable(at: dirPath)

        let dirHandle = try DirectoryHandle(forDirAt: dirPath)
        let dirValue = ByteBuffer(Array("dir-attr".utf8))
        try dirHandle.setExtendedAttribute(named: Self.alphaName, value: dirValue)
        #expect(try dirHandle.extendedAttribute(named: Self.alphaName) == dirValue)
        #expect(try dirHandle.extendedAttributeNames().contains(Self.alphaName))
        try dirHandle.removeExtendedAttribute(named: Self.alphaName)
        #expect(try dirHandle.extendedAttribute(named: Self.alphaName) == nil)
        try dirHandle.close()

        let filePath = try workspace.makeFile(at: "seq-view-ea")
        let readHandle = try ReadFileHandle(forFileAt: filePath)
        let reader = readHandle.sequentialReader()
        let fileValue = ByteBuffer(Array("view-attr".utf8))
        try reader.setExtendedAttribute(named: Self.betaName, value: fileValue)
        #expect(try reader.extendedAttribute(named: Self.betaName) == fileValue)
        #expect(try reader.extendedAttributes(named: [Self.betaName]) == [Self.betaName: fileValue])
        try reader.removeExtendedAttribute(named: Self.betaName)
        #expect(try reader.extendedAttribute(named: Self.betaName) == nil)

    }


    @Test
    func `Handle empty value and invalid name rules match path API`() throws {

        let path = try workspace.makeFile(at: "handle-edge")
        try Support.requireExtendedAttributesAvailable(at: path)

        let handle = try ReadWriteFileHandle(forFileAt: path)

        #if canImport(WinSDK)
        let emptyErr = #expect(throws: PlatformError.self) {
            try handle.setExtendedAttribute(named: Self.alphaName, value: ByteBuffer())
        }
        #expect(emptyErr?.kind == .unsupported)
        #expect(emptyErr?.systemCode == nil)
        #else
        try handle.setExtendedAttribute(named: Self.alphaName, value: ByteBuffer())
        #expect(try handle.extendedAttribute(named: Self.alphaName) == ByteBuffer())
        #endif

        let invalid = PlatformExtendedAttributeName.user("bad\0name")
        let getErr = #expect(throws: PlatformError.self) {
            _ = try handle.extendedAttribute(named: invalid)
        }
        #expect(getErr?.kind == .invalidInput)

        let setErr = #expect(throws: PlatformError.self) {
            try handle.setExtendedAttribute(named: invalid, value: ByteBuffer([1]))
        }
        #expect(setErr?.kind == .invalidInput)

        let removeErr = #expect(throws: PlatformError.self) {
            try handle.removeExtendedAttribute(named: invalid)
        }
        #expect(removeErr?.kind == .invalidInput)

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try handle.extendedAttributes(named: [invalid])
        }
        #expect(batchErr?.kind == .invalidInput)

        try handle.close()

    }


    @Test
    func `withExtendedAttribute reads small, large, empty, and missing values across handles and propagates errors`() throws {

        struct ClosureError: Error, Equatable {
            let code: Int
        }
        struct NonCopyableBytes: ~Copyable {
            let bytes: [UInt8]
        }

        let path = try workspace.makeFile(at: "handle-with-ea")
        try Support.requireExtendedAttributesAvailable(at: path)

        let handle = try ReadFileHandle(forFileAt: path)

        // Missing attribute invokes closure with `nil`.
        let absent = try handle.withExtendedAttribute(named: Self.alphaName) { span in
            span == nil
        }
        #expect(absent)

        // Small value (stack fast path) returning a ~Copyable type.
        let smallBytes = Array("handle-small".utf8)
        try handle.setExtendedAttribute(named: Self.alphaName, value: ByteBuffer(smallBytes))
        let smallResult = try handle.withExtendedAttribute(named: Self.alphaName) { span in
            guard let span else { return NonCopyableBytes(bytes: []) }
            return NonCopyableBytes(bytes: span.withUnsafeBytes { Array($0) })
        }
        #expect(smallResult.bytes == smallBytes)

        // Large value exceeding the initial stack buffer exercises resize/retry.
        let largeBytes = (0 ..< 2048).map { UInt8(($0 * 7) & 0xFF) }
        try handle.setExtendedAttribute(named: Self.alphaName, value: ByteBuffer(largeBytes))
        let largeRead = try handle.withExtendedAttribute(named: Self.alphaName) { span in
            span?.withUnsafeBytes { Array($0) }
        }
        #expect(largeRead == largeBytes)

        #if !canImport(WinSDK)
        try handle.setExtendedAttribute(named: Self.alphaName, value: ByteBuffer())
        let emptyLen = try handle.withExtendedAttribute(named: Self.alphaName) { span in
            span?.byteCount
        }
        #expect(emptyLen == 0)
        #endif

        // Invalid name fails with PlatformError without invoking closure.
        var bodyCalled = false
        let invalidErr = #expect(throws: PlatformError.self) {
            try handle.withExtendedAttribute(named: .user("bad\0name")) { _ in
                bodyCalled = true
            }
        }
        #expect(invalidErr?.kind == .invalidInput)
        #expect(!bodyCalled)

        // Closure errors (both custom and LowLevelError) propagate unchanged.
        let customErr = #expect(throws: ClosureError.self) {
            try handle.withExtendedAttribute(named: Self.alphaName) { _ in
                throw ClosureError(code: 99)
            }
        }
        #expect(customErr == ClosureError(code: 99))

        let lowLevelErr = #expect(throws: LowLevelError.self) {
            try handle.withExtendedAttribute(named: Self.missingName) { _ in
                throw LowLevelError(kind: .invalidInput)
            }
        }
        #expect(lowLevelErr?.kind == .invalidInput)

        // DirectoryHandle and sequentialReader share the same extension.
        let dirPath = try workspace.makeDirectory(at: "handle-with-ea-dir")
        let dirHandle = try DirectoryHandle(forDirAt: dirPath)
        let dirBytes = Array("dir-span".utf8)
        try dirHandle.setExtendedAttribute(named: Self.betaName, value: ByteBuffer(dirBytes))
        let dirRead = try dirHandle.withExtendedAttribute(named: Self.betaName) { span in
            span?.withUnsafeBytes { Array($0) }
        }
        #expect(dirRead == dirBytes)
        try dirHandle.close()

        let reader = handle.sequentialReader()
        let readerPresent = try reader.withExtendedAttribute(named: Self.alphaName) { $0 != nil }
        #expect(readerPresent)

    }

    #endif

}
