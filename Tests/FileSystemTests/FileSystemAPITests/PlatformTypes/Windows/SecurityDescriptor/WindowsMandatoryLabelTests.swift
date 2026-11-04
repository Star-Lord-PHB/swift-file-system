#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("Mandatory label")
    struct WindowsMandatoryLabelTests {

        typealias Support = FileSystemTestSupport

    }

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsMandatoryLabelTests {

    // NOTE: SECURITY_MANDATORY_MEDIUM_PLUS_RID is an expression macro that Swift cannot import.
    @Test(
        arguments: [
            (.untrusted, DWORD(SECURITY_MANDATORY_UNTRUSTED_RID)),
            (.low, DWORD(SECURITY_MANDATORY_LOW_RID)),
            (.medium, DWORD(SECURITY_MANDATORY_MEDIUM_RID)),
            (.mediumPlus, 0x2100),
            (.high, DWORD(SECURITY_MANDATORY_HIGH_RID)),
            (.system, DWORD(SECURITY_MANDATORY_SYSTEM_RID)),
            (.protectedProcess, DWORD(SECURITY_MANDATORY_PROTECTED_PROCESS_RID))
        ] as [(WindowsIntegrityLevel, DWORD)]
    )
    func `Integrity levels map to native label RIDs`(_ level: WindowsIntegrityLevel, _ rid: DWORD) {

        #expect(level.rawValue == rid)

    }


    @Test(
        arguments: [
            (.noWriteUp, ACCESS_MASK(SYSTEM_MANDATORY_LABEL_NO_WRITE_UP)),
            (.noReadUp, ACCESS_MASK(SYSTEM_MANDATORY_LABEL_NO_READ_UP)),
            (.noExecuteUp, ACCESS_MASK(SYSTEM_MANDATORY_LABEL_NO_EXECUTE_UP))
        ] as [(WindowsMandatoryLabel.Policy, ACCESS_MASK)]
    )
    func `Label policies map to native mask bits`(
        _ policy: WindowsMandatoryLabel.Policy,
        _ mask: ACCESS_MASK
    ) {

        #expect(policy.rawValue == mask)

    }


    @Test
    func `A label denies writing up and has no inheritance by default`() {

        let label = WindowsMandatoryLabel(level: .low)

        #expect(label.policy == .noWriteUp)
        #expect(label.inheritance.isEmpty)

    }


    @Test(
        arguments: [.untrusted, .low, .medium, .high, .protectedProcess] as [WindowsIntegrityLevel],
        [
            (.noWriteUp, []),
            ([.noReadUp, .noExecuteUp], [.objectInherit, .containerInherit]),
            (
                [.noWriteUp, .noReadUp, .noExecuteUp],
                [.containerInherit, .noPropagateInherit, .inheritOnly]
            ),
            (.noWriteUp, [.objectInherit, .inherited])
        ] as [(WindowsMandatoryLabel.Policy, WindowsACEFlags)]
    )
    func `Raw ACE view matches the native mandatory label ACE`(
        level: WindowsIntegrityLevel,
        policyAndInheritance: (WindowsMandatoryLabel.Policy, WindowsACEFlags)
    ) throws {

        let (policy, inheritance) = policyAndInheritance
        let label = WindowsMandatoryLabel(level: level, policy: policy, inheritance: inheritance)
        let expected = try Support.makeNativeWindowsLabelAcl(
            level: level.rawValue,
            policy: policy.rawValue,
            flags: DWORD(inheritance.rawValue)
        )

        var acl = WindowsRawAcl()
        label.withRawAceView { acl.appendAce($0) }

        Support.expectWindowsAcl(try Support.parseWindowsRawAcl(acl), matches: expected)

    }


    @Test
    func `Raw ACE view passes the result and the error of its body through`() {

        struct BodyError: Error, Equatable {}
        let label = WindowsMandatoryLabel(level: .low)

        #expect(label.withRawAceView { $0.size } == 20)
        #expect(throws: BodyError()) {
            try label.withRawAceView { (_: WindowsRawAceView) throws(BodyError) -> Void in
                throw BodyError()
            }
        }

    }


    @Test(
        arguments: [
            ("O:BA", nil),
            ("S:NO_ACCESS_CONTROL", nil),
            ("S:", nil),
            ("S:(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))", nil),
            ("S:(ML;;NW;;;LW)", .init(level: .low)),
            (
                "S:(ML;OICIID;NRNX;;;ME)",
                .init(
                    level: .medium,
                    policy: [.noReadUp, .noExecuteUp],
                    inheritance: [.objectInherit, .containerInherit, .inherited]
                )
            ),
            ("S:(ML;;NW;;;LW)(ML;;NW;;;HI)", .init(level: .low)),
            (
                "S:(AU;SA;FA;;;WD)(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))(ML;;NW;;;HI)",
                .init(level: .high)
            ),
            ("S:(ML;IO;NW;;;LW)(ML;;NW;;;HI)", .init(level: .low, inheritance: .inheritOnly)),
            ("S:(ML;;NW;;;S-1-16-4096-1)(ML;;NW;;;LW)", nil)
        ] as [(String, WindowsMandatoryLabel?)]
    )
    func `Security descriptors report the first label ACE of their SACL`(
        _ sddl: String,
        _ expected: WindowsMandatoryLabel?
    ) throws {

        let selfRelative = try Support.makeWindowsSecurityDescriptor(fromSddl: sddl)
        let absolute = selfRelative.makeAbsolute()

        let selfRelativeLabel = selfRelative.mandatoryLabel
        let viewLabel = selfRelative.view.mandatoryLabel
        let absoluteLabel = absolute.mandatoryLabel
        #expect(selfRelativeLabel == expected)
        #expect(viewLabel == expected)
        #expect(absoluteLabel == expected)

    }


    // NOTE: SDDL and AddMandatoryAce both reject a label ACE whose SID is not a label SID, so the
    // ACE is copied from a label's raw ACE with its identifier authority changed from 16 to 1.
    @Test(arguments: [nil, .init(level: .low)] as [WindowsMandatoryLabel?])
    func `A first label ACE without a label SID gives no label`(following: WindowsMandatoryLabel?) {

        var sacl = WindowsRawAcl()
        WindowsMandatoryLabel(level: .low).withRawAceView { ace in
            var bytes = [UInt8](UnsafeRawBufferPointer(start: ace.pace.unsafeRawPtr, count: ace.size))
            // The last byte of the identifier authority, after the ACE header, the mask, the SID
            // revision and the sub-authority count.
            bytes[4 + 4 + 2 + 5] = 1
            bytes.withUnsafeBytes { buffer in
                sacl.appendAce(WindowsRawAceView(pace: .init(unownedPointer: buffer.baseAddress!)))
            }
        }
        following?.withRawAceView { sacl.appendAce($0) }
        let absolute = WindowsAbsoluteSecurityDescriptor(sacl: .acl(sacl))

        let absoluteLabel = absolute.mandatoryLabel
        let selfRelativeLabel = absolute.makeSelfRelative().mandatoryLabel
        let viewLabel = absolute.view.mandatoryLabel
        #expect(absoluteLabel == nil)
        #expect(selfRelativeLabel == nil)
        #expect(viewLabel == nil)

    }

}

#endif
