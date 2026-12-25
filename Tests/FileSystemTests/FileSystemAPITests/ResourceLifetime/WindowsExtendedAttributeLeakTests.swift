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

}

#endif
