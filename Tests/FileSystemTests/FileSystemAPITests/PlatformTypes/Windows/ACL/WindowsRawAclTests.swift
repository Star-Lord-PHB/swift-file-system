#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("ACL")
    struct WindowsRawAclTests {

        typealias Support = FileSystemTestSupport

    }

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsRawAclTests {

    @Test
    func `Empty ACL has no entries`() {

        let acl = WindowsRawAcl()

        #expect(acl.aceCount == 0)
        #expect(acl.revision == BYTE(ACL_REVISION))
        acl.withUnsafePACL { aclPointer in
            #expect(IsValidAcl(aclPointer))
        }

        let emptyAcl = WindowsRawAcl.emptyAcl

        #expect(emptyAcl.aceCount == 0)

    }


    @Test
    func `Entries become ACEs carrying their trustee and mask`() {

        let acl = WindowsRawAcl(entries: [
            .init(permission: [.readData, .readAttributes], trustee: .everyone)
        ])

        #expect(acl.aceCount == 1)

        let ace = acl.ace(at: 0)

        #expect(ace.type == .accessAllowed)
        #expect(ace.permission.mask == [.readData, .readAttributes])
        #expect(ace.permission.sid.string == "S-1-1-0")

    }


    // NOTE: entries go through `SetEntriesInAclW`, which writes the ACL in canonical order
    // rather than in the order given, so deny entries land ahead of allow entries.
    @Test
    func `Deny entries are written ahead of allow entries`() {

        let acl = WindowsRawAcl(entries: [
            .init(permission: .readData, accessMode: .grantAccess, trustee: .everyone),
            .init(permission: .writeData, accessMode: .denyAccess, trustee: .system)
        ])

        #expect(acl.aceCount == 2)
        #expect(acl.ace(at: 0).type == .accessDenied)
        #expect(acl.ace(at: 0).permission.sid.string == "S-1-5-18")
        #expect(acl.ace(at: 1).type == .accessAllowed)
        #expect(acl.ace(at: 1).permission.sid.string == "S-1-1-0")

    }


    // NOTE: `SetEntriesInAclW` takes the SID of a `TRUSTEE_IS_SID` trustee as is and never reads the
    // trustee type, which is what lets `WindowsExplicitAccess.Trustee` default the type to unknown.
    // Every other type, including ones that do not match the SID, must write the same ACL.
    @Test(
        arguments: [
            .user, .group, .domain, .alias, .wellKnownGroup, .deleted, .invalid, .computer
        ] as [WindowsExplicitAccess.TrusteeType]
    )
    func `Trustee type does not change the ACL built from the entries`(
        _ trusteeType: WindowsExplicitAccess.TrusteeType
    ) throws {

        let typedAcl = WindowsRawAcl(entries: [
            .init(
                permission: .writeData,
                accessMode: .denyAccess,
                trustee: .init(sid: .system, type: trusteeType)
            ),
            .init(
                permission: [.readData, .readAttributes],
                inheritance: .allSubItems,
                trustee: .init(sid: .everyone, type: trusteeType)
            )
        ])
        let untypedAcl = WindowsRawAcl(entries: [
            .init(permission: .writeData, accessMode: .denyAccess, trusteeSid: .system),
            .init(
                permission: [.readData, .readAttributes],
                inheritance: .allSubItems,
                trusteeSid: .everyone
            )
        ])

        Support.expectWindowsAcl(
            try Support.parseWindowsRawAcl(typedAcl),
            matches: try Support.parseWindowsRawAcl(untypedAcl)
        )

    }


    @Test
    func `Inheritance reaches the ACE flags`() {

        let acl = WindowsRawAcl(entries: [
            .init(permission: .readData, inheritance: .allSubItems, trustee: .everyone)
        ])

        let flags = acl.ace(at: 0).flags

        #expect(flags.contains(.objectInherit))
        #expect(flags.contains(.containerInherit))
        #expect(flags.contains(.inheritOnly) == false)

    }


    @Test
    func `addEntries preserves existing entries`() {

        var acl = WindowsRawAcl(entries: [
            .init(permission: .readData, trustee: .everyone)
        ])

        acl.addEntries([.init(permission: .delete, trustee: .administrators)])

        #expect(acl.aceCount == 2)

        let sidStrings = acl.map { $0.permission.sid.string }

        #expect(sidStrings.contains("S-1-1-0"))
        #expect(sidStrings.contains("S-1-5-32-544"))

    }


    @Test
    func `ACE size covers the header, the mask and the SID`() {

        let acl = WindowsRawAcl(entries: [
            .init(permission: .readData, trustee: .everyone)
        ])
        let everyoneSid = WindowsSid.everyone
        let sidLength = everyoneSid.withUnsafePSid { GetLengthSid($0) }

        // An allow ACE stores the SID in place of the trailing SidStart field.
        let expectedSize = MemoryLayout<ACCESS_ALLOWED_ACE>.size
            - MemoryLayout<DWORD>.size
            + Int(sidLength)

        #expect(acl.ace(at: 0).size == WORD(expectedSize))

    }


    @Test
    func `View detaches into an owning copy that outlives its ACL`() {

        let detached = {
            let acl = WindowsRawAcl(entries: [
                .init(permission: .readData, trustee: .everyone)
            ])
            return acl.view.detach()
        }()

        #expect(detached.aceCount == 1)
        #expect(detached.ace(at: 0).permission.sid.string == "S-1-1-0")

    }


    @Test
    func `View sees the same ACEs as its ACL`() {

        let acl = WindowsRawAcl(entries: [
            .init(permission: .readData, trustee: .everyone),
            .init(permission: .delete, trustee: .administrators)
        ])
        let view = acl.view

        #expect(view.revision == acl.revision)
        #expect(view.aceCount == acl.aceCount)
        #expect(view.ace(at: 0).permission.sid.string == acl.ace(at: 0).permission.sid.string)
        #expect(view.ace(at: 1).permission.sid.string == acl.ace(at: 1).permission.sid.string)

    }


    // NOTE: SDDL only builds the ACEs, of types that `WindowsExplicitAccess` cannot express; the
    // reads are what is tested. Object ACEs store only the GUIDs they carry, ahead of the SID, so
    // every GUID combination is listed. SDDL writes an object ACE without any GUID as the plain type.
    @Test(
        arguments: [
            ("D:(XA;;0x120089;;;WD;(Member_of {SID(BA)}))", .accessAllowedCallBack, .mappedGenericRead, "S-1-1-0"),
            ("D:(XD;;0x120089;;;BA;(Member_of {SID(BA)}))", .accessDeniedCallBack, .mappedGenericRead, "S-1-5-32-544"),
            ("D:(OA;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;;WD)", .accessAllowedObject, .readData, "S-1-1-0"),
            ("D:(OA;;CC;;bf967a86-0de6-11d0-a285-00aa003049e2;WD)", .accessAllowedObject, .readData, "S-1-1-0"),
            ("D:(OA;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;bf967a86-0de6-11d0-a285-00aa003049e2;BA)", .accessAllowedObject, .readData, "S-1-5-32-544"),
            ("D:(OD;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;;BA)", .accessDeniedObject, .readData, "S-1-5-32-544"),
            ("D:(ZA;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;;WD;(Member_of {SID(BA)}))", .accessAllowedCallBackObject, .readData, "S-1-1-0")
        ] as [(String, WindowsACEType, WindowsAccessMask, String)]
    )
    func `Type and permission support callback and object ACEs`(
        _ sddl: String,
        _ type: WindowsACEType,
        _ mask: WindowsAccessMask,
        _ sidString: String
    ) throws {

        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: sddl)

        #expect(descriptor.view.dacl.value?.aceCount == 1)

        if let dacl = descriptor.view.dacl.value {
            let ace = dacl.ace(at: 0)

            #expect(ace.type == type)
            #expect(ace.permission.mask == mask)
            #expect(ace.permission.sid.string == sidString)
        }

    }


    // NOTE: as above, SDDL only builds ACEs that `WindowsExplicitAccess` cannot express.
    @Test(
        arguments: [
            ("S:(AU;SA;0x120089;;;WD)", .systemAudit, .mappedGenericRead, "S-1-1-0"),
            ("S:(XU;SA;0x120089;;;WD;(Member_of {SID(BA)}))", .systemAuditCallBack, .mappedGenericRead, "S-1-1-0"),
            ("S:(OU;SA;CC;bf967aba-0de6-11d0-a285-00aa003049e2;bf967a86-0de6-11d0-a285-00aa003049e2;BA)", .systemAuditObject, .readData, "S-1-5-32-544"),
            ("S:(ML;;NW;;;LW)", .systemMandatoryLabel, .init(rawValue: DWORD(SYSTEM_MANDATORY_LABEL_NO_WRITE_UP)), "S-1-16-4096"),
            ("S:(FL;;0x81;;;WD;(Member_of {SID(BA)}))", .systemAccessFilter, [.readData, .readAttributes], "S-1-1-0"),
            ("S:(TL;;0x20003;;;S-1-19-512-8192)", .systemProcessTrustLabel, [.readData, .writeData, .readControl], "S-1-19-512-8192"),
            ("S:(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))", .systemResourceAttribute, [], "S-1-1-0"),
            ("S:(SP;;;;;S-1-17-1)", .systemScopedPolicyId, [], "S-1-17-1")
        ] as [(String, WindowsACEType, WindowsAccessMask, String)]
    )
    func `Type and permission support audit, label and other SACL-only ACEs`(
        _ sddl: String,
        _ type: WindowsACEType,
        _ mask: WindowsAccessMask,
        _ sidString: String
    ) throws {

        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: sddl)

        #expect(descriptor.view.sacl.value?.aceCount == 1)

        if let sacl = descriptor.view.sacl.value {
            let ace = sacl.ace(at: 0)

            #expect(ace.type == type)
            #expect(ace.permission.mask == mask)
            #expect(ace.permission.sid.string == sidString)
        }

    }


    // NOTE: object ACEs are only valid in an `ACL_REVISION_DS` ACL, so appending one to a new
    // ACL (which starts at `ACL_REVISION`) must raise its revision; other types leave it as is.
    @Test(
        arguments: [
            ("D:(XA;;0x120089;;;WD;(Member_of {SID(BA)}))", BYTE(ACL_REVISION)),
            ("D:(OA;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;;WD)", BYTE(ACL_REVISION_DS)),
            ("D:(ZA;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;;WD;(Member_of {SID(BA)}))", BYTE(ACL_REVISION_DS))
        ] as [(String, BYTE)]
    )
    func `Appending an ACE raises the ACL revision its type needs`(_ sddl: String, _ revision: BYTE) throws {

        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: sddl)
        var acl = WindowsRawAcl()

        if let dacl = descriptor.view.dacl.value {
            acl.appendAce(dacl.ace(at: 0))
        }

        #expect(acl.aceCount == 1)
        #expect(acl.revision == revision)
        acl.withUnsafePACL { aclPointer in
            #expect(IsValidAcl(aclPointer))
        }

    }

}

#endif
