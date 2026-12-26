#if canImport(WinSDK)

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
    func `High-level path and handle extended attribute operations do not leak resources`() throws {

        struct ClosureError: Error {}

        let file = try workspace.makeFile(at: "hl-file.txt", contents: "contents")
        let link = try workspace.makeSymlink(at: "hl-link", pointingTo: "hl-file.txt")
        let missing = workspace.path("hl-missing.txt")
        let fileSystem = FileSystem()
        let attr = PlatformExtendedAttributeName.user("SFS.LEAK")
        let value = ByteBuffer(Array("ok".utf8))
        let largeValue = ByteBuffer(repeating: 0x5A, count: 1024)

        try LeakChecker.expectNoLeak {
            try fileSystem.setExtendedAttribute(forItemAt: file, name: attr, value: value)
            _ = try fileSystem.extendedAttribute(ofItemAt: file, name: attr)
            _ = try fileSystem.withExtendedAttribute(ofItemAt: file, name: attr) { $0?.byteCount }
            _ = try? fileSystem.withExtendedAttribute(ofItemAt: file, name: attr) { _ in throw ClosureError() }
            try fileSystem.setExtendedAttribute(forItemAt: file, name: attr, value: largeValue)
            _ = try fileSystem.withExtendedAttribute(ofItemAt: file, name: attr) { $0?.byteCount }
            _ = try fileSystem.extendedAttributeNames(ofItemAt: file)
            _ = try fileSystem.extendedAttributes(ofItemAt: file)
            _ = try fileSystem.extendedAttributes(ofItemAt: file, names: [attr])
            try fileSystem.removeExtendedAttribute(forItemAt: file, name: attr)
            _ = try fileSystem.withExtendedAttribute(ofItemAt: file, name: attr) { $0 == nil }

            try fileSystem.setExtendedAttribute(forItemAt: link, name: attr, value: value, followSymlink: false)
            _ = try fileSystem.extendedAttribute(ofItemAt: link, name: attr, followSymlink: false)
            _ = try fileSystem.withExtendedAttribute(ofItemAt: link, name: attr, followSymlink: false) { $0?.byteCount }
            try fileSystem.removeExtendedAttribute(forItemAt: link, name: attr, followSymlink: false)

            _ = try? fileSystem.extendedAttribute(ofItemAt: missing, name: attr)
            _ = try? fileSystem.withExtendedAttribute(ofItemAt: missing, name: attr) { $0 == nil }
            try? fileSystem.setExtendedAttribute(forItemAt: missing, name: attr, value: value)
            try? fileSystem.removeExtendedAttribute(forItemAt: missing, name: attr)

            // ReadFileHandle triggers on-demand reopen for writeExtendedAttrs on Windows.
            let handle = try ReadFileHandle(forFileAt: file)
            try handle.setExtendedAttribute(named: attr, value: value)
            _ = try handle.extendedAttribute(named: attr)
            _ = try handle.withExtendedAttribute(named: attr) { $0?.byteCount }
            _ = try? handle.withExtendedAttribute(named: attr) { _ in throw ClosureError() }
            try handle.setExtendedAttribute(named: attr, value: largeValue)
            _ = try handle.withExtendedAttribute(named: attr) { $0?.byteCount }
            _ = try handle.extendedAttributeNames()
            _ = try handle.extendedAttributes()
            _ = try handle.extendedAttributes(named: [attr])
            try handle.removeExtendedAttribute(named: attr)
            try handle.close()
        }

    }

}

#endif
