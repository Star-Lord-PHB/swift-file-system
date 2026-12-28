#if canImport(WinSDK)

import PlatformCLib



/// Members of a Windows security descriptor to query
///
/// The SACL holds six kinds of entries that Windows reads separately: the audit entries, the mandatory label, the
/// resource attributes, the scoped policy ID, the process trust label and the access filters. The SACL of a
/// security descriptor queried with any of them only holds the entries of the queried kinds.
public struct WindowsSecurityInfoMembers: Sendable, OptionSet {
    public let rawValue: DWORD
    public init(rawValue: DWORD) {
        self.rawValue = rawValue
    }
    private init(_ flags: WindowsSecurityInfoFlags) {
        self.init(rawValue: flags.rawValue)
    }
    /// Owner of the file
    public static var owner: Self { .init(.owner) }
    /// Group of the file
    public static var group: Self { .init(.group) }
    /// DACL of the file
    public static var dacl: Self { .init(.dacl) }
    /// Audit entries in the SACL of the file
    ///
    /// Querying them requires `SeSecurityPrivilege`.
    public static var auditEntries: Self { .init(.auditEntries) }
    /// Mandatory label in the SACL of the file
    public static var mandatoryLabel: Self { .init(.mandatoryLabel) }
    /// Resource attributes in the SACL of the file
    public static var resourceAttributes: Self { .init(.resourceAttributes) }
    /// Scoped policy ID in the SACL of the file
    public static var scopedPolicyId: Self { .init(.scopedPolicyId) }
    /// Process trust label in the SACL of the file
    public static var processTrustLabel: Self { .init(.processTrustLabel) }
    /// Access filters in the SACL of the file
    public static var accessFilters: Self { .init(.accessFilters) }
    /// All members of the security descriptor
    public static var all: Self { [.allExceptAuditEntries, .auditEntries] }
    /// All members of the security descriptor except the audit entries, i.e. all members that `READ_CONTROL`
    /// alone can query
    public static var allExceptAuditEntries: Self {
        [
            .owner, .group, .dacl, .mandatoryLabel, .resourceAttributes, .scopedPolicyId, .processTrustLabel,
            .accessFilters,
        ]
    }
    /// The `SECURITY_INFORMATION` that queries these members
    package var securityInfoFlags: WindowsSecurityInfoFlags {
        .init(rawValue: rawValue)
    }
}



extension WindowsSecurityInfoMembers: CustomStringConvertible {

    public var description: String {
        let allWithName = [
            (.owner, "owner"),
            (.group, "group"),
            (.dacl, "dacl"),
            (.auditEntries, "auditEntries"),
            (.mandatoryLabel, "mandatoryLabel"),
            (.resourceAttributes, "resourceAttributes"),
            (.scopedPolicyId, "scopedPolicyId"),
            (.processTrustLabel, "processTrustLabel"),
            (.accessFilters, "accessFilters"),
        ] as [(Self, StaticString)]
        let names = allWithName
            .compactMap { member, name in
                self.contains(member) ? name.description : nil
            }
            .joined(separator: ", ")
        return "0x\(String(rawValue, radix: 16)) [\(names)]"
    }

}



/// The `SECURITY_INFORMATION` passed to the Win32 security APIs, which mixes the members to query or update with
/// write-only modifiers
package struct WindowsSecurityInfoFlags: Sendable, OptionSet {
    package let rawValue: DWORD
    package init(rawValue: DWORD) {
        self.rawValue = rawValue
    }
    /// `OWNER_SECURITY_INFORMATION`
    package static var owner: Self { .init(rawValue: DWORD(OWNER_SECURITY_INFORMATION)) }
    /// `GROUP_SECURITY_INFORMATION`
    package static var group: Self { .init(rawValue: DWORD(GROUP_SECURITY_INFORMATION)) }
    /// `DACL_SECURITY_INFORMATION`
    package static var dacl: Self { .init(rawValue: DWORD(DACL_SECURITY_INFORMATION)) }
    /// `SACL_SECURITY_INFORMATION`
    package static var auditEntries: Self { .init(rawValue: DWORD(SACL_SECURITY_INFORMATION)) }
    /// `LABEL_SECURITY_INFORMATION`
    package static var mandatoryLabel: Self { .init(rawValue: DWORD(LABEL_SECURITY_INFORMATION)) }
    /// `ATTRIBUTE_SECURITY_INFORMATION`
    package static var resourceAttributes: Self { .init(rawValue: DWORD(ATTRIBUTE_SECURITY_INFORMATION)) }
    /// `SCOPE_SECURITY_INFORMATION`
    package static var scopedPolicyId: Self { .init(rawValue: DWORD(SCOPE_SECURITY_INFORMATION)) }
    /// `PROCESS_TRUST_LABEL_SECURITY_INFORMATION`
    package static var processTrustLabel: Self { .init(rawValue: DWORD(PROCESS_TRUST_LABEL_SECURITY_INFORMATION)) }
    /// `ACCESS_FILTER_SECURITY_INFORMATION`
    package static var accessFilters: Self { .init(rawValue: DWORD(ACCESS_FILTER_SECURITY_INFORMATION)) }
    /// `PROTECTED_DACL_SECURITY_INFORMATION`
    package static var protectedDacl: Self { .init(rawValue: DWORD(PROTECTED_DACL_SECURITY_INFORMATION)) }
    /// `UNPROTECTED_DACL_SECURITY_INFORMATION`
    package static var unprotectedDacl: Self { .init(rawValue: DWORD(UNPROTECTED_DACL_SECURITY_INFORMATION)) }
    /// `PROTECTED_SACL_SECURITY_INFORMATION`
    package static var protectedSacl: Self { .init(rawValue: DWORD(PROTECTED_SACL_SECURITY_INFORMATION)) }
    /// `UNPROTECTED_SACL_SECURITY_INFORMATION`
    package static var unprotectedSacl: Self { .init(rawValue: DWORD(UNPROTECTED_SACL_SECURITY_INFORMATION)) }

    /// The access a handle needs for querying these members with `GetSecurityInfo` or `GetKernelObjectSecurity`
    package var accessRequiredToQuery: WindowsAccessMask {
        // `GetKernelObjectSecurity` needs READ_CONTROL for every member except the audit entries, and
        // `GetSecurityInfo` needs it even for those.
        var access = [] as WindowsAccessMask
        if !self.isEmpty { access.insert(.readControl) }
        if self.contains(.auditEntries) { access.insert(.accessSystemSecurity) }
        return access
    }

    /// The access a handle needs for updating these members with `SetKernelObjectSecurity`, which is also what
    /// `SetFileSecurityW` asks for
    ///
    /// The process trust label is left out, since Windows refuses to update it.
    package var accessRequiredBySetKernelObjectSecurity: WindowsAccessMask {
        var access = [] as WindowsAccessMask
        if !self.isDisjoint(with: [.owner, .group, .mandatoryLabel]) { access.insert(.writeOwner) }
        if !self.isDisjoint(with: [.dacl, .resourceAttributes, .accessFilters]) { access.insert(.writeDAC) }
        if !self.isDisjoint(with: [.auditEntries, .scopedPolicyId]) { access.insert(.accessSystemSecurity) }
        return access
    }

    /// The access a handle needs for updating these members with `SetSecurityInfo`, which is also what
    /// `SetNamedSecurityInfoW` asks for
    package var accessRequiredBySetSecurityInfo: WindowsAccessMask {
        var access = self.accessRequiredBySetKernelObjectSecurity
        // Except for an update of the owner and group alone, `SetSecurityInfo` reads the current security
        // descriptor to merge the inherited entries. Updating the mandatory label of a directory without
        // FILE_READ_ATTRIBUTES also silently skips its subtree. The other members pass their entries on without
        // it, but it is asked for along with them anyway, as an open of the path always holds it.
        let saclAndDaclFlags = [
            .dacl, .auditEntries, .mandatoryLabel, .resourceAttributes, .scopedPolicyId, .accessFilters,
        ] as Self
        if !self.isDisjoint(with: saclAndDaclFlags) {
            access.formUnion([.readControl, .readAttributes])
        }
        // Updating the protection of the SACL requires ACCESS_SYSTEM_SECURITY whichever kind of SACL entries is
        // updated along with it.
        if !self.isDisjoint(with: [.protectedSacl, .unprotectedSacl]) {
            access.formUnion([.readControl, .accessSystemSecurity])
        }
        return access
    }
}

#endif
