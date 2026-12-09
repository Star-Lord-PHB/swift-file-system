#if canImport(WinSDK)

import PlatformCLib


extension WindowsRawSecurityDescriptor {

    /// Creates a self-relative security descriptor from its SDDL string.
    ///
    /// - Parameter sddl: The security descriptor in the Security Descriptor Definition Language (SDDL), such as
    ///   `O:BAG:SYD:PAI(A;;FA;;;BA)`.
    /// - Throws: ``LowLevelError`` of kind ``PlatformErrorKind/invalidInput`` if `sddl` cannot be converted. It has the
    ///   error code Windows reports, such as `ERROR_INVALID_SID` for an alias that this computer does not know or a
    ///   malformed SID.
    ///   It has no system code if `sddl` contains a null character, or if Windows converts it into a descriptor that
    ///   is not valid, such as one whose owner is not a valid SID (`S-2-5-18`).
    ///
    /// Windows does the conversion, and it accepts some mistakes without an error:
    /// - Some text after the last entry of an ACL is ignored, such as a `P` flag written after the entries.
    /// - An access mask too large for 32 bits becomes `0xffffffff`.
    /// - An access mask in digits without `0x` is not hexadecimal, so `120089` gives `0x1d519`.
    ///
    /// - Attention: SID aliases are resolved on the computer that parses the string. `LA` and `LG` stand for the
    ///   administrator and guest accounts of this computer. Aliases of domain groups, such as `DA`, can fail on a
    ///   computer that is not in a domain. Older versions of Windows can reject aliases added after them. Write a SID
    ///   as `S-1-…` to make the string mean the same SID everywhere.
    ///
    /// - Seealso: ``View/sddl(including:)``
    /// - Seealso: [Security Descriptor String Format][sddl-format]
    ///
    /// [sddl-format]: https://learn.microsoft.com/windows/win32/secauthz/security-descriptor-string-format
    public init(sddl: String) throws(LowLevelError) {
        // Windows reads the string up to the first null character, so the rest would be dropped without an error.
        guard !sddl.utf16.contains(0) else {
            throw LowLevelError(kind: .invalidInput)
        }
        var sdPtr = nil as PSECURITY_DESCRIPTOR?
        do throws(LowLevelError) {
            try execThrowingCFunction {
                sddl.withCString(encodedAs: UTF16.self) { sddlPtr in
                    ConvertStringSecurityDescriptorToSecurityDescriptorW(sddlPtr, DWORD(SDDL_REVISION_1), &sdPtr, nil)
                }
            }
        } catch {
            throw error.overridingKind(.invalidInput)
        }
        guard let sdPtr else {
            preconditionFailure("ConvertStringSecurityDescriptorToSecurityDescriptorW succeeded without a descriptor")
        }
        // Windows reports success for an owner or group that is not a valid SID, and this type traps on an invalid
        // descriptor.
        guard IsValidSecurityDescriptor(sdPtr) else {
            LocalFree(sdPtr)
            throw LowLevelError(kind: .invalidInput)
        }
        // Self-relative, LocalAlloc'ed and without gaps, like the descriptors GetSecurityInfo returns.
        self.init(psd: .init(owningPointer: sdPtr.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self), allocator: .localAlloc))
    }


    /// The SDDL string of the given members of the security descriptor.
    ///
    /// - Parameter members: The members to include, all of them by default.
    /// - Returns: The string in the Security Descriptor Definition Language (SDDL). It is empty if the descriptor has
    ///   none of `members`. But if the descriptor has a SACL and `members` has a SACL member, the string has the SACL
    ///   and its flags, even without entries of that kind.
    /// - Throws: ``LowLevelError`` of kind ``PlatformErrorKind/unsupported`` if Windows cannot convert an included
    ///   entry.
    ///
    /// - Seealso: ``View/sddl(including:)``
    /// - Seealso: [Security Descriptor String Format][sddl-format]
    ///
    /// [sddl-format]: https://learn.microsoft.com/windows/win32/secauthz/security-descriptor-string-format
    public func sddl(
        including members: FileOperationOptions.WindowsSecurityInfoMembers = .all
    ) throws(LowLevelError) -> String {
        try view.sddl(including: members)
    }

}



extension WindowsRawSecurityDescriptor.View {

    /// The SDDL string of the given members of the security descriptor.
    ///
    /// - Parameter members: The members to include, all of them by default.
    /// - Returns: The string in the Security Descriptor Definition Language (SDDL), such as
    ///   `O:BAG:SYD:PAI(A;;FA;;;BA)`. It is empty if the descriptor has none of `members`. But if the descriptor has
    ///   a SACL and `members` has a SACL member, the string has the SACL and its flags, even without entries of that
    ///   kind.
    /// - Throws: ``LowLevelError`` of kind ``PlatformErrorKind/unsupported`` if Windows cannot convert an included
    ///   entry. It has the error code Windows reports, such as `ERROR_INVALID_ACL` for an entry type that SDDL has no
    ///   token for or an entry in the wrong ACL. A conditional entry whose data starts with something other than the
    ///   `artx` signature, or is the signature alone, gives `ERROR_INVALID_ACE_CONDITION`.
    ///   It has no system code for an `XA`, `XD` or `ZA` entry in the DACL, or an `XU` entry in the SACL, whose
    ///   condition is empty (nothing but one or more zero bytes after its `artx` signature). Windows cannot convert
    ///   these either.
    ///   The descriptor of an item on NTFS can hold entries of both kinds.
    ///
    /// Windows does the conversion. Each SACL member only includes the entries of its kind, as when querying an item
    /// with it. Other entries in the SACL count as audit entries.
    ///
    /// Converting the string back with ``WindowsRawSecurityDescriptor/init(sddl:)`` gives the same owner, group, ACL
    /// states and entries for the included members. The entries keep their order. The result loses the following:
    /// - The protected, auto-inherit-request and auto-inherited flags of an absent ACL.
    /// - The defaulted flags, the resource manager control,
    ///   ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/serverSecurity`` and
    ///   ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/daclUntrusted``. A DACL that was defaulted is then
    ///   always used when an item is created with the result, instead of only when the parent directory has no
    ///   inheritable entries.
    /// - The revision and the unused space of each ACL, which Windows picks again.
    /// - Extra bytes at the end of an entry, past the fields of its type.
    /// - ACE flags that Windows only writes for some entry types, such as ``WindowsACEFlags/successfulAccess`` on an
    ///   access-allowed entry.
    /// - The type of an object entry without object types, which comes back as the matching type without object types,
    ///   such as `A` for `OA`.
    /// - Bits other than the two object type bits in the flags of an object entry.
    ///
    /// Windows also writes some strings that it cannot convert back, such as those with an alarm entry, with a
    /// mandatory label whose policy has bits other than `NW`, `NR` and `NX`, or with a SID without sub-authorities
    /// (`S-1-5`).
    ///
    /// - Attention: Windows writes many well-known SIDs as two-letter aliases, so the string depends on the computer
    ///   and the version of Windows. `LA` and `LG` stand for the administrator and guest accounts of the computer that
    ///   writes the string, and another computer reads them as its own accounts. Newer versions of Windows write
    ///   aliases that older ones can reject. To tell whether two descriptors are the same, compare their owners,
    ///   groups, ACLs and control flags, not their strings.
    ///
    /// - Seealso: ``WindowsRawSecurityDescriptor/init(sddl:)``
    /// - Seealso: ``FileOperationOptions/WindowsSecurityInfoMembers``
    /// - Seealso: [Security Descriptor String Format][sddl-format]
    ///
    /// [sddl-format]: https://learn.microsoft.com/windows/win32/secauthz/security-descriptor-string-format
    public func sddl(
        including members: FileOperationOptions.WindowsSecurityInfoMembers = .all
    ) throws(LowLevelError) -> String {
        if hasEmptyCondition(includedBy: members) {
            throw LowLevelError(kind: .unsupported)
        }
        var stringPtr = nil as LPWSTR?
        do throws(LowLevelError) {
            try execThrowingCFunction {
                ConvertSecurityDescriptorToStringSecurityDescriptorW(
                    psd.unsafelyCastedMutableRawPtr,
                    DWORD(SDDL_REVISION_1),
                    // As is: like a query of an item, Windows writes the SACL entries of the kinds that the bits name.
                    members.rawValue,
                    &stringPtr,
                    // Not the length of the string.
                    nil
                )
            }
        } catch {
            throw error.overridingKind(.unsupported)
        }
        // Documented to succeed without a string when BACKUP_SECURITY_INFORMATION is passed.
        guard let stringPtr else { return "" }
        defer { LocalFree(stringPtr) }
        return String(decodingCString: stringPtr, as: UTF16.self)
    }


    // Windows dereferences a null pointer, and crashes the process, when it writes a conditional entry whose condition
    // is empty. Only the entry types and members it crashes on are checked (builds 26300 and 20348): XA, XD and ZA in
    // the DACL, XU among the audit entries and FL among the access filters. Elsewhere such an entry fails with
    // ERROR_INVALID_ACL, or is left out with its kind.
    private func hasEmptyCondition(includedBy members: FileOperationOptions.WindowsSecurityInfoMembers) -> Bool {
        if members.contains(.dacl), let acl = dacl.value, Self.containsEmptyCondition(
            in: acl,
            ofTypes: [.accessAllowedCallBack, .accessDeniedCallBack, .accessAllowedCallBackObject]
        ) {
            return true
        }
        var saclTypes = [] as [WindowsACEType]
        if members.contains(.auditEntries) {
            saclTypes.append(.systemAuditCallBack)
        }
        if members.rawValue & DWORD(ACCESS_FILTER_SECURITY_INFORMATION) != 0 {
            saclTypes.append(.systemAccessFilter)
        }
        guard !saclTypes.isEmpty, let acl = sacl.value else {
            return false
        }
        return Self.containsEmptyCondition(in: acl, ofTypes: saclTypes)
    }


    private static func containsEmptyCondition(in acl: WindowsRawAcl.View, ofTypes types: [WindowsACEType]) -> Bool {
        var found = false
        acl.forEach { ace in
            if !found && types.contains(ace.type) && aceHasEmptyCondition(ace) {
                found = true
            }
        }
        return found
    }


    /// Whether the conditional entry `ace` has an empty condition: its data after the SID is the `artx` signature
    /// followed by one or more zero bytes and nothing else. The signature alone fails with
    /// `ERROR_INVALID_ACE_CONDITION`.
    private static func aceHasEmptyCondition(_ ace: WindowsRawAceView) -> Bool {
        let acePtr = ace.pace.unsafeRawPtr
        let dataOffset = ace.permission.sid.withUnsafePSid { psid in
            acePtr.distance(to: UnsafeRawPointer(psid)) + Int(GetLengthSid(psid))
        }
        guard dataOffset + 4 < ace.size else { return false }
        let data = UnsafeRawBufferPointer(start: acePtr + dataOffset, count: ace.size - dataOffset)
        return data.prefix(4).elementsEqual("artx".utf8) && data.dropFirst(4).allSatisfy { $0 == 0 }
    }

}

#endif
