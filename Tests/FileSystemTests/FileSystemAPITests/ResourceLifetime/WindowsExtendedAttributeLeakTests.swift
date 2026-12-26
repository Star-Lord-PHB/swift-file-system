#if canImport(WinSDK)

import Foundation
import SystemPackage
import Testing
import SwiftFileSystem



extension ResourceLifetimeTests {

    @Suite("Windows extended attributes")
    struct WindowsExtendedAttributeLeakTests {

        typealias Support = ResourceLifetimeTests.Support

        typealias LeakChecker = ResourceLifetimeTests.LeakChecker

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension ResourceLifetimeTests.WindowsExtendedAttributeLeakTests {

    @Test
    func `Path-based extended attribute queries and writes do not leak resources`() throws {

        let file = try workspace.makeFile(at: "file.txt", contents: "contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: "file.txt")
        let missing = workspace.path("missing.txt")

        try LeakChecker.expectNoLeak {
            var list = WindowsRawExtendedAttributeList()
            try list.append(name: Data("LEAK_TEST".utf8).bytes, value: Data("ok".utf8).bytes)

            try InternalFS.setExtendedAttributes(forItemAt: file, with: list, followSymlink: true)
            _ = try InternalFS.getExtendedAttributesSize(forItemAt: file, followSymlink: true)
            _ = try InternalFS.getExtendedAttributes(forItemAt: file, followSymlink: true)

            try InternalFS.setExtendedAttributes(forItemAt: link, with: list, followSymlink: false)
            _ = try InternalFS.getExtendedAttributesSize(forItemAt: link, followSymlink: false)
            _ = try InternalFS.getExtendedAttributes(forItemAt: link, followSymlink: false)

            _ = try? InternalFS.getExtendedAttributesSize(forItemAt: missing, followSymlink: true)
            _ = try? InternalFS.getExtendedAttributes(forItemAt: missing, followSymlink: true)
            try? InternalFS.setExtendedAttributes(forItemAt: missing, with: list, followSymlink: true)
        }

    }


    @Test
    func `High-level path and handle extended attribute operations do not leak resources`() throws {

        let file = try workspace.makeFile(at: "hl-file.txt", contents: "contents")
        let link = try workspace.makeSymlink(at: "hl-link", pointingTo: "hl-file.txt")
        let missing = workspace.path("hl-missing.txt")
        let fileSystem = FileSystem()
        let attr = PlatformExtendedAttributeName.user("SFS.LEAK")
        let value = ByteBuffer(Array("ok".utf8))

        try LeakChecker.expectNoLeak {
            try fileSystem.setExtendedAttribute(forItemAt: file, name: attr, value: value)
            _ = try fileSystem.extendedAttribute(ofItemAt: file, name: attr)
            _ = try fileSystem.extendedAttributeNames(ofItemAt: file)
            _ = try fileSystem.extendedAttributes(ofItemAt: file)
            _ = try fileSystem.extendedAttributes(ofItemAt: file, names: [attr])
            try fileSystem.removeExtendedAttribute(forItemAt: file, name: attr)

            try fileSystem.setExtendedAttribute(forItemAt: link, name: attr, value: value, followSymlink: false)
            _ = try fileSystem.extendedAttribute(ofItemAt: link, name: attr, followSymlink: false)
            try fileSystem.removeExtendedAttribute(forItemAt: link, name: attr, followSymlink: false)

            _ = try? fileSystem.extendedAttribute(ofItemAt: missing, name: attr)
            try? fileSystem.setExtendedAttribute(forItemAt: missing, name: attr, value: value)
            try? fileSystem.removeExtendedAttribute(forItemAt: missing, name: attr)

            // ReadFileHandle triggers on-demand reopen for writeExtendedAttrs on Windows.
            let handle = try ReadFileHandle(forFileAt: file)
            try handle.setExtendedAttribute(named: attr, value: value)
            _ = try handle.extendedAttribute(named: attr)
            _ = try handle.extendedAttributeNames()
            _ = try handle.extendedAttributes()
            _ = try handle.extendedAttributes(named: [attr])
            try handle.removeExtendedAttribute(named: attr)
            try handle.close()
        }

    }

}

#endif
