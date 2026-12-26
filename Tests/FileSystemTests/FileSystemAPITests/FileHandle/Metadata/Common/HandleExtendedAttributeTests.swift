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

    #endif

}
