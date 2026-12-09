#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib


private typealias Members = FileOperationOptions.WindowsSecurityInfoMembers
private typealias Flags = FileOperationOptions.WindowsSecurityInfoFlags



extension FileSystemAPITests.MetadataTests {

    @Suite("Windows security info flags")
    struct WindowsSecurityInfoFlagTests {}

}



extension FileSystemAPITests.MetadataTests.WindowsSecurityInfoFlagTests {

    @Test(
        arguments: [
            (.owner, DWORD(OWNER_SECURITY_INFORMATION)),
            (.group, DWORD(GROUP_SECURITY_INFORMATION)),
            (.dacl, DWORD(DACL_SECURITY_INFORMATION)),
            (.auditEntries, DWORD(SACL_SECURITY_INFORMATION)),
            (.mandatoryLabel, DWORD(LABEL_SECURITY_INFORMATION)),
            (.resourceAttributes, DWORD(ATTRIBUTE_SECURITY_INFORMATION)),
            (.scopedPolicyId, DWORD(SCOPE_SECURITY_INFORMATION)),
            (.processTrustLabel, DWORD(PROCESS_TRUST_LABEL_SECURITY_INFORMATION)),
            (.accessFilters, DWORD(ACCESS_FILTER_SECURITY_INFORMATION))
        ] as [(Members, DWORD)]
    )
    func `Query members map to native security information`(
        _ member: FileOperationOptions.WindowsSecurityInfoMembers,
        _ rawValue: DWORD
    ) {

        #expect(member.rawValue == rawValue)

    }


    @Test
    func `Member sets hold every member, or all but the audit entries`() {

        #expect(
            Members.all == [
                .owner,
                .group,
                .dacl,
                .auditEntries,
                .mandatoryLabel,
                .resourceAttributes,
                .scopedPolicyId,
                .processTrustLabel,
                .accessFilters
            ]
        )
        #expect(
            Members.allExceptAuditEntries == [
                .owner,
                .group,
                .dacl,
                .mandatoryLabel,
                .resourceAttributes,
                .scopedPolicyId,
                .processTrustLabel,
                .accessFilters
            ]
        )

    }


    @Test(
        arguments: [
            ([], []),
            (.owner, .readControl),
            (.mandatoryLabel, .readControl),
            (.resourceAttributes, .readControl),
            (.scopedPolicyId, .readControl),
            (.processTrustLabel, .readControl),
            (.accessFilters, .readControl),
            (
                [
                    .owner,
                    .group,
                    .dacl,
                    .mandatoryLabel,
                    .resourceAttributes,
                    .scopedPolicyId,
                    .processTrustLabel,
                    .accessFilters
                ],
                .readControl
            ),
            (.auditEntries, [.readControl, .accessSystemSecurity]),
            ([.dacl, .auditEntries], [.readControl, .accessSystemSecurity])
        ] as [(Flags, WindowsAccessMask)]
    )
    func `Querying needs read control, and access system security for the audit entries`(
        _ flags: FileOperationOptions.WindowsSecurityInfoFlags,
        _ access: WindowsAccessMask
    ) {

        #expect(flags.accessRequiredToQuery == access)

    }


    // NOTE: except for the owner and group alone, `SetSecurityInfo` reads the current security
    // descriptor and the attributes of the item, which tell whether it updates a subtree; any SACL
    // protection modifier needs access to the whole SACL.
    @Test(
        arguments: [
            (.owner, .writeOwner, .writeOwner),
            (.group, .writeOwner, .writeOwner),
            ([.owner, .group], .writeOwner, .writeOwner),
            (.mandatoryLabel, .writeOwner, [.writeOwner, .readControl, .readAttributes]),
            (.dacl, .writeDAC, [.writeDAC, .readControl, .readAttributes]),
            (.resourceAttributes, .writeDAC, [.writeDAC, .readControl, .readAttributes]),
            (.accessFilters, .writeDAC, [.writeDAC, .readControl, .readAttributes]),
            (
                .auditEntries,
                .accessSystemSecurity,
                [.accessSystemSecurity, .readControl, .readAttributes]
            ),
            (
                .scopedPolicyId,
                .accessSystemSecurity,
                [.accessSystemSecurity, .readControl, .readAttributes]
            ),
            ([.dacl, .protectedDacl], .writeDAC, [.writeDAC, .readControl, .readAttributes]),
            ([.dacl, .unprotectedDacl], .writeDAC, [.writeDAC, .readControl, .readAttributes]),
            (
                [.mandatoryLabel, .protectedSacl],
                .writeOwner,
                [.writeOwner, .readControl, .readAttributes, .accessSystemSecurity]
            ),
            (
                [.resourceAttributes, .unprotectedSacl],
                .writeDAC,
                [.writeDAC, .readControl, .readAttributes, .accessSystemSecurity]
            ),
            (
                [.owner, .dacl],
                [.writeOwner, .writeDAC],
                [.writeOwner, .writeDAC, .readControl, .readAttributes]
            )
        ] as [(Flags, WindowsAccessMask, WindowsAccessMask)]
    )
    func `Updating needs the access of each updated member`(
        _ flags: FileOperationOptions.WindowsSecurityInfoFlags,
        _ kernelObjectSecurityAccess: WindowsAccessMask,
        _ securityInfoAccess: WindowsAccessMask
    ) {

        #expect(flags.accessRequiredBySetKernelObjectSecurity == kernelObjectSecurityAccess)
        #expect(flags.accessRequiredBySetSecurityInfo == securityInfoAccess)

    }

}

#endif
