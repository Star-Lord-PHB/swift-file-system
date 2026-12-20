#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("Security descriptor SDDL")
    struct WindowsSecurityDescriptorSddlTests {

        typealias Support = FileSystemTestSupport
        typealias Members = WindowsSecurityInfoMembers

        enum Format: CaseIterable {
            case absolute, selfRelative
        }

        /// Entries that Windows cannot write as SDDL, with the error it reports
        enum UnconvertibleEntry: CaseIterable {
            /// `ERROR_INVALID_ACL`: SDDL has no token for the type
            case compound
            /// `ERROR_INVALID_ACL`: the type is not declared
            case undeclaredType
            /// `ERROR_INVALID_ACE_CONDITION`: the data has no `artx` signature
            case conditionWithoutSignature
            /// `ERROR_INVALID_ACE_CONDITION`: the data is the `artx` signature alone
            case signatureOnly
            /// `ERROR_INVALID_ACL`: the data after the signature is not all zero bytes, so the condition is not empty
            case unreadableCondition
            /// `ERROR_INVALID_ACL`: an access-allowed entry in the SACL
            case accessAllowedInSacl
            /// `ERROR_INVALID_ACL`: an audit entry in the DACL
            case auditInDacl
            /// `ERROR_INVALID_ACL`: a conditional access-allowed entry whose condition is empty, in the SACL
            case emptyConditionAccessInSacl
            /// `ERROR_INVALID_ACL`: a conditional audit entry whose condition is empty, in the DACL
            case emptyConditionAuditInDacl
        }

        /// Where a descriptor that converts to SDDL and back comes from
        enum RoundTripSource: CaseIterable {
            case absoluteFixture, selfRelativeFixture, queriedSystemDirectory
        }

        /// Entries that Windows writes as SDDL but cannot parse back
        enum OneWayEntry: CaseIterable {
            /// `AL`
            case alarm
            /// `ML` with a policy bit other than `NW`, `NR` and `NX`
            case labelWithOtherPolicyBits
            /// `XA` without a condition
            case conditionalWithoutCondition
        }

        /// Entries that SDDL cannot hold in full
        enum LossyEntry: CaseIterable {
            case bytesAfterEntryData
            case successfulAccessOnAccessAllowed
            case unknownObjectFlagBits
        }

    }

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorSddlTests {

    /// An owner, a group, a protected DACL and a SACL with one entry of each of the six kinds, so that each member
    /// writes something different.
    private static let fullSddl =
        #"O:BAG:SYD:PAI(A;;FA;;;BA)S:AI(AU;SA;FA;;;WD)(ML;;NW;;;LW)(RA;;;;;WD;("Secrecy",TU,0x0,3))(SP;;;;;S-1-17-1)"#
        + "(TL;;0x1f01a9;;;S-1-19-512-4096)(FL;;FA;;;WD;(Member_of {SID(WD)}))"

    private static let memberSets: [Members] = [
        .owner, .group, .dacl, .auditEntries, .mandatoryLabel, .resourceAttributes, .scopedPolicyId,
        .processTrustLabel, .accessFilters, .allExceptAuditEntries, .all, [],
    ]

    /// `S-1-1-0` (Everyone) as stored in an entry
    private static let everyoneSidBytes: [UInt8] = [1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]

    /// `S-1-16-4096` (low integrity level) as stored in an entry
    private static let lowLabelSidBytes: [UInt8] = [1, 1, 0, 0, 0, 0, 0, 16, 0, 0x10, 0, 0]

    /// The data of a conditional entry whose condition is empty: the `artx` signature followed only by zero bytes
    private static let emptyCondition: [UInt8] = Array("artx".utf8) + [0, 0, 0, 0]

    /// `bf967aba-0de6-11d0-a285-00aa003049e2` as stored in an object entry
    private static let objectTypeBytes: [UInt8] = [
        0xBA, 0x7A, 0x96, 0xBF, 0xE6, 0x0D, 0xD0, 0x11, 0xA2, 0x85, 0x00, 0xAA, 0x00, 0x30, 0x49, 0xE2,
    ]

    /// `bf967a86-0de6-11d0-a285-00aa003049e2` as stored in an object entry
    private static let inheritedObjectTypeBytes: [UInt8] = [
        0x86, 0x7A, 0x96, 0xBF, 0xE6, 0x0D, 0xD0, 0x11, 0xA2, 0x85, 0x00, 0xAA, 0x00, 0x30, 0x49, 0xE2,
    ]


    private static func makeFullDescriptor(
        _ format: Format,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsRawSecurityDescriptor {
        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: fullSddl, sourceLocation: sourceLocation)
        if format == .absolute {
            return descriptor.makeAbsolute()
        }
        return descriptor
    }


    /// The SDDL that Windows writes for `members` of `descriptor`.
    private static func referenceSddl(
        of descriptor: borrowing WindowsRawSecurityDescriptor,
        including members: Members,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> String {
        try descriptor.withUnsafeSdPtr { descriptorPointer in
            try Support.windowsSddlString(
                fromDescriptor: descriptorPointer,
                including: members,
                sourceLocation: sourceLocation
            )
        }
    }


    /// The bytes of a self-relative descriptor, as many as `GetSecurityDescriptorLength` counts.
    private static func selfRelativeBytes(of descriptor: borrowing WindowsRawSecurityDescriptor) -> [UInt8] {
        descriptor.withUnsafeSdPtr { descriptorPointer in
            Array(UnsafeRawBufferPointer(
                start: descriptorPointer,
                count: Int(GetSecurityDescriptorLength(descriptorPointer))
            ))
        }
    }


    /// An entry made of the header, `mask` and `body`, padded to a multiple of four bytes.
    private static func makeRawAce(type: BYTE, flags: BYTE = 0, mask: ACCESS_MASK = FILE_ALL_ACCESS, body: [UInt8]) -> [UInt8] {
        var bytes = [type, flags, 0, 0] + withUnsafeBytes(of: mask.littleEndian, Array.init) + body
        while bytes.count % 4 != 0 {
            bytes.append(0)
        }
        bytes[2] = UInt8(truncatingIfNeeded: bytes.count)
        bytes[3] = UInt8(truncatingIfNeeded: bytes.count >> 8)
        return bytes
    }


    /// An ACL of `revision` that holds `entries` as they are, including entries that SDDL or `AddAce` would not make,
    /// followed by `unusedBytes` zero bytes.
    private static func makeRawAcl(
        revision: BYTE = BYTE(ACL_REVISION),
        unusedBytes: Int = 0,
        _ entries: [[UInt8]]
    ) -> WindowsRawAcl {
        let body = entries.flatMap { $0 } + Array(repeating: 0, count: unusedBytes)
        let size = MemoryLayout<ACL>.size + body.count
        let bytes = [
            revision, 0,
            UInt8(truncatingIfNeeded: size), UInt8(truncatingIfNeeded: size >> 8),
            UInt8(truncatingIfNeeded: entries.count), UInt8(truncatingIfNeeded: entries.count >> 8),
            0, 0,
        ] + body
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<ACL>.alignment)
        bytes.withUnsafeBytes { pointer.copyMemory(from: $0.baseAddress!, byteCount: size) }
        return WindowsRawAcl(unsafeOwningAclPtr: pointer.assumingMemoryBound(to: ACL.self), deallocator: { $0.deallocate() })
    }


    /// An absolute descriptor with the owner `BA`, the group `SY` and `ace` alone in the DACL or the SACL.
    private static func makeDescriptor(
        holding ace: [UInt8],
        in aclType: WindowsACLType,
        revision: BYTE = BYTE(ACL_REVISION)
    ) -> WindowsRawSecurityDescriptor {
        makeDescriptor(holding: [ace], in: aclType, revision: revision)
    }


    /// An absolute descriptor with the owner `BA`, the group `SY` and `aces` in the DACL or the SACL.
    fileprivate static func makeDescriptor(
        holding aces: [[UInt8]],
        in aclType: WindowsACLType,
        revision: BYTE
    ) -> WindowsRawSecurityDescriptor {
        let acl = makeRawAcl(revision: revision, aces)
        return switch aclType {
            case .dacl: WindowsRawSecurityDescriptor(dacl: .acl(acl), owner: .administrators, group: .system)
            case .sacl: WindowsRawSecurityDescriptor(sacl: .acl(acl), owner: .administrators, group: .system)
        }
    }


    private static func makeDescriptor(holding entry: UnconvertibleEntry) -> WindowsRawSecurityDescriptor {
        let callbackType = BYTE(ACCESS_ALLOWED_CALLBACK_ACE_TYPE)
        return switch entry {
            case .compound:
                // The compound type (1, impersonation) and a reserved word, then the server and the client SID.
                makeDescriptor(
                    holding: makeRawAce(type: 0x04, body: [1, 0, 0, 0] + everyoneSidBytes + everyoneSidBytes),
                    in: .dacl,
                    revision: BYTE(ACL_REVISION3)
                )
            case .undeclaredType:
                makeDescriptor(holding: makeRawAce(type: 0x20, body: everyoneSidBytes), in: .dacl)
            case .conditionWithoutSignature:
                makeDescriptor(holding: makeRawAce(type: callbackType, body: everyoneSidBytes + [0xDE, 0xAD, 0xBE, 0xEF]), in: .dacl)
            case .signatureOnly:
                makeDescriptor(holding: makeRawAce(type: callbackType, body: everyoneSidBytes + Array("artx".utf8)), in: .dacl)
            case .unreadableCondition:
                makeDescriptor(
                    holding: makeRawAce(type: callbackType, body: everyoneSidBytes + Array("artx".utf8) + [0, 0, 0, 1]),
                    in: .dacl
                )
            case .accessAllowedInSacl:
                makeDescriptor(holding: makeRawAce(type: BYTE(ACCESS_ALLOWED_ACE_TYPE), body: everyoneSidBytes), in: .sacl)
            case .auditInDacl:
                makeDescriptor(
                    holding: makeRawAce(
                        type: BYTE(SYSTEM_AUDIT_ACE_TYPE),
                        flags: BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
                        body: everyoneSidBytes
                    ),
                    in: .dacl
                )
            case .emptyConditionAccessInSacl:
                makeDescriptor(holding: makeRawAce(type: callbackType, body: everyoneSidBytes + emptyCondition), in: .sacl)
            case .emptyConditionAuditInDacl:
                makeDescriptor(
                    holding: makeRawAce(
                        type: BYTE(SYSTEM_AUDIT_CALLBACK_ACE_TYPE),
                        flags: BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
                        body: everyoneSidBytes + emptyCondition
                    ),
                    in: .dacl
                )
        }
    }


    /// The entry that `entry` describes, or the entry that converting it to SDDL and back gives.
    private static func makeAce(for entry: LossyEntry, convertedBack: Bool) -> [UInt8] {
        let accessAllowedType = BYTE(ACCESS_ALLOWED_ACE_TYPE)
        let objectEntryType = BYTE(ACCESS_ALLOWED_OBJECT_ACE_TYPE)
        return switch entry {
            case .bytesAfterEntryData:
                makeRawAce(type: accessAllowedType, body: everyoneSidBytes + (convertedBack ? [] : [0xAB, 0xCD, 0xEF, 0x01]))
            case .successfulAccessOnAccessAllowed:
                makeRawAce(
                    type: accessAllowedType,
                    flags: convertedBack ? 0 : BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
                    body: everyoneSidBytes
                )
            case .unknownObjectFlagBits:
                makeRawAce(
                    type: objectEntryType,
                    body: [convertedBack ? 3 : 7, 0, 0, 0] + objectTypeBytes + inheritedObjectTypeBytes + everyoneSidBytes
                )
        }
    }


    /// Conditional entries whose condition is empty, each with the members that make Windows crash on it: XA, XD
    /// and ZA in the DACL, XU among the audit entries and FL among the access filters. The last two put such an
    /// entry after an ordinary one.
    fileprivate static var emptyConditionCrashCases: [
        (aclType: WindowsACLType, revision: BYTE, aces: [[UInt8]], members: Members)
    ] {
        let objectFlagsWithoutObjectTypes = [0, 0, 0, 0] as [UInt8]
        let objectFlagsWithObjectType = [1, 0, 0, 0] as [UInt8]
        let emptyConditionAccessAllowed = makeRawAce(
            type: BYTE(ACCESS_ALLOWED_CALLBACK_ACE_TYPE),
            body: everyoneSidBytes + emptyCondition
        )
        let emptyConditionAudit = makeRawAce(
            type: BYTE(SYSTEM_AUDIT_CALLBACK_ACE_TYPE),
            flags: BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
            body: everyoneSidBytes + emptyCondition
        )
        return [
            (.dacl, BYTE(ACL_REVISION), [emptyConditionAccessAllowed], .dacl),
            (
                .dacl,
                BYTE(ACL_REVISION),
                [makeRawAce(type: BYTE(ACCESS_DENIED_CALLBACK_ACE_TYPE), body: everyoneSidBytes + emptyCondition)],
                .dacl
            ),
            (
                .dacl,
                BYTE(ACL_REVISION_DS),
                [makeRawAce(
                    type: BYTE(ACCESS_ALLOWED_CALLBACK_OBJECT_ACE_TYPE),
                    body: objectFlagsWithoutObjectTypes + everyoneSidBytes + emptyCondition
                )],
                .dacl
            ),
            (
                .dacl,
                BYTE(ACL_REVISION_DS),
                [makeRawAce(
                    type: BYTE(ACCESS_ALLOWED_CALLBACK_OBJECT_ACE_TYPE),
                    body: objectFlagsWithObjectType + objectTypeBytes + everyoneSidBytes + emptyCondition
                )],
                .dacl
            ),
            (.sacl, BYTE(ACL_REVISION), [emptyConditionAudit], .auditEntries),
            (
                .sacl,
                BYTE(ACL_REVISION),
                [makeRawAce(type: BYTE(SYSTEM_ACCESS_FILTER_ACE_TYPE), mask: 1, body: everyoneSidBytes + emptyCondition)],
                .accessFilters
            ),
            (
                .dacl,
                BYTE(ACL_REVISION),
                [makeRawAce(type: BYTE(ACCESS_ALLOWED_ACE_TYPE), body: everyoneSidBytes), emptyConditionAccessAllowed],
                .dacl
            ),
            (
                .sacl,
                BYTE(ACL_REVISION),
                [
                    makeRawAce(
                        type: BYTE(SYSTEM_AUDIT_ACE_TYPE),
                        flags: BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
                        body: everyoneSidBytes
                    ),
                    emptyConditionAudit,
                ],
                .auditEntries
            ),
        ]
    }

}



/// For exit tests, whose bodies cannot capture anything.
fileprivate typealias SddlTests = PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorSddlTests



// MARK: - Parsing

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorSddlTests {

    @Test(
        arguments: [
            "",
            "O:BAG:SY",
            "D:PAI(A;;FA;;;BA)(A;OICIID;0x1200a9;;;BU)",
            "D:",
            "D:NO_ACCESS_CONTROL",
            "S:",
            "S:NO_ACCESS_CONTROL",
            "D:S:",
            "D:P",
            "D:AR",
            "S:PARAI",
            "O:BAG:SYD:PAI(A;;FA;;;BA)S:AI(AU;SA;FA;;;WD)",
            #"S:AI(AU;SA;FA;;;WD)(ML;;NW;;;LW)(RA;;;;;WD;("Secrecy",TU,0x0,3))(SP;;;;;S-1-17-1)"#,
            "D:(OA;;RP;bf967aba-0de6-11d0-a285-00aa003049e2;;WD)",
            "D:(XA;;FA;;;WD;(Member_of {SID(BA)}))",
        ] as [String]
    )
    func `Parsing gives the self-relative descriptor Windows parses from the string`(_ sddl: String) throws {

        let expected = try Support.makeWindowsSecurityDescriptor(fromSddl: sddl)

        let descriptor = try WindowsRawSecurityDescriptor(sddl: sddl)

        let control = descriptor.control
        #expect(control.contains(.selfRelative))
        #expect(Self.selfRelativeBytes(of: descriptor) == Self.selfRelativeBytes(of: expected))

    }


    @Test(
        arguments: [
            ("D:(A;;FA;;;BA)P", "D:(A;;FA;;;BA)"),
            ("D:(A;;FA;;;BA)junk", "D:(A;;FA;;;BA)"),
            ("D:(A;;0x100000000;;;BA)", "D:(A;;0xffffffff;;;BA)"),
            ("D:(A;;4294967296;;;BA)", "D:(A;;0xffffffff;;;BA)"),
            ("D:(A;;040000000000;;;BA)", "D:(A;;0xffffffff;;;BA)"),
            ("D:(A;;120089;;;BA)", "D:(A;;0x1d519;;;BA)"),
        ] as [(String, String)]
    )
    func `Each variant in the parsing documentation converts back to the string Windows writes`(
        _ variant: String,
        _ canonical: String
    ) throws {

        let descriptor = try WindowsRawSecurityDescriptor(sddl: variant)

        #expect(try descriptor.sddl() == canonical)

    }


    @Test(
        arguments: [
            "garbage",
            "d:(A;;FA;;;BA)",
            "D:(A;;FA;;;BA",
            "D:(A;;FA;;;XX)",
            "S:(A;;FA;;;BA)",
            "D:(AU;SA;FA;;;BA)",
            "D:(A;XX;FA;;;BA)",
            "O:",
            "D:D:",
            "O:BAjunk",
            "D:(OA;;RP;{bf967aba-0de6-11d0-a285-00aa003049e2};;WD)",
            "o:BA",
            "g:SY",
            "s:(AU;SA;FA;;;WD)",
        ] as [String]
    )
    func `A string Windows cannot parse throws invalidInput with the code Windows reports`(_ sddl: String) throws {

        let expectedCode = sddl.withCString(encodedAs: UTF16.self) { sddlPointer in
            var descriptor = nil as PSECURITY_DESCRIPTOR?
            guard
                !ConvertStringSecurityDescriptorToSecurityDescriptorW(
                    sddlPointer,
                    DWORD(SDDL_REVISION_1),
                    &descriptor,
                    nil
                )
            else {
                LocalFree(descriptor)
                return DWORD(ERROR_SUCCESS)
            }
            return GetLastError()
        }
        try #require(expectedCode != DWORD(ERROR_SUCCESS))

        let error = #expect(throws: LowLevelError.self) {
            _ = try WindowsRawSecurityDescriptor(sddl: sddl)
        }

        #expect(error?.kind == .invalidInput)
        #expect(error?.systemCode?.rawValue == expectedCode)

    }


    @Test
    func `A string Windows parses into an invalid descriptor throws invalidInput without a system code`() async {

        // Without the check, the library would trap on the invalid descriptor.
        await #expect(processExitsWith: .success) {
            for sddl in ["O:S-2-5-18", "G:S-0-5-18", "O:S-1-5-1-2-3-4-5-6-7-8-9-10-11-12-13-14-15-16"] {
                let error = #expect(throws: LowLevelError.self) {
                    _ = try WindowsRawSecurityDescriptor(sddl: sddl)
                }
                #expect(error?.kind == .invalidInput)
                #expect(error?.systemCode == nil)
            }
        }

    }


    @Test(
        arguments: [
            "O:BA\0G:SY",
            "\0D:(A;;FA;;;BA)",
            "D:P(A;;FA;;;BA)\0S:(AU;SA;FA;;;WD)",
        ] as [String]
    )
    func `A string with a null character throws invalidInput without a system code`(_ sddl: String) {

        let error = #expect(throws: LowLevelError.self) {
            _ = try WindowsRawSecurityDescriptor(sddl: sddl)
        }

        #expect(error?.kind == .invalidInput)
        #expect(error?.systemCode == nil)

    }


    @Test
    func `LA parses to the administrator account of this computer and is written back as LA`() throws {

        var nameLength = DWORD(MAX_COMPUTERNAME_LENGTH + 1)
        var computerName = [WCHAR](repeating: 0, count: Int(nameLength))
        try #require(GetComputerNameW(&computerName, &nameLength))
        var sidSize = DWORD(0)
        var domainNameLength = DWORD(0)
        var use = SID_NAME_USE(rawValue: 0)
        _ = LookupAccountNameW(nil, computerName, nil, &sidSize, nil, &domainNameLength, &use)
        var domainSid = [UInt8](repeating: 0, count: Int(sidSize))
        var domainName = [WCHAR](repeating: 0, count: Int(domainNameLength))
        try #require(LookupAccountNameW(nil, computerName, &domainSid, &sidSize, &domainName, &domainNameLength, &use))
        try #require(use == SidTypeDomain)
        var domainSidString = nil as LPWSTR?
        try #require(ConvertSidToStringSidW(&domainSid, &domainSidString))
        let domainSidPointer = try #require(domainSidString)
        defer { LocalFree(domainSidPointer) }
        let administrator = try #require(
            WindowsSid(string: String(decodingCString: domainSidPointer, as: UTF16.self) + "-500")
        )

        let descriptor = try WindowsRawSecurityDescriptor(sddl: "O:LA")

        let owner = descriptor.owner
        #expect(owner == administrator)
        #expect(try descriptor.sddl() == "O:LA")

    }

}



// MARK: - Formatting

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorSddlTests {

    @Test(arguments: Format.allCases, memberSets)
    func `View formatting gives the string Windows gives for the same members`(
        _ format: Format,
        _ members: Members
    ) throws {

        let descriptor = try Self.makeFullDescriptor(format)
        let expected = try Self.referenceSddl(of: descriptor, including: members)

        let sddl = try descriptor.view.sddl(including: members)

        #expect(sddl == expected)

    }


    @Test(arguments: Format.allCases, memberSets)
    func `Formatting gives the string Windows gives for the same members`(
        _ format: Format,
        _ members: Members
    ) throws {

        let descriptor = try Self.makeFullDescriptor(format)
        let expected = try Self.referenceSddl(of: descriptor, including: members)

        let sddl = try descriptor.sddl(including: members)

        #expect(sddl == expected)

    }


    @Test
    func `View formatting includes all members by default`() throws {

        let descriptor = try Self.makeFullDescriptor(.selfRelative)
        let all = try Self.referenceSddl(of: descriptor, including: .all)
        let allExceptAuditEntries = try Self.referenceSddl(of: descriptor, including: .allExceptAuditEntries)
        // Tells the default apart from the members the queries default to.
        try #require(all != allExceptAuditEntries)

        let sddl = try descriptor.view.sddl()

        #expect(sddl == all)

    }


    @Test
    func `Formatting includes all members by default`() throws {

        let descriptor = try Self.makeFullDescriptor(.selfRelative)
        let all = try Self.referenceSddl(of: descriptor, including: .all)
        let allExceptAuditEntries = try Self.referenceSddl(of: descriptor, including: .allExceptAuditEntries)
        try #require(all != allExceptAuditEntries)

        let sddl = try descriptor.sddl()

        #expect(sddl == all)

    }


    @Test(arguments: [.allExceptAuditEntries, .dacl, .owner, .mandatoryLabel] as [Members])
    func `The SDDL of a queried descriptor is the string Windows gives for the item`(_ members: Members) throws {

        let path = #"C:\Windows\System32\drivers\etc"# as FilePath
        let expected = try Support.windowsSddlString(ofItemAt: path, querying: members)
        let descriptor = try FileSystem().securityInfo(ofItemAt: path, querying: members)

        let sddl = try descriptor.sddl(including: members)

        #expect(sddl == expected)

    }


    @Test(
        arguments: [
            (.auditEntries, "S:AI(AU;SA;FA;;;WD)"),
            (.mandatoryLabel, "S:AI(ML;;NW;;;LW)"),
            (.resourceAttributes, #"S:AI(RA;;;;;WD;("Secrecy",TU,0x0,3))"#),
            (.scopedPolicyId, "S:AI(SP;;;;;S-1-17-1)"),
            (.processTrustLabel, "S:AI(TL;;0x1f01a9;;;S-1-19-512-4096)"),
            (.accessFilters, "S:AI(FL;;FA;;;WD;(Member_of {SID(WD)}))"),
        ] as [(Members, String)]
    )
    func `Each SACL member includes only the entries of its kind`(_ member: Members, _ expected: String) throws {

        let descriptor = try Self.makeFullDescriptor(.selfRelative)

        let sddl = try descriptor.sddl(including: member)

        #expect(sddl == expected)

    }


    @Test
    func `A SACL without entries of the included kinds is still written and converts back to an empty SACL`() throws {

        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: "S:PARAI(AU;SA;FA;;;WD)")

        let sddl = try descriptor.sddl(including: .mandatoryLabel)
        let parsed = try WindowsRawSecurityDescriptor(sddl: sddl)

        #expect(sddl == "S:PARAI")
        let saclState = parsed.sacl.case
        let saclCount = parsed.sacl.value?.aceCount
        #expect(saclState == .acl)
        #expect(saclCount == 0)

    }


    @Test
    func `The string is empty if the descriptor has none of the included members`() throws {

        let ownerOnly = WindowsRawSecurityDescriptor(owner: .administrators)
        let empty = WindowsRawSecurityDescriptor()

        let ownerOnlySddl = try ownerOnly.sddl(including: Members.all.subtracting(.owner))
        let emptySddl = try empty.sddl()

        #expect(ownerOnlySddl == "")
        #expect(emptySddl == "")

    }


    @Test
    func `An alarm entry in the SACL is written with the audit entries and not with the other SACL members`() throws {

        let descriptor = Self.makeDescriptor(
            holding: Self.makeRawAce(
                type: BYTE(SYSTEM_ALARM_ACE_TYPE),
                flags: BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
                body: Self.everyoneSidBytes
            ),
            in: .sacl
        )

        let withAuditEntries = try descriptor.sddl(including: .auditEntries)
        let withOtherSaclMembers = try descriptor.sddl(
            including: [.mandatoryLabel, .resourceAttributes, .scopedPolicyId, .processTrustLabel, .accessFilters]
        )

        #expect(withAuditEntries == "S:(AL;SA;FA;;;WD)")
        #expect(withOtherSaclMembers == "S:")

    }


    @Test(arguments: [[], Members(rawValue: DWORD(BACKUP_SECURITY_INFORMATION))] as [Members])
    func `Members without a member bit give an empty string`(_ members: Members) throws {

        let descriptor = try Self.makeFullDescriptor(.selfRelative)

        let sddl = try descriptor.sddl(including: members)

        #expect(sddl == "")

    }


    @Test(arguments: UnconvertibleEntry.allCases)
    func `An included entry Windows cannot convert throws unsupported with the code Windows reports`(
        _ entry: UnconvertibleEntry
    ) throws {

        let descriptor = Self.makeDescriptor(holding: entry)
        let expectedCode = descriptor.withUnsafeSdPtr { descriptorPointer in
            var stringPointer = nil as LPWSTR?
            guard
                !ConvertSecurityDescriptorToStringSecurityDescriptorW(
                    descriptorPointer,
                    DWORD(SDDL_REVISION_1),
                    Members.all.rawValue,
                    &stringPointer,
                    nil
                )
            else {
                LocalFree(stringPointer)
                return DWORD(ERROR_SUCCESS)
            }
            return GetLastError()
        }
        try #require(expectedCode != DWORD(ERROR_SUCCESS))

        let error = #expect(throws: LowLevelError.self) {
            _ = try descriptor.sddl()
        }

        #expect(error?.kind == .unsupported)
        #expect(error?.systemCode?.rawValue == expectedCode)

    }


    @Test(arguments: UnconvertibleEntry.allCases)
    func `An entry Windows cannot convert does not fail when its kind is not included`(
        _ entry: UnconvertibleEntry
    ) throws {

        let descriptor = Self.makeDescriptor(holding: entry)
        // Entries in the SACL that belong to none of the other SACL members count as audit entries.
        let isInSacl = !descriptor.sacl.isAbsent
        let otherMembers = Members.all.subtracting(isInSacl ? .auditEntries : .dacl)

        let sddl = try descriptor.sddl(including: otherMembers)

        // A SACL is written even when it has no entries of the included kinds.
        #expect(sddl == (isInSacl ? "O:BAG:SYS:" : "O:BAG:SY"))

    }


    @Test
    func `A conditional entry with an empty condition that Windows crashes on throws unsupported without a system code`() async {

        // Windows crashes the process on these entries, so a missing check would take the other tests down with it.
        await #expect(processExitsWith: .success) {
            for (aclType, revision, aces, members) in SddlTests.emptyConditionCrashCases {
                let descriptor = SddlTests.makeDescriptor(holding: aces, in: aclType, revision: revision)
                let error = #expect(throws: LowLevelError.self) {
                    _ = try descriptor.sddl(including: members)
                }
                #expect(error?.kind == .unsupported)
                #expect(error?.systemCode == nil)
            }
        }

    }


    @Test
    func `A conditional entry whose condition is empty does not fail when its kind is not included`() async {

        await #expect(processExitsWith: .success) {
            for (aclType, revision, aces, members) in SddlTests.emptyConditionCrashCases {
                let descriptor = SddlTests.makeDescriptor(holding: aces, in: aclType, revision: revision)
                let otherMembers = Members.all.subtracting(members)
                // A SACL is written even when it has no entries of the included kinds.
                let expected = aclType == .dacl ? "O:BAG:SY" : "O:BAG:SYS:"
                // The body of an exit test cannot throw.
                #expect((try? descriptor.sddl(including: otherMembers)) == expected)
            }
        }

    }

}



// MARK: - Round trip

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorSddlTests {

    @Test(
        arguments: [
            "",
            "O:BAG:SY",
            "D:PAI(A;;FA;;;BA)(A;OICIID;0x1200a9;;;BU)",
            "D:NO_ACCESS_CONTROL",
            "S:NO_ACCESS_CONTROL",
            "D:P",
            "S:AI(AU;SA;FA;;;WD)(ML;;NW;;;LW)",
            "S:(ML;;NWNRNX;;;HI)",
            "D:(XA;;FA;;;WD;(Member_of {SID(BA)}))",
            "D:(OA;;RP;bf967aba-0de6-11d0-a285-00aa003049e2;;WD)",
            #"S:(RA;;;;;WD;("Secrecy",TU,0x0,3))"#,
            "S:(SP;;;;;S-1-17-1)",
            // An access mask without a token: the string is read up to its null character, whatever length Windows
            // reports.
            "D:(A;;0x200;;;BA)",
            "D:(D;;FA;;;WD)(A;;FA;;;WD)(A;;FA;;;WD)",
            // Not in canonical order.
            "D:(A;;FA;;;WD)(D;;FA;;;WD)",
            // The administrator RID of another domain is not written as LA.
            "O:S-1-5-21-1-2-3-500",
        ] as [String]
    )
    func `Converting back gives the string Windows writes`(_ sddl: String) throws {

        let descriptor = try WindowsRawSecurityDescriptor(sddl: sddl)

        #expect(try descriptor.sddl() == sddl)

    }


    @Test(arguments: RoundTripSource.allCases)
    func `Converting to SDDL and back keeps the owner, the group, the ACL states and the entries`(
        _ source: RoundTripSource
    ) throws {

        let descriptor = switch source {
            case .absoluteFixture: try Self.makeFullDescriptor(.absolute)
            case .selfRelativeFixture: try Self.makeFullDescriptor(.selfRelative)
            case .queriedSystemDirectory: try FileSystem().securityInfo(ofItemAt: #"C:\Windows\System32\drivers\etc"#)
        }
        let original = try Support.parseWindowsSecurityDescriptor(descriptor)

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let roundTripped = try Support.parseWindowsSecurityDescriptor(convertedBack)
        #expect(roundTripped.owner == original.owner)
        #expect(roundTripped.group == original.group)
        #expect(roundTripped.dacl.state == original.dacl.state)
        #expect(roundTripped.dacl.aces == original.dacl.aces)
        #expect(roundTripped.sacl.state == original.sacl.state)
        #expect(roundTripped.sacl.aces == original.sacl.aces)

    }


    @Test(
        arguments: [
            (.dacl, .absent),
            (.dacl, .null),
            (.dacl, .acl),
            (.sacl, .absent),
            (.sacl, .null),
            (.sacl, .acl),
        ] as [(WindowsACLType, WindowsRawAclState.Case)]
    )
    func `Converting back keeps an absent, a NULL and an empty ACL`(
        _ aclType: WindowsACLType,
        _ stateCase: WindowsRawAclState.Case
    ) throws {

        let state = switch stateCase {
            case .absent: .absent
            case .null: .null
            case .acl: .acl(WindowsRawAcl())
        } as WindowsRawAclState
        let descriptor = switch aclType {
            case .dacl: WindowsRawSecurityDescriptor(dacl: state)
            case .sacl: WindowsRawSecurityDescriptor(sacl: state)
        }

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let convertedBackCase = switch aclType {
            case .dacl: convertedBack.dacl.case
            case .sacl: convertedBack.sacl.case
        }
        let convertedBackCount = switch aclType {
            case .dacl: convertedBack.dacl.value?.aceCount
            case .sacl: convertedBack.sacl.value?.aceCount
        }
        #expect(convertedBackCase == stateCase)
        #expect(convertedBackCount == (stateCase == .acl ? 0 : nil))

    }


    @Test
    func `Converting back drops the flags of an absent ACL`() throws {

        let dropped = [
            .daclProtected, .daclAutoInheritReq, .daclAutoInherited, .saclProtected, .saclAutoInheritReq,
            .saclAutoInherited,
        ] as [WindowsSecurityDescriptorControl.ReadOnlyControlFlags]
        let descriptor = WindowsRawSecurityDescriptor(
            control: [
                .daclProtected, .daclAutoInheritReq, .daclAutoInherited, .saclProtected, .saclAutoInheritReq,
                .saclAutoInherited,
            ]
        )
        let control = descriptor.control
        for flag in dropped {
            try #require(control.contains(flag))
        }

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let convertedBackControl = convertedBack.control
        for flag in dropped {
            #expect(!convertedBackControl.contains(flag))
        }

    }


    @Test
    func `Converting back drops the defaulted flags, the resource manager control, serverSecurity and daclUntrusted`() throws {

        let dropped = [
            .ownerDefaulted, .groupDefaulted, .daclDefaulted, .saclDefaulted, .rmControlValid, .serverSecurity,
            .daclUntrusted,
        ] as [WindowsSecurityDescriptorControl.ReadOnlyControlFlags]
        var descriptor = try Support.makeWindowsSecurityDescriptor(
            fromSddl: "O:BAG:SYD:(A;;FA;;;WD)S:(AU;SA;FA;;;WD)"
        ).makeAbsolute()
        try descriptor.withUnsafeMutableSdPtr { descriptorPointer in
            var owner = nil as PSID?
            var group = nil as PSID?
            var dacl = nil as PACL?
            var sacl = nil as PACL?
            var present = false as WindowsBool
            var defaulted = false as WindowsBool
            try #require(GetSecurityDescriptorOwner(descriptorPointer, &owner, &defaulted))
            try #require(GetSecurityDescriptorGroup(descriptorPointer, &group, &defaulted))
            try #require(GetSecurityDescriptorDacl(descriptorPointer, &present, &dacl, &defaulted))
            try #require(GetSecurityDescriptorSacl(descriptorPointer, &present, &sacl, &defaulted))
            try #require(SetSecurityDescriptorOwner(descriptorPointer, owner, true))
            try #require(SetSecurityDescriptorGroup(descriptorPointer, group, true))
            try #require(SetSecurityDescriptorDacl(descriptorPointer, true, dacl, true))
            try #require(SetSecurityDescriptorSacl(descriptorPointer, true, sacl, true))
            var resourceManagerControl = 0x5A as UCHAR
            try #require(SetSecurityDescriptorRMControl(descriptorPointer, &resourceManagerControl) == ERROR_SUCCESS)
            // No Win32 function sets these two, so they are written into the header directly.
            let header = descriptorPointer.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self)
            let headerOnlyFlags = [.serverSecurity, .daclUntrusted] as WindowsSecurityDescriptorControl.ReadOnlyControlFlags
            header.pointee.Control |= headerOnlyFlags.rawValue
        }
        let control = descriptor.control
        for flag in dropped {
            try #require(control.contains(flag))
        }

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let convertedBackControl = convertedBack.control
        for flag in dropped {
            #expect(!convertedBackControl.contains(flag))
        }

    }


    @Test
    func `Converting back gives revision 2 to an ACL of revision 4 without object entries`() throws {

        let descriptor = WindowsRawSecurityDescriptor(
            dacl: .acl(Self.makeRawAcl(
                revision: BYTE(ACL_REVISION_DS),
                [Self.makeRawAce(type: BYTE(ACCESS_ALLOWED_ACE_TYPE), body: Self.everyoneSidBytes)]
            ))
        )

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let revision = convertedBack.dacl.value?.revision
        #expect(revision == BYTE(ACL_REVISION))

    }


    @Test
    func `Converting back drops the unused space of an ACL`() throws {

        let accessAllowed = Self.makeRawAce(type: BYTE(ACCESS_ALLOWED_ACE_TYPE), body: Self.everyoneSidBytes)
        let descriptor = WindowsRawSecurityDescriptor(dacl: .acl(Self.makeRawAcl(unusedBytes: 8, [accessAllowed])))
        let originalSize = descriptor.dacl.value?.withUnsafePACL { Int($0.pointee.AclSize) }
        try #require(originalSize == MemoryLayout<ACL>.size + accessAllowed.count + 8)

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let size = convertedBack.dacl.value?.withUnsafePACL { Int($0.pointee.AclSize) }
        #expect(size == MemoryLayout<ACL>.size + accessAllowed.count)

    }


    @Test(arguments: LossyEntry.allCases)
    func `Converting back gives the entry without what the string cannot hold`(_ entry: LossyEntry) throws {

        let original = Self.makeAce(for: entry, convertedBack: false)
        let expected = Self.makeAce(for: entry, convertedBack: true)
        try #require(original != expected)
        let descriptor = WindowsRawSecurityDescriptor(dacl: .acl(Self.makeRawAcl(revision: BYTE(ACL_REVISION_DS), [original])))

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let aces = try Support.parseWindowsSecurityDescriptor(convertedBack).dacl.aces.map(\.bytes)
        #expect(aces == [expected])

    }


    @Test
    func `Converting back turns an object entry without object types into the matching type without them`() throws {

        // Windows writes the entry as OA, and parsing OA without object types gives A.
        let objectEntry = Self.makeRawAce(type: BYTE(ACCESS_ALLOWED_OBJECT_ACE_TYPE), body: [0, 0, 0, 0] + Self.everyoneSidBytes)
        let descriptor = WindowsRawSecurityDescriptor(dacl: .acl(Self.makeRawAcl(revision: BYTE(ACL_REVISION_DS), [objectEntry])))

        let convertedBack = try WindowsRawSecurityDescriptor(sddl: descriptor.sddl())

        let aces = try Support.parseWindowsSecurityDescriptor(convertedBack).dacl.aces.map(\.bytes)
        #expect(aces == [Self.makeRawAce(type: BYTE(ACCESS_ALLOWED_ACE_TYPE), body: Self.everyoneSidBytes)])

    }


    @Test(arguments: OneWayEntry.allCases)
    func `Some entries Windows writes cannot be converted back`(_ entry: OneWayEntry) throws {

        let descriptor = switch entry {
            case .alarm:
                Self.makeDescriptor(
                    holding: Self.makeRawAce(
                        type: BYTE(SYSTEM_ALARM_ACE_TYPE),
                        flags: BYTE(SUCCESSFUL_ACCESS_ACE_FLAG),
                        body: Self.everyoneSidBytes
                    ),
                    in: .sacl
                )
            case .labelWithOtherPolicyBits:
                Self.makeDescriptor(
                    holding: Self.makeRawAce(type: BYTE(SYSTEM_MANDATORY_LABEL_ACE_TYPE), mask: 0x8, body: Self.lowLabelSidBytes),
                    in: .sacl
                )
            case .conditionalWithoutCondition:
                Self.makeDescriptor(
                    holding: Self.makeRawAce(type: BYTE(ACCESS_ALLOWED_CALLBACK_ACE_TYPE), body: Self.everyoneSidBytes),
                    in: .dacl
                )
        }
        let sddl = try descriptor.sddl()

        let error = #expect(throws: LowLevelError.self) {
            _ = try WindowsRawSecurityDescriptor(sddl: sddl)
        }

        #expect(error?.kind == .invalidInput)

    }


    @Test
    func `An owner without sub-authorities is written as S-1-5, which cannot be converted back`() throws {

        let descriptor = WindowsRawSecurityDescriptor(owner: WindowsSid(identifierAuthority: .nt, subAuthorities: []))
        let sddl = try descriptor.sddl()

        let error = #expect(throws: LowLevelError.self) {
            _ = try WindowsRawSecurityDescriptor(sddl: sddl)
        }

        #expect(sddl == "O:S-1-5")
        #expect(error?.kind == .invalidInput)

    }

}

#endif
