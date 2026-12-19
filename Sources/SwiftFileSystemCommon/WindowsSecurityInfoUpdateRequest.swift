#if canImport(WinSDK)

import PlatformCLib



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
    public var dacl: DaclUpdateRequest
    /// How to update the audit entries in the SACL, and the protection of the SACL
    ///
    /// Updating them requires `ACCESS_SYSTEM_SECURITY`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`, and thus
    /// `SeSecurityPrivilege`.
    public var auditEntries: AuditEntriesUpdateRequest
    /// How to update the mandatory label in the SACL
    ///
    /// Updating it requires `WRITE_OWNER`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
    public var mandatoryLabel: MandatoryLabelUpdateRequest
    /// How to update the resource attributes in the SACL
    ///
    /// Updating them requires `WRITE_DAC`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
    public var resourceAttributes: SaclEntriesUpdateRequest
    /// How to update the scoped policy ID in the SACL
    ///
    /// Updating it requires `ACCESS_SYSTEM_SECURITY`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`, and thus
    /// `SeSecurityPrivilege`.
    public var scopedPolicyId: SaclEntriesUpdateRequest
    /// How to update the access filters in the SACL
    ///
    /// Updating them requires `WRITE_DAC`, `READ_CONTROL` and `FILE_READ_ATTRIBUTES`.
    public var accessFilters: SaclEntriesUpdateRequest

    /// Creates a request that updates the given members and leaves the rest unchanged.
    @_lifetime(copy dacl, copy auditEntries, copy resourceAttributes, copy scopedPolicyId, copy accessFilters)
    public init(
        owner: PlatformIdentity? = nil,
        group: PlatformIdentity? = nil,
        dacl: DaclUpdateRequest = .noChange,
        auditEntries: AuditEntriesUpdateRequest = .noChange,
        mandatoryLabel: MandatoryLabelUpdateRequest = .noChange,
        resourceAttributes: SaclEntriesUpdateRequest = .noChange,
        scopedPolicyId: SaclEntriesUpdateRequest = .noChange,
        accessFilters: SaclEntriesUpdateRequest = .noChange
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



extension WindowsSecurityInfoUpdateRequest {

    /// Whether a Windows ACL inherits entries from the parent directory
    public enum AclProtectionUpdateRequest: Sendable {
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
        /// - Seealso: ``WindowsSecurityInfoUpdateRequest/AuditEntriesUpdateRequest``
        case unprotected
    }

    /// How to update the DACL of a file on Windows
    public enum DaclUpdateRequest: ~Escapable, Sendable {
        /// Do not change the DACL
        case noChange
        /// Replace the DACL with the provided one
        ///
        /// Unless the DACL ends up protected, Windows drops the inherited entries in the provided ACL and recomputes
        /// them from the parent directory.
        case replace(WindowsRawAcl.View, protection: AclProtectionUpdateRequest = .noChange)
        /// Make the DACL a NULL ACL, which grants everyone full access
        case null

        /// Replace the DACL with the provided one
        @_lifetime(borrow acl)
        public static func replace(
            _ acl: borrowing WindowsRawAcl, 
            protection: AclProtectionUpdateRequest = .noChange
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
    public enum AuditEntriesUpdateRequest: ~Escapable, Sendable {
        /// Do not change the audit entries and the protection of the SACL
        case noChange
        /// Replace the audit entries with those in the provided ACL
        ///
        /// Entries of other kinds in the provided ACL are ignored, so the SACL of a queried security descriptor can be
        /// passed as is, and an ACL without audit entries removes all of them. Unless the SACL ends up protected,
        /// Windows drops the inherited audit entries in the provided ACL and recomputes them from the parent
        /// directory.
        case replace(WindowsRawAcl.View, protection: AclProtectionUpdateRequest = .noChange)

        /// Replace the audit entries with those in the provided ACL
        @_lifetime(borrow acl)
        public static func replace(
            _ acl: borrowing WindowsRawAcl, 
            protection: AclProtectionUpdateRequest = .noChange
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
        public static func removeAll(protection: AclProtectionUpdateRequest) -> Self {
            .replace(.immortalEmptyAcl, protection: protection)
        }
    }

    /// How to update the resource attributes, scoped policy ID or access filters in the SACL of a file on Windows
    ///
    /// Unlike the audit entries, these entries are inherited from the parent directory regardless of the protection
    /// of the SACL.
    public enum SaclEntriesUpdateRequest: ~Escapable, Sendable {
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
    public enum MandatoryLabelUpdateRequest: Sendable {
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

}



extension WindowsRawAcl {

    /// An empty ACL that lives for the whole process, which the static `removeAll` members borrow since they have
    /// no ACL from the caller
    fileprivate static let immortalEmptyAcl: WindowsRawAcl = .emptyAcl

}



extension WindowsSecurityInfoUpdateRequest {

    /// Lowers the request into the arguments of `SetSecurityInfo` / `SetNamedSecurityInfoW`.
    ///
    /// Every kind of SACL entries being updated is merged into a single ACL that only holds the entries of those
    /// kinds, so the ACL provided for one kind may contain entries of the others. The merged SACL is never NULL, since
    /// `SetSecurityInfo` would also protect the SACL.
    package func withSetSecurityInfoArguments<R: ~Copyable, E: Error>(
        _ body: (
            _ flags: WindowsSecurityInfoFlags,
            _ dacl: WindowsRawAcl.View?,
            _ sacl: WindowsRawAcl.View?,
            _ owner: WindowsSid?,
            _ group: WindowsSid?
        ) throws(E) -> R
    ) throws(E) -> R {

        var flags = [] as WindowsSecurityInfoFlags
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
        ] as WindowsSecurityInfoFlags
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
