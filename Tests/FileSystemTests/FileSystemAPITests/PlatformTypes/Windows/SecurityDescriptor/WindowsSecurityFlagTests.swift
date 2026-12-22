import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("Security flags")
    struct WindowsSecurityFlagTests {}

}



#if canImport(WinSDK)

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityFlagTests {

    // NOTE: Windows gives several access bits two names, one for files and one for
    // directories, so the pairs below deliberately share a raw value.
    @Test(
        arguments: [
            (.readData, ACCESS_MASK(FILE_READ_DATA)),
            (.listDirectory, ACCESS_MASK(FILE_LIST_DIRECTORY)),
            (.writeData, ACCESS_MASK(FILE_WRITE_DATA)),
            (.addFile, ACCESS_MASK(FILE_ADD_FILE)),
            (.appendData, ACCESS_MASK(FILE_APPEND_DATA)),
            (.addSubdirectory, ACCESS_MASK(FILE_ADD_SUBDIRECTORY)),
            (.readExtendedAttrs, ACCESS_MASK(FILE_READ_EA)),
            (.writeExtendedAttrs, ACCESS_MASK(FILE_WRITE_EA)),
            (.execute, ACCESS_MASK(FILE_EXECUTE)),
            (.traverse, ACCESS_MASK(FILE_TRAVERSE)),
            (.deleteChild, ACCESS_MASK(FILE_DELETE_CHILD)),
            (.readAttributes, ACCESS_MASK(FILE_READ_ATTRIBUTES)),
            (.writeAttributes, ACCESS_MASK(FILE_WRITE_ATTRIBUTES)),
            (.delete, ACCESS_MASK(DELETE)),
            (.readControl, ACCESS_MASK(READ_CONTROL)),
            (.writeDAC, ACCESS_MASK(WRITE_DAC)),
            (.writeOwner, ACCESS_MASK(WRITE_OWNER)),
            (.synchronize, ACCESS_MASK(SYNCHRONIZE)),
            (.accessSystemSecurity, ACCESS_MASK(ACCESS_SYSTEM_SECURITY)),
            (.genericRead, ACCESS_MASK(GENERIC_READ)),
            (.genericWrite, ACCESS_MASK(GENERIC_WRITE)),
            (.genericExecute, ACCESS_MASK(GENERIC_EXECUTE)),
            (.genericAll, ACCESS_MASK(GENERIC_ALL)),
            (.mappedGenericRead, ACCESS_MASK(FILE_GENERIC_READ)),
            (.mappedGenericWrite, ACCESS_MASK(FILE_GENERIC_WRITE)),
            (.mappedGenericExecute, ACCESS_MASK(FILE_GENERIC_EXECUTE))
        ] as [(WindowsAccessMask, ACCESS_MASK)]
    )
    func `Access mask flags map to native flags`(_ mask: WindowsAccessMask, _ rawValue: ACCESS_MASK) {

        #expect(mask.rawValue == rawValue)

    }


    @Test(
        arguments: [
            (.objectInherit, BYTE(OBJECT_INHERIT_ACE)),
            (.containerInherit, BYTE(CONTAINER_INHERIT_ACE)),
            (.noPropagateInherit, BYTE(NO_PROPAGATE_INHERIT_ACE)),
            (.inheritOnly, BYTE(INHERIT_ONLY_ACE)),
            (.inherited, BYTE(INHERITED_ACE)),
            (.successfulAccess, BYTE(SUCCESSFUL_ACCESS_ACE_FLAG)),
            (.failedAccess, BYTE(FAILED_ACCESS_ACE_FLAG))
        ] as [(WindowsACEFlags, BYTE)]
    )
    func `ACE flags map to native flags`(_ flags: WindowsACEFlags, _ rawValue: BYTE) {

        #expect(flags.rawValue == rawValue)

    }


    @Test(
        arguments: [
            (.accessAllowed, BYTE(ACCESS_ALLOWED_ACE_TYPE)),
            (.accessAllowedCallBack, BYTE(ACCESS_ALLOWED_CALLBACK_ACE_TYPE)),
            (.accessAllowedCallBackObject, BYTE(ACCESS_ALLOWED_CALLBACK_OBJECT_ACE_TYPE)),
            (.accessAllowedCompound, BYTE(ACCESS_ALLOWED_COMPOUND_ACE_TYPE)),
            (.accessAllowedObject, BYTE(ACCESS_ALLOWED_OBJECT_ACE_TYPE)),
            (.accessDenied, BYTE(ACCESS_DENIED_ACE_TYPE)),
            (.accessDeniedCallBack, BYTE(ACCESS_DENIED_CALLBACK_ACE_TYPE)),
            (.accessDeniedCallBackObject, BYTE(ACCESS_DENIED_CALLBACK_OBJECT_ACE_TYPE)),
            (.accessDeniedObject, BYTE(ACCESS_DENIED_OBJECT_ACE_TYPE)),
            (.systemAlarm, BYTE(SYSTEM_ALARM_ACE_TYPE)),
            (.systemAlarmCallBack, BYTE(SYSTEM_ALARM_CALLBACK_ACE_TYPE)),
            (.systemAlarmCallBackObject, BYTE(SYSTEM_ALARM_CALLBACK_OBJECT_ACE_TYPE)),
            (.systemAlarmObject, BYTE(SYSTEM_ALARM_OBJECT_ACE_TYPE)),
            (.systemAudit, BYTE(SYSTEM_AUDIT_ACE_TYPE)),
            (.systemAuditCallBack, BYTE(SYSTEM_AUDIT_CALLBACK_ACE_TYPE)),
            (.systemAuditCallBackObject, BYTE(SYSTEM_AUDIT_CALLBACK_OBJECT_ACE_TYPE)),
            (.systemAuditObject, BYTE(SYSTEM_AUDIT_OBJECT_ACE_TYPE)),
            (.systemAccessFilter, BYTE(SYSTEM_ACCESS_FILTER_ACE_TYPE)),
            (.systemMandatoryLabel, BYTE(SYSTEM_MANDATORY_LABEL_ACE_TYPE)),
            (.systemProcessTrustLabel, BYTE(SYSTEM_PROCESS_TRUST_LABEL_ACE_TYPE)),
            (.systemResourceAttribute, BYTE(SYSTEM_RESOURCE_ATTRIBUTE_ACE_TYPE)),
            (.systemScopedPolicyId, BYTE(SYSTEM_SCOPED_POLICY_ID_ACE_TYPE))
        ] as [(WindowsACEType, BYTE)]
    )
    func `ACE types round trip through the native type`(_ type: WindowsACEType, _ rawValue: BYTE) {

        #expect(type.rawValue == rawValue)
        #expect(WindowsACEType(rawValue: rawValue) == type)

    }


    // NOTE: `SACL_SECURITY_INFORMATION` covers every SACL type except those with their own
    // `SECURITY_INFORMATION` bit, so a type Windows adds later counts as an audit entry.
    @Test(
        arguments: [
            (.systemAudit, true),
            (.systemAuditCallBack, true),
            (.systemAuditCallBackObject, true),
            (.systemAuditObject, true),
            (.systemAlarm, true),
            (.systemAlarmCallBack, true),
            (.systemAlarmCallBackObject, true),
            (.systemAlarmObject, true),
            (.accessAllowed, true),
            (.accessAllowedCallBack, true),
            (.accessAllowedCallBackObject, true),
            (.accessAllowedCompound, true),
            (.accessAllowedObject, true),
            (.accessDenied, true),
            (.accessDeniedCallBack, true),
            (.accessDeniedCallBackObject, true),
            (.accessDeniedObject, true),
            (.init(rawValue: 0x7F), true),
            (.systemMandatoryLabel, false),
            (.systemResourceAttribute, false),
            (.systemScopedPolicyId, false),
            (.systemProcessTrustLabel, false),
            (.systemAccessFilter, false)
        ] as [(WindowsACEType, Bool)]
    )
    func `ACE types tell whether the audit entries of a SACL include them`(
        _ type: WindowsACEType,
        _ isAuditEntry: Bool
    ) {

        #expect(type.isAuditEntry == isAuditEntry)

    }

}

#else

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityFlagTests {

    @Test(
        arguments: [
            [], .init(), .readData, .listDirectory, .writeData, .addFile, .appendData, .addSubdirectory,
            .readExtendedAttrs, .writeExtendedAttrs, .execute, .traverse, .deleteChild, .readAttributes,
            .writeAttributes, .delete, .readControl, .writeDAC, .writeOwner, .synchronize,
            .accessSystemSecurity, .genericRead, .genericWrite, .genericExecute, .genericAll,
            .mappedGenericRead, .mappedGenericWrite, .mappedGenericExecute
        ] as [WindowsAccessMask]
    )
    func `Access mask members hold no rights on non-Windows platforms`(_ member: WindowsAccessMask) {

        let empty = [] as WindowsAccessMask
        let combined = [.readData, .writeData] as WindowsAccessMask

        #expect(!member.contains(member))
        #expect(!member.contains(anyOf: member))
        #expect(!member.contains(empty))
        #expect(!member.contains(anyOf: empty))
        #expect(!empty.contains(member))
        #expect(!empty.contains(anyOf: member))
        #expect(!combined.contains(member))
        #expect(!combined.contains(anyOf: member))

    }


    @Test
    func `Combining and mutating an access mask keeps no rights on non-Windows platforms`() {

        var mask: WindowsAccessMask = [.readData, .writeData]
        mask.formUnion(.genericAll)
        mask.subtract(.readData)

        #expect(!mask.union(.delete).contains(.delete))
        #expect(!mask.intersection(.writeData).contains(.writeData))
        #expect(!mask.subtracting(.readData).contains(.writeData))
        #expect(!mask.contains(.genericAll))
        #expect(!mask.contains(anyOf: [.readData, .writeData, .genericAll]))

    }


    @Test(arguments: [[], .init(), .genericAll, [.readData, .writeData]] as [WindowsAccessMask])
    func `Access mask description is empty brackets on non-Windows platforms`(_ mask: WindowsAccessMask) {

        #expect(mask.description == "[]")

    }

}

#endif
