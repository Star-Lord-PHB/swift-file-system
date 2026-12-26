import Testing
import SwiftFileSystem



extension PlatformTypesAPITests {

    @Suite("Platform extended attribute name")
    struct PlatformExtendedAttributeNameTests {}

}



extension PlatformTypesAPITests.PlatformExtendedAttributeNameTests {

    @Test
    func `User and raw constructors match platform-native representation`() {

        let user = PlatformExtendedAttributeName.user("com.example.tag")

        #if os(Linux) || os(Android)
        let raw = PlatformExtendedAttributeName.raw("user.com.example.tag")
        let security = PlatformExtendedAttributeName.raw("security.selinux")

        #expect(user == raw)
        #expect(user.hashValue == raw.hashValue)
        #expect(user.rawName == "user.com.example.tag")
        #expect(user.userName == "com.example.tag")
        #expect(raw.userName == "com.example.tag")
        #expect(user.description == "user.com.example.tag")

        #expect(security.rawName == "security.selinux")
        #expect(security.userName == nil)
        #expect(user != security)
        #elseif os(FreeBSD)
        let rawUser = PlatformExtendedAttributeName.raw("com.example.tag", in: .user)
        let rawSystem = PlatformExtendedAttributeName.raw("com.example.tag", in: .system)

        #expect(user == rawUser)
        #expect(user.hashValue == rawUser.hashValue)
        #expect(user != rawSystem)
        #expect(user.freebsdNamespace == .user)
        #expect(rawSystem.freebsdNamespace == .system)
        #expect(user.rawName == "com.example.tag")
        #expect(user.userName == "com.example.tag")
        #expect(rawSystem.rawName == "com.example.tag")
        #expect(rawSystem.userName == nil)
        #expect(user.description == "user.com.example.tag")
        #expect(rawSystem.description == "system.com.example.tag")
        #else
        let raw = PlatformExtendedAttributeName.raw("com.example.tag")

        #expect(user == raw)
        #expect(user.hashValue == raw.hashValue)
        #expect(user.rawName == "com.example.tag")
        #expect(user.userName == "com.example.tag")
        #expect(user.description == "com.example.tag")
        #endif

    }


    @Test
    func `Case sensitivity follows platform identity rules`() {

        let lower = PlatformExtendedAttributeName.user("sfs.Tag")
        let upper = PlatformExtendedAttributeName.user("SFS.TAG")

        #if canImport(WinSDK)
        #expect(lower == upper)
        #expect(lower.hashValue == upper.hashValue)
        #expect(lower.rawName == "sfs.Tag")
        #expect(upper.rawName == "SFS.TAG")

        let dict = [upper: ByteBuffer([1, 2, 3])]
        #expect(dict[lower] == ByteBuffer([1, 2, 3]))
        #else
        #expect(lower != upper)

        let dict = [upper: ByteBuffer([1, 2, 3])]
        #expect(dict[lower] == nil)
        #expect(dict[upper] == ByteBuffer([1, 2, 3]))
        #endif

    }


    @Test
    func `Dictionary lookup works seamlessly between user and raw forms`() {

        let user = PlatformExtendedAttributeName.user("alpha")
        #if os(Linux) || os(Android)
        let equivalent = PlatformExtendedAttributeName.raw("user.alpha")
        #elseif os(FreeBSD)
        let equivalent = PlatformExtendedAttributeName.raw("alpha", in: .user)
        #else
        let equivalent = PlatformExtendedAttributeName.raw("alpha")
        #endif

        let dict = [equivalent: ByteBuffer([0xAA, 0xBB])]
        #expect(dict[user] == ByteBuffer([0xAA, 0xBB]))

    }


    @Test
    func `rawBytes exposes exact platform-native bytes`() {

        let user = PlatformExtendedAttributeName.user("sfs.bytes")
        let actual = user.rawBytes.withUnsafeBytes { Array($0) }

        #if os(Linux) || os(Android)
        #expect(actual == Array("user.sfs.bytes".utf8))
        #else
        #expect(actual == Array("sfs.bytes".utf8))
        #endif

    }

}
