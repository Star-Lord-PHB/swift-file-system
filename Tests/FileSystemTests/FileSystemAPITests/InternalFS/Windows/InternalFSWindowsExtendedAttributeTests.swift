#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension InternalFSAPITests {

    @Suite("Windows extended attributes")
    struct WindowsExtendedAttributeTests {

        typealias Support = InternalFSAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension InternalFSAPITests.WindowsExtendedAttributeTests {

    private static func bytesOf(_ span: RawSpan) -> [UInt8] {
        span.withUnsafeBytes { Array($0) }
    }

    private func denyAccess(
        _ right: WindowsAccessMask,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let entries = [
            WindowsExplicitAccess(
                permission: right,
                accessMode: .denyAccess,
                trustee: .everyone
            ),
            WindowsExplicitAccess(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ]
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(
            right,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    @Test(arguments: [false, true])
    func `Regular file and directory set, query size, read, update, delete, and preserve flags`(isDirectory: Bool) throws {

        let path = isDirectory
            ? try workspace.makeDirectory(at: "ea-dir")
            : try workspace.makeFile(at: "ea-file")

        #expect(try InternalFS.getExtendedAttributesSize(forItemAt: path, followSymlink: true) == 0)
        #expect(try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: true).isEmpty)

        // Setting an empty list is a no-op.
        let empty = WindowsRawExtendedAttributeList()
        try InternalFS.setExtendedAttributes(forItemAt: path, with: empty, followSymlink: true)
        #expect(try InternalFS.getExtendedAttributesSize(forItemAt: path, followSymlink: true) == 0)

        var toWrite = WindowsRawExtendedAttributeList()
        let alphaName = Data("alpha".utf8)
        let alphaVal = Data("first".utf8)
        let betaName = Data("beta".utf8)
        let betaVal = Data([0x01, 0x02, 0x03])
        try toWrite.append(name: alphaName.bytes, value: alphaVal.bytes, flags: [.needEA])
        try toWrite.append(name: betaName.bytes, value: betaVal.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: path, with: toWrite, followSymlink: true)

        #expect(try Support.captureWindowsExtendedAttributes(at: path) == ["ALPHA": alphaVal, "BETA": betaVal])
        #expect(try InternalFS.getExtendedAttributesSize(forItemAt: path, followSymlink: true) > 0)

        let readBack = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: true)
        let decoded = Dictionary(uniqueKeysWithValues: readBack.map { entry in
            (
                String(decoding: Self.bytesOf(entry.name), as: UTF8.self),
                (flags: entry.flags, value: Data(Self.bytesOf(entry.value)))
            )
        })
        #expect(decoded.count == 2)
        #expect(decoded["ALPHA"]?.flags == .needEA)
        #expect(decoded["ALPHA"]?.value == alphaVal)
        #expect(decoded["BETA"]?.flags == WindowsExtendedAttributeFlags())
        #expect(decoded["BETA"]?.value == betaVal)

        // Delete ALPHA through the View overload while keeping BETA untouched.
        var update = WindowsRawExtendedAttributeList()
        try update.appendDeletion(for: "alpha")
        try InternalFS.setExtendedAttributes(forItemAt: path, with: update.view, followSymlink: true)

        #expect(try Support.captureWindowsExtendedAttributes(at: path) == ["BETA": betaVal])
        let afterDelete = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: true)
        #expect(afterDelete.map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) } == ["BETA"])

    }


    @Test(arguments: [false, true])
    func `Symlink followSymlink targets either the link itself or its destination`(isDirectory: Bool) throws {

        let target = isDirectory
            ? try workspace.makeDirectory(at: "target-dir")
            : try workspace.makeFile(at: "target-file")
        let link = try workspace.makeSymlink(at: "link", pointingTo: isDirectory ? "target-dir" : "target-file")

        let targetVal = Data("target-value".utf8)
        let linkVal = Data("link-value".utf8)

        // Write via link with followSymlink: true -> stored on target.
        var targetList = WindowsRawExtendedAttributeList()
        try targetList.append(name: Data("TARGET_EA".utf8).bytes, value: targetVal.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: link, with: targetList, followSymlink: true)

        #expect(try Support.captureWindowsExtendedAttributes(at: target) == ["TARGET_EA": targetVal])
        #expect(try Support.captureWindowsExtendedAttributes(at: link).isEmpty)

        // Write via link with followSymlink: false -> stored on link itself.
        var linkList = WindowsRawExtendedAttributeList()
        try linkList.append(name: Data("LINK_EA".utf8).bytes, value: linkVal.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: link, with: linkList, followSymlink: false)

        #expect(try Support.captureWindowsExtendedAttributes(at: link) == ["LINK_EA": linkVal])
        #expect(try Support.captureWindowsExtendedAttributes(at: target) == ["TARGET_EA": targetVal])

        let followedNames = try InternalFS.getExtendedAttributes(forItemAt: link, followSymlink: true)
            .map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) }
        let unfollowedNames = try InternalFS.getExtendedAttributes(forItemAt: link, followSymlink: false)
            .map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) }
        #expect(followedNames == ["TARGET_EA"])
        #expect(unfollowedNames == ["LINK_EA"])

    }


    @Test
    func `Dangling symlink fails when followed and accesses link EAs when not followed`() throws {

        let dangling = try workspace.makeSymlink(at: "dangling", pointingTo: "missing")

        let followErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributesSize(forItemAt: dangling, followSymlink: true)
        }
        #expect(followErr?.kind == .notFound)

        var list = WindowsRawExtendedAttributeList()
        let val = Data("dangling-val".utf8)
        try list.append(name: Data("DANGLING_EA".utf8).bytes, value: val.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: dangling, with: list, followSymlink: false)

        #expect(try InternalFS.getExtendedAttributesSize(forItemAt: dangling, followSymlink: false) > 0)
        #expect(try Support.captureWindowsExtendedAttributes(at: dangling) == ["DANGLING_EA": val])

    }


    @Test
    func `Junction followSymlink targets either the junction itself or its target directory`() throws {

        let targetDir = try workspace.makeDirectory(at: "junction-target")
        let junction = try workspace.makeJunction(at: "junction", pointingTo: targetDir)

        let targetVal = Data("target-dir-ea".utf8)
        let junctionVal = Data("junction-own-ea".utf8)

        var targetList = WindowsRawExtendedAttributeList()
        try targetList.append(name: Data("DIR_EA".utf8).bytes, value: targetVal.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: junction, with: targetList, followSymlink: true)

        var junctionList = WindowsRawExtendedAttributeList()
        try junctionList.append(name: Data("JUNC_EA".utf8).bytes, value: junctionVal.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: junction, with: junctionList, followSymlink: false)

        #expect(try Support.captureWindowsExtendedAttributes(at: targetDir) == ["DIR_EA": targetVal])
        #expect(try Support.captureWindowsExtendedAttributes(at: junction) == ["JUNC_EA": junctionVal])

        let followed = try InternalFS.getExtendedAttributes(forItemAt: junction, followSymlink: true)
            .map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) }
        let unfollowed = try InternalFS.getExtendedAttributes(forItemAt: junction, followSymlink: false)
            .map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) }
        #expect(followed == ["DIR_EA"])
        #expect(unfollowed == ["JUNC_EA"])

    }


    @Test
    func `Missing path fails with notFound while writing an empty list is a no-op`() throws {

        let missing = workspace.path("does-not-exist")

        // Empty list returns before opening the handle.
        let empty = WindowsRawExtendedAttributeList()
        try InternalFS.setExtendedAttributes(forItemAt: missing, with: empty, followSymlink: true)
        try InternalFS.setExtendedAttributes(forItemAt: missing, with: empty.view, followSymlink: false)

        for follow in [true, false] {
            let sizeErr = #expect(throws: LowLevelError.self) {
                _ = try InternalFS.getExtendedAttributesSize(forItemAt: missing, followSymlink: follow)
            }
            #expect(sizeErr?.kind == .notFound)

            let readErr = #expect(throws: LowLevelError.self) {
                _ = try InternalFS.getExtendedAttributes(forItemAt: missing, followSymlink: follow)
            }
            #expect(readErr?.kind == .notFound)

            let writeErr = #expect(throws: LowLevelError.self) {
                var nonEmpty = WindowsRawExtendedAttributeList()
                try nonEmpty.append(name: Data("A".utf8).bytes, value: Data("1".utf8).bytes)
                try InternalFS.setExtendedAttributes(forItemAt: missing, with: nonEmpty, followSymlink: follow)
            }
            #expect(writeErr?.kind == .notFound)
        }

    }


    @Test
    func `Denying FILE_READ_EA blocks reads while size query still succeeds`() throws {

        let path = try workspace.makeFile(at: "deny-read-ea")
        try Support.writeWindowsExtendedAttributes(["SEED": Data("ok".utf8)], at: path)
        try denyAccess(.readExtendedAttrs, at: path)

        // Size query opens with .minimal access (no FILE_READ_EA needed).
        #expect(try InternalFS.getExtendedAttributesSize(forItemAt: path, followSymlink: false) > 0)

        let readErr = #expect(throws: LowLevelError.self) {
            _ = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: false)
        }
        #expect(readErr?.kind == .permissionDenied)

    }


    @Test
    func `Denying FILE_WRITE_EA blocks writes while size query and reads still succeed`() throws {

        let path = try workspace.makeFile(at: "deny-write-ea")
        try Support.writeWindowsExtendedAttributes(["SEED": Data("ok".utf8)], at: path)
        try denyAccess(.writeExtendedAttrs, at: path)

        #expect(try InternalFS.getExtendedAttributesSize(forItemAt: path, followSymlink: false) > 0)
        #expect(try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: false).isEmpty == false)

        let writeErr = #expect(throws: LowLevelError.self) {
            var list = WindowsRawExtendedAttributeList()
            try list.append(name: Data("NEW".utf8).bytes, value: Data("v".utf8).bytes)
            try InternalFS.setExtendedAttributes(forItemAt: path, with: list, followSymlink: false)
        }
        #expect(writeErr?.kind == .permissionDenied)

    }


    @Test
    func `Non-Unicode path name targets the exact UTF-16 path rather than a U+FFFD sibling`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)

        let seed = try workspace.makeFile(at: "seed")
        let rawName = Support.nonUnicodeName("ea-file")
        let siblingName = Support.nameAfterLossyStringConversion(of: rawName)
        let targetPath = try workspace.renameNatively(seed, to: rawName)
        defer {
            _ = targetPath.withPlatformString { DeleteFileW($0) }
        }
        let siblingPath = try workspace.makeFile(at: FilePath(root: nil, [siblingName]))

        var list = WindowsRawExtendedAttributeList()
        let val = Data("exact-utf16".utf8)
        try list.append(name: Data("RAW_PATH".utf8).bytes, value: val.bytes)
        try InternalFS.setExtendedAttributes(forItemAt: targetPath, with: list, followSymlink: false)

        #expect(try Support.captureWindowsExtendedAttributes(at: targetPath) == ["RAW_PATH": val])
        #expect(try Support.captureWindowsExtendedAttributes(at: siblingPath).isEmpty)

        let readBack = try InternalFS.getExtendedAttributes(forItemAt: targetPath, followSymlink: false)
        #expect(readBack.map { String(decoding: Self.bytesOf($0.name), as: UTF8.self) } == ["RAW_PATH"])

    }

}

#endif
