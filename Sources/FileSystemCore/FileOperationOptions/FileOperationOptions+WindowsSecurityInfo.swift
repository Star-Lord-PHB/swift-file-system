#if canImport(WinSDK)

import PlatformCLib



extension FileOperationOptions {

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
        public static let owner: Self = .init(.owner)
        /// Group of the file
        public static let group: Self = .init(.group)
        /// DACL of the file
        public static let dacl: Self = .init(.dacl)
        /// Audit entries in the SACL of the file
        ///
        /// Querying them requires `SeSecurityPrivilege`.
        public static let auditEntries: Self = .init(.auditEntries)
        /// Mandatory label in the SACL of the file
        public static let mandatoryLabel: Self = .init(.mandatoryLabel)
        /// Resource attributes in the SACL of the file
        public static let resourceAttributes: Self = .init(.resourceAttributes)
        /// Scoped policy ID in the SACL of the file
        public static let scopedPolicyId: Self = .init(.scopedPolicyId)
        /// Process trust label in the SACL of the file
        public static let processTrustLabel: Self = .init(.processTrustLabel)
        /// Access filters in the SACL of the file
        public static let accessFilters: Self = .init(.accessFilters)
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


    /// How to update the security descriptor of a file on Windows
    ///
    /// Only the members not left as `nil` / `.noChange` are written. The kinds of entries in the SACL are updated
    /// separately, and the kinds left as `.noChange` are kept. There is no member for the process trust label, since
    /// Windows refuses to update it.
    ///
    /// Updating any member except the owner and group of a directory also updates the inherited entries of that kind
    /// in the whole subtree.
    public struct WindowsSecurityInfoUpdateRequest: ~Escapable, Sendable {
        /// The new owner, or `nil` to leave it unchanged
        ///
        /// Updating it requires `WRITE_OWNER`.
        public var owner: PlatformIdentity?
        /// The new group, or `nil` to leave it unchanged
        ///
        /// Updating it requires `WRITE_OWNER`.
        public var group: PlatformIdentity?
        /// How to update the DACL
        ///
        /// Updating it requires `WRITE_DAC`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
        public var dacl: WindowsDaclUpdateRequest
        /// How to update the audit entries in the SACL, and the protection of the SACL
        ///
        /// Updating them requires `ACCESS_SYSTEM_SECURITY`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`, and thus
        /// `SeSecurityPrivilege`.
        public var auditEntries: WindowsAuditEntriesUpdateRequest
        /// How to update the mandatory label in the SACL
        ///
        /// Updating it requires `WRITE_OWNER`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
        public var mandatoryLabel: WindowsMandatoryLabelUpdateRequest
        /// How to update the resource attributes in the SACL
        ///
        /// Updating them requires `WRITE_DAC`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
        public var resourceAttributes: WindowsSaclEntriesUpdateRequest
        /// How to update the scoped policy ID in the SACL
        ///
        /// Updating it requires `ACCESS_SYSTEM_SECURITY`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`, and thus
        /// `SeSecurityPrivilege`.
        public var scopedPolicyId: WindowsSaclEntriesUpdateRequest
        /// How to update the access filters in the SACL
        ///
        /// Updating them requires `WRITE_DAC`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
        public var accessFilters: WindowsSaclEntriesUpdateRequest

        /// Creates a request that updates the given members and leaves the rest unchanged.
        @_lifetime(copy dacl, copy auditEntries, copy resourceAttributes, copy scopedPolicyId, copy accessFilters)
        public init(
            owner: PlatformIdentity? = nil,
            group: PlatformIdentity? = nil,
            dacl: WindowsDaclUpdateRequest = .noChange,
            auditEntries: WindowsAuditEntriesUpdateRequest = .noChange,
            mandatoryLabel: WindowsMandatoryLabelUpdateRequest = .noChange,
            resourceAttributes: WindowsSaclEntriesUpdateRequest = .noChange,
            scopedPolicyId: WindowsSaclEntriesUpdateRequest = .noChange,
            accessFilters: WindowsSaclEntriesUpdateRequest = .noChange
        ) {
            self.owner = owner
            self.group = group
            self.dacl = dacl
            self.auditEntries = auditEntries
            self.mandatoryLabel = mandatoryLabel
            self.resourceAttributes = resourceAttributes
            self.scopedPolicyId = scopedPolicyId
            self.accessFilters = accessFilters
        }
    }


    /// Whether a Windows ACL inherits entries from the parent directory
    public enum WindowsAclProtectionUpdateRequest: Sendable {
        /// Keep the current protection
        case noChange
        /// Stop inheriting entries from the parent directory
        ///
        /// The inherited entries in the provided ACL are kept as explicit entries and the other inherited entries
        /// are removed.
        case protected
        /// Inherit entries from the parent directory again, in addition to the entries in the provided ACL
        ///
        /// For the SACL, only the inherited audit entries come back at once.
        ///
        /// - Seealso: ``WindowsAuditEntriesUpdateRequest``
        case unprotected
    }


    /// How to update the DACL of a file on Windows
    public enum WindowsDaclUpdateRequest: ~Escapable, Sendable {
        /// Do not change the DACL
        case noChange
        /// Replace the DACL with the provided one
        ///
        /// Unless the DACL ends up protected, Windows drops the inherited entries in the provided ACL and recomputes
        /// them from the parent directory.
        case replace(WindowsRawAcl.View, protection: WindowsAclProtectionUpdateRequest = .noChange)
        /// Make the DACL a NULL ACL, which grants everyone full access
        case null

        /// Replace the DACL with the provided one
        @_lifetime(borrow acl)
        public static func replace(
            _ acl: borrowing WindowsRawAcl, 
            protection: WindowsAclProtectionUpdateRequest = .noChange
        ) -> Self {
            .replace(acl.view, protection: protection)
        }
    }


    /// How to update the audit entries in the SACL of a file on Windows, and the protection of the SACL
    ///
    /// Windows keeps a single protection state for the whole SACL, which is updated along with the audit entries:
    /// - Besides the audit entries, a protected SACL also stops the file from receiving the mandatory label of the
    ///   parent directory: a label inherited earlier is removed once the parent directory changes its label. The
    ///   resource attributes, the scoped policy ID and the access filters are inherited regardless of the protection.
    /// - Unprotecting the SACL only brings back the inherited audit entries. A label removed while the SACL was
    ///   protected stays removed until the label is written again.
    /// - The protection cannot be updated without the audit entries. To keep them, pass the SACL of a security
    ///   descriptor queried with ``WindowsSecurityInfoMembers/auditEntries`` to `.replace(_:protection:)`.
    public enum WindowsAuditEntriesUpdateRequest: ~Escapable, Sendable {
        /// Do not change the audit entries and the protection of the SACL
        case noChange
        /// Replace the audit entries with those in the provided ACL
        ///
        /// Entries of other kinds in the provided ACL are ignored, so the SACL of a queried security descriptor can be
        /// passed as is, and an ACL without audit entries removes all of them. Unless the SACL ends up protected,
        /// Windows drops the inherited audit entries in the provided ACL and recomputes them from the parent
        /// directory.
        case replace(WindowsRawAcl.View, protection: WindowsAclProtectionUpdateRequest = .noChange)

        /// Replace the audit entries with those in the provided ACL
        @_lifetime(borrow acl)
        public static func replace(
            _ acl: borrowing WindowsRawAcl, 
            protection: WindowsAclProtectionUpdateRequest = .noChange
        ) -> Self {
            .replace(acl.view, protection: protection)
        }

        /// Remove all audit entries and keep the protection of the SACL, i.e. replace them with an empty ACL
        ///
        /// Unless the SACL is protected, Windows recomputes the inherited audit entries from the parent directory.
        public static var removeAll: Self {
            @_lifetime(immortal)
            get { .replace(.immortalEmptyAcl) }
        }

        /// Remove all audit entries and update the protection of the SACL, i.e. replace them with an empty ACL
        ///
        /// Unless the SACL ends up protected, Windows recomputes the inherited audit entries from the parent directory.
        @_lifetime(immortal)
        public static func removeAll(protection: WindowsAclProtectionUpdateRequest) -> Self {
            .replace(.immortalEmptyAcl, protection: protection)
        }
    }


    /// How to update the resource attributes, scoped policy ID or access filters in the SACL of a file on Windows
    ///
    /// Unlike the audit entries, these entries are inherited from the parent directory regardless of the protection
    /// of the SACL.
    public enum WindowsSaclEntriesUpdateRequest: ~Escapable, Sendable {
        /// Do not change the entries
        case noChange
        /// Replace the entries with those of the same kind in the provided ACL
        ///
        /// Entries of other kinds in the provided ACL are ignored, so the SACL of a queried security descriptor can be
        /// passed as is, and an ACL without entries of the kind removes all of them. Windows drops the inherited
        /// entries in the provided ACL and recomputes them from the parent directory.
        case replace(WindowsRawAcl.View)

        /// Replace the entries with those of the same kind in the provided ACL
        @_lifetime(borrow acl)
        public static func replace(_ acl: borrowing WindowsRawAcl) -> Self {
            .replace(acl.view)
        }

        /// Remove all entries, i.e. replace them with an empty ACL
        ///
        /// Windows recomputes the inherited entries from the parent directory.
        public static var removeAll: Self {
            @_lifetime(immortal)
            get { .replace(.immortalEmptyAcl) }
        }
    }


    /// How to update the mandatory label in the SACL of a file on Windows
    ///
    /// The label cannot be raised above the integrity level of the caller.
    public enum WindowsMandatoryLabelUpdateRequest: Sendable {
        /// Do not change the label
        case noChange
        /// Set the label, which takes precedence over the label inherited from the parent directory
        ///
        /// The label is always written as set on the file itself, even if its ``WindowsMandatoryLabel/inheritance``
        /// contains ``WindowsACEFlags/inherited``.
        case set(WindowsMandatoryLabel)
        /// Remove the label set on the file itself
        ///
        /// Unless the SACL is protected, Windows recomputes the label inherited from the parent directory.
        case remove
    }


    /// The `SECURITY_INFORMATION` passed to the Win32 security APIs, which mixes the members to query or update with
    /// write-only modifiers
    package struct WindowsSecurityInfoFlags: Sendable, OptionSet {
        package let rawValue: DWORD
        package init(rawValue: DWORD) {
            self.rawValue = rawValue
        }
        /// `OWNER_SECURITY_INFORMATION`
        package static let owner: Self = .init(rawValue: DWORD(OWNER_SECURITY_INFORMATION))
        /// `GROUP_SECURITY_INFORMATION`
        package static let group: Self = .init(rawValue: DWORD(GROUP_SECURITY_INFORMATION))
        /// `DACL_SECURITY_INFORMATION`
        package static let dacl: Self = .init(rawValue: DWORD(DACL_SECURITY_INFORMATION))
        /// `SACL_SECURITY_INFORMATION`
        package static let auditEntries: Self = .init(rawValue: DWORD(SACL_SECURITY_INFORMATION))
        /// `LABEL_SECURITY_INFORMATION`
        package static let mandatoryLabel: Self = .init(rawValue: DWORD(LABEL_SECURITY_INFORMATION))
        /// `ATTRIBUTE_SECURITY_INFORMATION`
        package static let resourceAttributes: Self = .init(rawValue: DWORD(ATTRIBUTE_SECURITY_INFORMATION))
        /// `SCOPE_SECURITY_INFORMATION`
        package static let scopedPolicyId: Self = .init(rawValue: DWORD(SCOPE_SECURITY_INFORMATION))
        /// `PROCESS_TRUST_LABEL_SECURITY_INFORMATION`
        package static let processTrustLabel: Self = .init(rawValue: DWORD(PROCESS_TRUST_LABEL_SECURITY_INFORMATION))
        /// `ACCESS_FILTER_SECURITY_INFORMATION`
        package static let accessFilters: Self = .init(rawValue: DWORD(ACCESS_FILTER_SECURITY_INFORMATION))
        /// `PROTECTED_DACL_SECURITY_INFORMATION`
        package static let protectedDacl: Self = .init(rawValue: DWORD(PROTECTED_DACL_SECURITY_INFORMATION))
        /// `UNPROTECTED_DACL_SECURITY_INFORMATION`
        package static let unprotectedDacl: Self = .init(rawValue: DWORD(UNPROTECTED_DACL_SECURITY_INFORMATION))
        /// `PROTECTED_SACL_SECURITY_INFORMATION`
        package static let protectedSacl: Self = .init(rawValue: DWORD(PROTECTED_SACL_SECURITY_INFORMATION))
        /// `UNPROTECTED_SACL_SECURITY_INFORMATION`
        package static let unprotectedSacl: Self = .init(rawValue: DWORD(UNPROTECTED_SACL_SECURITY_INFORMATION))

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

}



extension WindowsRawAcl {

    /// An empty ACL that lives for the whole process, which the static `removeAll` members borrow since they have
    /// no ACL from the caller
    fileprivate static let immortalEmptyAcl: WindowsRawAcl = .emptyAcl

}



extension FileOperationOptions.WindowsSecurityInfoUpdateRequest {

    /// Lowers the request into the arguments of `SetSecurityInfo` / `SetNamedSecurityInfoW`.
    ///
    /// Every kind of SACL entries being updated is merged into a single ACL that only holds the entries of those
    /// kinds, so the ACL provided for one kind may contain entries of the others. The merged SACL is never NULL, since
    /// `SetSecurityInfo` would also protect the SACL.
    package func withSetSecurityInfoArguments<R: ~Copyable, E: Error>(
        _ body: (
            _ flags: FileOperationOptions.WindowsSecurityInfoFlags,
            _ dacl: WindowsRawAcl.View?,
            _ sacl: WindowsRawAcl.View?,
            _ owner: WindowsSid?,
            _ group: WindowsSid?
        ) throws(E) -> R
    ) throws(E) -> R {

        var flags = [] as FileOperationOptions.WindowsSecurityInfoFlags
        if owner != nil { flags.insert(.owner) }
        if group != nil { flags.insert(.group) }

        switch dacl {
            case .noChange:                     break
            case .replace(_, .noChange), .null: flags.insert(.dacl)
            case .replace(_, .protected):       flags.formUnion([.dacl, .protectedDacl])
            case .replace(_, .unprotected):     flags.formUnion([.dacl, .unprotectedDacl])
        }
        let daclView = switch dacl {
            case .noChange:         nil
            case .replace(let acl, _): acl
            case .null:             nil
        } as WindowsRawAcl.View?

        switch auditEntries {
            case .noChange:                 break
            case .replace(_, .noChange):    flags.insert(.auditEntries)
            case .replace(_, .protected):   flags.formUnion([.auditEntries, .protectedSacl])
            case .replace(_, .unprotected): flags.formUnion([.auditEntries, .unprotectedSacl])
        }
        switch mandatoryLabel {
            case .noChange:     break
            case .set, .remove: flags.insert(.mandatoryLabel)
        }
        switch resourceAttributes {
            case .noChange: break
            case .replace:  flags.insert(.resourceAttributes)
        }
        switch scopedPolicyId {
            case .noChange: break
            case .replace:  flags.insert(.scopedPolicyId)
        }
        switch accessFilters {
            case .noChange: break
            case .replace:  flags.insert(.accessFilters)
        }

        let saclFlags = [
            .auditEntries, .mandatoryLabel, .resourceAttributes, .scopedPolicyId, .accessFilters,
        ] as FileOperationOptions.WindowsSecurityInfoFlags
        guard !flags.isDisjoint(with: saclFlags) else {
            return try body(flags, daclView, nil, owner?.rawId, group?.rawId)
        }

        var sacl = WindowsRawAcl()
        if case .replace(let acl, _) = auditEntries {
            acl.forEach { if $0.type.isAuditEntry { sacl.appendAce($0) } }
        }
        if case .set(var label) = mandatoryLabel {
            // Windows drops an inherited label from the input of `SetSecurityInfo`.
            label.inheritance.remove(.inherited)
            label.withRawAceView { sacl.appendAce($0) }
        }
        if case .replace(let acl) = resourceAttributes {
            acl.forEach { if $0.type == .systemResourceAttribute { sacl.appendAce($0) } }
        }
        if case .replace(let acl) = scopedPolicyId {
            acl.forEach { if $0.type == .systemScopedPolicyId { sacl.appendAce($0) } }
        }
        if case .replace(let acl) = accessFilters {
            acl.forEach { if $0.type == .systemAccessFilter { sacl.appendAce($0) } }
        }
        return try body(flags, daclView, sacl.view, owner?.rawId, group?.rawId)

    }

}

#endif
