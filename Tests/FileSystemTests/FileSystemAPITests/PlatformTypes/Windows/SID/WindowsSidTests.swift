#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("SID")
    struct WindowsSidTests {}

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSidTests {

    @Test(
        arguments: [
            "S-1-1-0",
            "S-1-3-0",
            "S-1-5-11",
            "S-1-5-18",
            "S-1-5-32-544",
            "S-1-5-21-1004336348-1177238915-682003330-512"
        ]
    )
    func `SID strings round trip`(_ sidString: String) throws {

        let sid = try #require(WindowsSid(string: sidString))

        #expect(sid.string == sidString)

    }


    @Test(
        arguments: [
            "",
            "not-a-sid",
            "S-",
            "S-1-",
            "X-1-1-0"
        ]
    )
    func `Malformed SID strings are rejected`(_ sidString: String) {

        #expect(WindowsSid(string: sidString) == nil)

    }


    @Test
    func `SID string with more than 15 sub-authorities is rejected`() {

        // Windows parses this string into a SID, which is not valid because a SID has at most 15 sub-authorities.
        #expect(WindowsSid(string: "S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15-16") == nil)

    }


    @Test
    func `SID string without sub-authorities is rejected`() {

        // The SID is valid, but Windows cannot parse its string form.
        #expect(WindowsSid(string: "S-1-5") == nil)

    }


    @Test(
        arguments: [
            "S-1-5-32-544\0-1000",
            "BA\0junk",
            "S-1-5-18\0",
        ] as [String]
    )
    func `SID string with a null character is rejected`(_ sidString: String) {

        // Windows would read only the part before the null character, which is a valid SID in each string.
        #expect(WindowsSid(string: sidString) == nil)

    }


    @Test(
        arguments: [
            ("S-1-0x5-18", "S-1-5-18"),
            ("BA", "S-1-5-32-544"),
            ("WD", "S-1-1-0")
        ] as [(String, String)]
    )
    func `SID strings in other forms convert to the canonical string`(_ sidString: String, _ expectedString: String) {

        #expect(WindowsSid(string: sidString)?.string == expectedString)

    }


    @Test
    func `SID string sub-authorities larger than 32 bits are clamped to the 32-bit maximum`() {

        #expect(WindowsSid(string: "S-1-5-21-4294967296")?.string == "S-1-5-21-4294967295")

    }


    @Test(
        arguments: [
            (.everyone, "S-1-1-0"),
            (.creatorOwner, "S-1-3-0"),
            (.creatorGroup, "S-1-3-1"),
            (.anonymous, "S-1-5-7"),
            (.authenticatedUsers, "S-1-5-11"),
            (.system, "S-1-5-18"),
            (.localService, "S-1-5-19"),
            (.networkService, "S-1-5-20"),
            (.administrators, "S-1-5-32-544"),
            (.users, "S-1-5-32-545")
        ] as [(WindowsSid, String)]
    )
    func `Well-known SIDs match their canonical strings`(_ sid: WindowsSid, _ sidString: String) {

        #expect(sid.string == sidString)

    }


    @Test
    func `SIDs from different construction paths compare equal`() throws {

        let wellKnownSid = WindowsSid.everyone
        let parsedSid = try #require(WindowsSid(string: "S-1-1-0"))

        #expect(wellKnownSid == parsedSid)
        #expect(wellKnownSid.hashValue == parsedSid.hashValue)

    }


    @Test
    func `Different SIDs compare unequal`() {

        #expect(WindowsSid.everyone != WindowsSid.system)

    }


    @Test
    func `withUnsafePSid yields a valid pointer to the same SID`() {

        let sid = WindowsSid.administrators
        let otherSid = WindowsSid.administrators

        sid.withUnsafePSid { sidPointer in
            #expect(IsValidSid(sidPointer))
            otherSid.withUnsafePSid { otherPointer in
                #expect(EqualSid(sidPointer, otherPointer))
            }
        }

    }


    @Test
    func `Owning initializer frees the SID through its deallocator`() throws {

        // The deallocator cannot capture a counter, so the counter sits in the same buffer, right before
        // the SID. The deallocator only counts, and the buffer is freed here.
        let source = WindowsSid.everyone
        let length = source.withUnsafePSid { GetLengthSid($0) }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: MemoryLayout<Int>.stride + Int(length),
            alignment: MemoryLayout<Int>.alignment
        )
        defer { buffer.deallocate() }
        buffer.storeBytes(of: 0, as: Int.self)
        let psid = buffer + MemoryLayout<Int>.stride
        let copied = source.withUnsafePSid { CopySid(length, psid, $0) }
        try #require(copied)

        do {
            let sid = WindowsSid(unsafeOwningPSid: psid) { pointer in
                let freeCount = pointer - MemoryLayout<Int>.stride
                freeCount.storeBytes(of: freeCount.load(as: Int.self) + 1, as: Int.self)
            }

            #expect(sid == source)
            let freesWhileOwned = buffer.load(as: Int.self)
            #expect(freesWhileOwned == 0)
        }

        let freesAfter = buffer.load(as: Int.self)
        #expect(freesAfter == 1)

    }


    @Test
    func `View exposes the same string as its source`() {

        let sid = WindowsSid.administrators

        #expect(sid.view.string == sid.string)

    }


    @Test
    func `Detached view outlives its source`() {

        let detachedSid: WindowsSid = {
            let source = WindowsSid.administrators
            return source.view.detach()
        }()

        #expect(detachedSid == WindowsSid.administrators)
        #expect(detachedSid.string == "S-1-5-32-544")

    }


    @Test
    func `Views compare by the SID they point at`() throws {

        let everyoneSid = WindowsSid.everyone
        let parsedEveryoneSid = try #require(WindowsSid(string: "S-1-1-0"))
        let systemSid = WindowsSid.system

        // `View` is `~Escapable` and carries `==` without conforming to `Equatable`, which the
        // `#expect` macro cannot rewrite, so the comparisons are made before the assertion.
        let matchesParsedSid = everyoneSid.view == parsedEveryoneSid.view
        let matchesSystemSid = everyoneSid.view == systemSid.view

        #expect(matchesParsedSid)
        #expect(matchesSystemSid == false)

    }


    @Test(
        arguments: [
            ("S-1-5-32-544", "S-1-5-32-544"),
            ("S-1-5-32-544", "S-1-5-18"),
            ("S-1-0x123456789ABC-1", "S-1-0x123456789ABC-2")
        ] as [(String, String)]
    )
    func `Identifier authorities of the same value compare equal and hash alike`(_ lhsString: String, _ rhsString: String) throws {

        let lhs = try #require(WindowsSid(string: lhsString)).identifierAuthority
        let rhs = try #require(WindowsSid(string: rhsString)).identifierAuthority

        #expect(lhs == rhs)
        #expect(lhs.hashValue == rhs.hashValue)

    }


    @Test(
        arguments: [
            ("S-1-1-0", "S-1-5-18"),
            ("S-1-0x123456789ABC-1", "S-1-0x123456789ABD-1")
        ] as [(String, String)]
    )
    func `Different identifier authorities compare unequal`(_ lhsString: String, _ rhsString: String) throws {

        let lhs = try #require(WindowsSid(string: lhsString)).identifierAuthority
        let rhs = try #require(WindowsSid(string: rhsString)).identifierAuthority

        #expect(lhs != rhs)

    }


    @Test(
        arguments: [
            ("S-1-5-18", 5),
            ("S-1-4294967295-1", 0xFFFF_FFFF),
            ("S-1-0x100000000-1", 0x1_0000_0000),
            ("S-1-0x123456789ABC-1", 0x1234_5678_9ABC),
            ("S-1-0xFFFFFFFFFFFF-1", 0xFFFF_FFFF_FFFF)
        ] as [(String, UInt64)]
    )
    func `Identifier authority value matches the SID string`(_ sidString: String, _ expectedValue: UInt64) throws {

        let sid = try #require(WindowsSid(string: sidString))

        #expect(sid.identifierAuthority.value == expectedValue)

    }


    @Test(
        arguments: [
            ("S-1-5-18", 5),
            ("S-1-4294967295-1", 0xFFFF_FFFF),
            ("S-1-0x100000000-1", 0x1_0000_0000),
            ("S-1-0x123456789ABC-1", 0x1234_5678_9ABC),
            ("S-1-0xFFFFFFFFFFFF-1", 0xFFFF_FFFF_FFFF)
        ] as [(String, UInt64)]
    )
    func `View identifier authority value matches the SID string`(_ sidString: String, _ expectedValue: UInt64) throws {

        let sid = try #require(WindowsSid(string: sidString))

        #expect(sid.view.identifierAuthority.value == expectedValue)

    }


    @Test(
        arguments: [
            ("S-1-5-18", 5),
            ("S-1-4294967295-1", 0xFFFF_FFFF),
            ("S-1-0x100000000-1", 0x1_0000_0000),
            ("S-1-0x123456789ABC-1", 0x1234_5678_9ABC),
            ("S-1-0xFFFFFFFFFFFF-1", 0xFFFF_FFFF_FFFF)
        ] as [(String, UInt64)]
    )
    func `Identifier authority created from a value equals the parsed one`(_ sidString: String, _ value: UInt64) throws {

        let parsedAuthority = try #require(WindowsSid(string: sidString)).identifierAuthority

        #expect(WindowsSid.IdentifierAuthority(value: value) == parsedAuthority)

    }


    @Test(
        arguments: [
            ([0, 0, 0, 0, 0, 5], 5),
            ([0, 0, 0, 1, 0, 0], 0x1_0000),
            ([0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC], 0x1234_5678_9ABC),
            ([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], 0xFFFF_FFFF_FFFF)
        ] as [([BYTE], UInt64)]
    )
    func `Identifier authority created from its native value reads the bytes most significant first`(
        _ bytes: [BYTE],
        _ expectedValue: UInt64
    ) {

        let rawValue = SID_IDENTIFIER_AUTHORITY(Value: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5]))

        #expect(WindowsSid.IdentifierAuthority(rawValue: rawValue).value == expectedValue)

    }


    @Test(arguments: ["S-1-5-18", "S-1-0x123456789ABC-1", "S-1-0xFFFFFFFFFFFF-1"])
    func `Native value of an identifier authority matches the SID`(_ sidString: String) throws {

        let sid = try #require(WindowsSid(string: sidString))
        let nativeBytes = sid.withUnsafePSid { psid in
            let value = GetSidIdentifierAuthority(psid)!.pointee.Value
            return [value.0, value.1, value.2, value.3, value.4, value.5]
        }

        let rawValue = sid.identifierAuthority.rawValue.Value
        let rawBytes = [rawValue.0, rawValue.1, rawValue.2, rawValue.3, rawValue.4, rawValue.5]

        #expect(rawBytes == nativeBytes)

    }


    @Test(arguments: ["S-1-5-18", "S-1-0x123456789ABC-1", "S-1-0xFFFFFFFFFFFF-1"])
    func `Identifier authority survives a round trip through its native value`(_ sidString: String) throws {

        let authority = try #require(WindowsSid(string: sidString)).identifierAuthority

        #expect(WindowsSid.IdentifierAuthority(rawValue: authority.rawValue) == authority)

    }


    // The authority numbers are those of the macros in winnt.h.
    @Test(
        arguments: [
            (.null, "S-1-0-0"),
            (.world, "S-1-1-0"),
            (.local, "S-1-2-0"),
            (.creator, "S-1-3-0"),
            (.nonUnique, "S-1-4-1"),
            (.nt, "S-1-5-18"),
            (.resourceManager, "S-1-9-1"),
            (.appPackage, "S-1-15-2-1"),
            (.mandatoryLabel, "S-1-16-8192"),
            (.scopedPolicyId, "S-1-17-1"),
            (.authentication, "S-1-18-1"),
            (.processTrust, "S-1-19-512-8192")
        ] as [(WindowsSid.IdentifierAuthority, String)]
    )
    func `Identifier authority constants match the authority of SID strings`(
        _ authority: WindowsSid.IdentifierAuthority,
        _ sidString: String
    ) throws {

        let sid = try #require(WindowsSid(string: sidString))

        #expect(sid.identifierAuthority == authority)

    }


    @Test(
        arguments: [
            ("S-1-1-0", [0]),
            ("S-1-5-18", [18]),
            ("S-1-5-32-544", [32, 544]),
            ("S-1-5-21-1004336348-1177238915-682003330-512", [21, 1004336348, 1177238915, 682003330, 512]),
            ("S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15", Array(1 ... 15)),
            ("S-1-16-4294967295", [4294967295])
        ] as [(String, [DWORD])]
    )
    func `Sub-authorities and their count match the SID string`(_ sidString: String, _ expected: [DWORD]) throws {

        let sid = try #require(WindowsSid(string: sidString))

        #expect(Array(sid.subAuthorities) == expected)
        #expect(sid.subAuthorityCount == expected.count)

    }


    @Test(
        arguments: [
            ("S-1-1-0", [0]),
            ("S-1-5-18", [18]),
            ("S-1-5-32-544", [32, 544]),
            ("S-1-5-21-1004336348-1177238915-682003330-512", [21, 1004336348, 1177238915, 682003330, 512]),
            ("S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15", Array(1 ... 15)),
            ("S-1-16-4294967295", [4294967295])
        ] as [(String, [DWORD])]
    )
    func `View sub-authorities and their count match the SID string`(_ sidString: String, _ expected: [DWORD]) throws {

        let sid = try #require(WindowsSid(string: sidString))

        #expect(Array(sid.view.subAuthorities) == expected)
        #expect(sid.view.subAuthorityCount == expected.count)

    }


    @Test
    func `SID without sub-authorities reports none`() throws {

        // Built with Win32 rather than with `init(identifierAuthority:subAuthorities:)`, so that reading does not
        // depend on that initializer.
        let psid = UnsafeMutableRawPointer.allocate(
            byteCount: Int(GetSidLengthRequired(0)),
            alignment: MemoryLayout<DWORD>.alignment
        )
        var authority = SID_IDENTIFIER_AUTHORITY(Value: (0, 0, 0, 0, 0, 5))
        let initialized = InitializeSid(psid, &authority, 0)
        if !initialized { psid.deallocate() }
        try #require(initialized)
        let sid = WindowsSid(unsafeOwningPSid: psid) { $0.deallocate() }

        let spanCount = sid.subAuthorities.span.count

        #expect(sid.subAuthorities.isEmpty)
        #expect(sid.subAuthorityCount == 0)
        #expect(sid.view.subAuthorities.isEmpty)
        #expect(spanCount == 0)

    }


    @Test
    func `Sub-authorities are read from a SID at an unaligned address`() throws {

        let source = try #require(WindowsSid(string: "S-1-5-21-1004336348-1177238915-682003330-512"))
        let length = source.withUnsafePSid { GetLengthSid($0) }
        // Two bytes past an aligned address, so the sub-authorities are not 4-byte aligned.
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(length) + 2,
            alignment: MemoryLayout<DWORD>.alignment
        )
        let psid = buffer + 2
        let copied = source.withUnsafePSid { CopySid(length, psid, $0) }
        if !copied { buffer.deallocate() }
        try #require(copied)
        let sid = WindowsSid(unsafeOwningPSid: psid) { ($0 - 2).deallocate() }

        #expect(Array(sid.subAuthorities) == [21, 1004336348, 1177238915, 682003330, 512])
        #expect(Array(sid.view.subAuthorities) == [21, 1004336348, 1177238915, 682003330, 512])

    }


    @Test(
        arguments: [
            ("S-1-5-32-544", "S-1-5-32-544"),
            // Only the sub-authorities are compared, not the identifier authority.
            ("S-1-5-32-544", "S-1-16-32-544")
        ] as [(String, String)]
    )
    func `Equal sub-authorities compare equal and hash alike`(_ lhsString: String, _ rhsString: String) throws {

        let lhs = try #require(WindowsSid(string: lhsString)).subAuthorities
        let rhs = try #require(WindowsSid(string: rhsString)).subAuthorities

        #expect(lhs == rhs)
        #expect(lhs.hashValue == rhs.hashValue)

    }


    @Test(
        arguments: [
            ("S-1-5-32", "S-1-5-32-544"),
            ("S-1-5-32", "S-1-5-32-0"),
            ("S-1-5-32-545", "S-1-5-32-544")
        ] as [(String, String)]
    )
    func `Different sub-authorities compare unequal`(_ lhsString: String, _ rhsString: String) throws {

        let lhs = try #require(WindowsSid(string: lhsString)).subAuthorities
        let rhs = try #require(WindowsSid(string: rhsString)).subAuthorities

        #expect(lhs != rhs)

    }


    @Test(
        arguments: [
            ("S-1-1-0", [0]),
            ("S-1-5-32-544", [32, 544]),
            ("S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15", Array(1 ... 15))
        ] as [(String, [DWORD])]
    )
    func `Sub-authority span covers exactly the sub-authorities`(_ sidString: String, _ expected: [DWORD]) throws {

        let sid = try #require(WindowsSid(string: sidString))
        // A separate `let`: on Swift 6.2, the stack slot of a `let` whose initializer throws is allocated before the
        // throwing call and leaked on its error path once a span borrows from it, which fails SIL verification.
        let subAuthorities = sid.subAuthorities
        let span = subAuthorities.span
        let elements = span.indices.map { span[$0] }

        #expect(elements == expected)

    }


    @Test(
        arguments: [
            ("S-1-1-0", "[0]"),
            ("S-1-5-32-544", "[32, 544]")
        ] as [(String, String)]
    )
    func `Sub-authorities describe themselves as an array`(_ sidString: String, _ expectedDescription: String) throws {

        let subAuthorities = try #require(WindowsSid(string: sidString)).subAuthorities

        #expect(subAuthorities.description == expectedDescription)

    }


    @Test(
        arguments: [
            (.world, [0], "S-1-1-0"),
            (.nt, [32, 544], "S-1-5-32-544"),
            (.nt, [21, 1004336348, 1177238915, 682003330, 512], "S-1-5-21-1004336348-1177238915-682003330-512"),
            (.nt, .init(1 ... 15), "S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15"),
            (.init(value: 0x1234_5678_9ABC), [1], "S-1-0x123456789ABC-1")
        ] as [(WindowsSid.IdentifierAuthority, WindowsSid.SubAuthorities, String)]
    )
    func `SIDs created from their parts have the matching string`(
        _ authority: WindowsSid.IdentifierAuthority,
        _ subAuthorities: WindowsSid.SubAuthorities,
        _ expectedString: String
    ) {

        let sid = WindowsSid(identifierAuthority: authority, subAuthorities: subAuthorities)

        #expect(sid.string == expectedString)

    }


    @Test
    func `SID created without sub-authorities has the authority alone`() {

        let sid = WindowsSid(identifierAuthority: .nt, subAuthorities: [])

        #expect(sid.string == "S-1-5")
        #expect(sid.subAuthorities.isEmpty)

    }


    @Test(arguments: [[], [0], [32, 544], Array(1 ... 15), [4294967295]] as [[DWORD]])
    func `Sub-authorities created from a sequence hold its values in order`(_ values: [DWORD]) {

        let subAuthorities = WindowsSid.SubAuthorities(values)

        #expect(Array(subAuthorities) == values)

    }


    @Test
    func `Sub-authorities created from a sequence that is not a collection hold its values`() {

        let subAuthorities = WindowsSid.SubAuthorities(sequence(first: 32 as DWORD) { $0 == 32 ? 544 : nil })

        #expect(Array(subAuthorities) == [32, 544])

    }


    @Test
    func `Sub-authorities created from an array literal hold its values`() {

        let subAuthorities = [32, 544] as WindowsSid.SubAuthorities

        #expect(Array(subAuthorities) == [32, 544])

    }


    @Test(
        arguments: [
            ("S-1-1-0", [0]),
            ("S-1-5-32-544", [32, 544]),
            ("S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15", Array(1 ... 15))
        ] as [(String, [DWORD])]
    )
    func `Created sub-authorities equal and hash like those copied out of a SID`(
        _ sidString: String,
        _ values: [DWORD]
    ) throws {

        let copied = try #require(WindowsSid(string: sidString)).subAuthorities
        let created = WindowsSid.SubAuthorities(values)

        #expect(created == copied)
        #expect(created.hashValue == copied.hashValue)

    }


    @Test
    func `Creating sub-authorities from a sequence of more than 15 values traps`() async {

        await #expect(processExitsWith: .failure) {
            _ = WindowsSid.SubAuthorities(1 ... 16 as ClosedRange<DWORD>)
        }

    }


    @Test
    func `Creating sub-authorities from an array literal of more than 15 values traps`() async {

        await #expect(processExitsWith: .failure) {
            _ = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16] as WindowsSid.SubAuthorities
        }

    }


    @Test
    func `Identifier authority values of more than 48 bits trap`() async {

        await #expect(processExitsWith: .failure) {
            _ = WindowsSid.IdentifierAuthority(value: 1 << 48)
        }

    }


    @Test
    func `Reading a sub-authority at a position out of range traps`() async {

        // The storage has room for 15, so only the bounds check stops a position from the count up to 15.
        await #expect(processExitsWith: .failure) {
            _ = WindowsSid.everyone.subAuthorities[1]
        }
        await #expect(processExitsWith: .failure) {
            _ = WindowsSid.everyone.subAuthorities[-1]
        }

    }


    @Test
    func `SID left invalid by a throwing withUnsafePSid body traps`() async {

        await #expect(processExitsWith: .failure) {
            struct BodyError: Error {}
            let sid = WindowsSid(identifierAuthority: .nt, subAuthorities: [18])
            // Revision 0 makes the SID invalid without changing its length.
            try? sid.withUnsafePSid { psid throws(BodyError) in
                psid.storeBytes(of: 0 as UInt8, as: UInt8.self)
                throw BodyError()
            }
        }

    }


    @Test
    func `SID left invalid by a throwing View withUnsafePSid body traps`() async {

        await #expect(processExitsWith: .failure) {
            struct BodyError: Error {}
            let sid = WindowsSid(identifierAuthority: .nt, subAuthorities: [18])
            // Revision 0 makes the SID invalid without changing its length.
            try? sid.view.withUnsafePSid { psid throws(BodyError) in
                psid.storeBytes(of: 0 as UInt8, as: UInt8.self)
                throw BodyError()
            }
        }

    }

}

#endif
