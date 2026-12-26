#if os(Linux) || os(Android)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    @Suite("Linux extended attributes")
    struct LinuxExtendedAttributeTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.LinuxExtendedAttributeTests {

    @Test
    func `User scope filters out non-user namespaces while all scope includes them`() throws {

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
    func `Non-UTF-8 extended attribute name round-trips losslessly through list, read, and remove`() throws {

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

}

#endif
