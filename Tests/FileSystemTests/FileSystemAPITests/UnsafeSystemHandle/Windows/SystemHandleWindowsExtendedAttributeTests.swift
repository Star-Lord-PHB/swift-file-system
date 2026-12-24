#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.WindowsTests {

    @Suite("Extended attributes")
    struct WindowsExtendedAttributeTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.WindowsExtendedAttributeTests {

    private static func bytesOf(_ span: RawSpan) -> [UInt8] {
        span.withUnsafeBytes { Array($0) }
    }


    @Test
    func `Fresh file reports zero size and an empty list`() throws {

        let path = try workspace.makeFile(at: "empty-ea")
        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: [.readExtendedAttrs],
            creation: .openExisting
        )

        #expect(try handle.extendedAttributesSize() == 0)
        let list = try handle.extendedAttributes()
        #expect(list.isEmpty == true)
        #expect(list.byteCount == 0)

    }


    @Test
    func `Set, query, update, delete and preserve flags via WindowsRawExtendedAttributeList`() throws {

        let path = try workspace.makeFile(at: "ea-roundtrip")
        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: [.readExtendedAttrs, .writeExtendedAttrs],
            creation: .openExisting
        )

        // Setting an empty list is a no-op.
        let empty = WindowsRawExtendedAttributeList()
        try handle.setExtendedAttributes(empty)
        #expect(try handle.extendedAttributesSize() == 0)

        // Write two entries (one with FILE_NEED_EA).
        var toWrite = WindowsRawExtendedAttributeList()
        let alphaName = Data("alpha".utf8)
        let alphaVal = Data("first".utf8)
        let betaName = Data("beta".utf8)
        let betaVal = Data([0x01, 0x02, 0x03])
        try toWrite.append(name: alphaName.bytes, value: alphaVal.bytes, flags: [.needEA])
        try toWrite.append(name: betaName.bytes, value: betaVal.bytes)
        try handle.setExtendedAttributes(toWrite)

        // Verify with independent ntdll oracle (NTFS uppercases EA names).
        let oracle = try Support.captureWindowsExtendedAttributes(at: path)
        #expect(oracle == ["ALPHA": alphaVal, "BETA": betaVal])

        // Read back through UnsafeSystemHandle.
        let reportedSize = try handle.extendedAttributesSize()
        #expect(reportedSize > 0)

        let readBack = try handle.extendedAttributes()
        #expect(readBack.isEmpty == false)
        let decodedEntries = readBack.map { entry in
            (
                String(decoding: Self.bytesOf(entry.name), as: UTF8.self),
                (flags: entry.flags, value: Data(Self.bytesOf(entry.value)))
            )
        }
        let decoded = Dictionary(uniqueKeysWithValues: decodedEntries)
        #expect(decoded.count == 2)
        #expect(decoded["ALPHA"]?.flags == .needEA)
        #expect(decoded["ALPHA"]?.value == alphaVal)
        #expect(decoded["BETA"]?.flags == WindowsExtendedAttributeFlags())
        #expect(decoded["BETA"]?.value == betaVal)

        // Delete ALPHA via empty value while leaving BETA untouched.
        var update = WindowsRawExtendedAttributeList()
        try update.appendDeletion(for: "alpha")
        try handle.setExtendedAttributes(update.view)

        let oracleAfterDelete = try Support.captureWindowsExtendedAttributes(at: path)
        #expect(oracleAfterDelete == ["BETA": betaVal])

        let readAfterDelete = try handle.extendedAttributes()
        #expect(readAfterDelete.map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) } == ["BETA"])

    }


    @Test
    func `Access checks require FILE_READ_EA for reading and FILE_WRITE_EA for writing`() throws {

        let path = try workspace.makeFile(at: "ea-access")
        try Support.writeWindowsExtendedAttributes(["SEED": Data("ok".utf8)], at: path)

        // Handle without FILE_READ_EA can still query size, but cannot read entries.
        let writeOnlyEA = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: [.writeExtendedAttrs],
            creation: .openExisting
        )
        #expect(try writeOnlyEA.extendedAttributesSize() > 0)
        let readDenied = #expect(throws: LowLevelError.self) {
            _ = try writeOnlyEA.extendedAttributes()
        }
        #expect(readDenied?.kind == .permissionDenied)

        // Handle without FILE_WRITE_EA cannot write entries.
        let readOnlyEA = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: [.readExtendedAttrs],
            creation: .openExisting
        )
        let writeDenied = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            let n = Data("NEW".utf8)
            let v = Data("v".utf8)
            try list.append(name: n.bytes, value: v.bytes)
            try readOnlyEA.setExtendedAttributes(list)
        }
        #expect(writeDenied?.kind == .permissionDenied)

    }


    @Test
    func `Handle opened with openReparsePoint reads and writes the symlink's own EAs`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: "target")

        let linkHandle = try UnsafeSystemHandle.win32CreateFile(
            at: link,
            access: [.readExtendedAttrs, .writeExtendedAttrs],
            creation: .openExisting,
            flags: [.backupSemantics, .openReparsePoint]
        )

        var list = WindowsRawExtendedAttributeList()
        let n = Data("LINK_ONLY".utf8)
        let v = Data("val".utf8)
        try list.append(name: n.bytes, value: v.bytes)
        try linkHandle.setExtendedAttributes(list)

        #expect(try Support.captureWindowsExtendedAttributes(at: link) == ["LINK_ONLY": v])
        #expect(try Support.captureWindowsExtendedAttributes(at: target).isEmpty)

    }


    @Test
    func `Anonymous pipe rejects setting extended attributes with unsupported`() throws {

        let handles = try UnsafeSystemHandle.pipe()

        // NPFS reports 0 for FileEaInformation, and rejects NtSetEaFile with STATUS_INVALID_DEVICE_REQUEST
        // (ERROR_INVALID_FUNCTION), which the EA boundary classifies as `.unsupported`.
        let setError = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            let n = Data("PIPE_EA".utf8)
            let v = Data("v".utf8)
            try list.append(name: n.bytes, value: v.bytes)
            try handles.writeHandle.setExtendedAttributes(list)
        }
        #expect(setError?.kind == .unsupported)

    }

}

#endif
