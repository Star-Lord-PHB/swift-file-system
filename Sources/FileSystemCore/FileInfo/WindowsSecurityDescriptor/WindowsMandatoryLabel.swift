#if canImport(WinSDK)

import PlatformCLib



/// The integrity level of a Windows mandatory label, i.e. the RID of its `S-1-16-<RID>` label SID
public struct WindowsIntegrityLevel: RawRepresentable, Sendable, Hashable {

    /// The RID of the label SID
    public let rawValue: DWORD

    /// Creates from the RID of the label SID
    public init(rawValue: DWORD) {
        self.rawValue = rawValue
    }

    /// `SECURITY_MANDATORY_UNTRUSTED_RID`
    public static let untrusted: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_UNTRUSTED_RID))
    /// `SECURITY_MANDATORY_LOW_RID`
    public static let low: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_LOW_RID))
    /// `SECURITY_MANDATORY_MEDIUM_RID`
    public static let medium: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_MEDIUM_RID))
    /// `SECURITY_MANDATORY_MEDIUM_PLUS_RID`
    public static let mediumPlus: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_MEDIUM_RID) + 0x100)
    /// `SECURITY_MANDATORY_HIGH_RID`
    public static let high: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_HIGH_RID))
    /// `SECURITY_MANDATORY_SYSTEM_RID`
    public static let system: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_SYSTEM_RID))
    /// `SECURITY_MANDATORY_PROTECTED_PROCESS_RID`
    public static let protectedProcess: Self = .init(rawValue: DWORD(SECURITY_MANDATORY_PROTECTED_PROCESS_RID))

}



/// A Windows mandatory integrity label, stored as a `SYSTEM_MANDATORY_LABEL_ACE` in the SACL
public struct WindowsMandatoryLabel: Sendable, Hashable {

    /// The integrity level of the item
    public var level: WindowsIntegrityLevel
    /// The access denied to callers whose integrity level is lower than ``level``
    public var policy: Policy
    /// The flags of the label ACE, which control how the label is inherited by child items
    ///
    /// On a label read from a security descriptor, ``WindowsACEFlags/inherited`` tells whether the label was
    /// inherited from the parent directory. It is ignored when the label is set, so a label read from one item can
    /// be set on another as is.
    public var inheritance: WindowsACEFlags

    /// Creates a mandatory label.
    /// - Parameters:
    ///   - level: The integrity level of the item.
    ///   - policy: The access denied to callers whose integrity level is lower than `level`.
    ///   - inheritance: The flags of the label ACE, which control how the label is inherited by child items.
    public init(level: WindowsIntegrityLevel, policy: Policy = .noWriteUp, inheritance: WindowsACEFlags = []) {
        self.level = level
        self.policy = policy
        self.inheritance = inheritance
    }


    /// The access policy of a Windows mandatory label
    public struct Policy: OptionSet, Sendable, Hashable {
        /// The native mask value of the label ACE
        public let rawValue: ACCESS_MASK
        /// Creates from the native mask value of the label ACE
        public init(rawValue: ACCESS_MASK) {
            self.rawValue = rawValue
        }
        /// `SYSTEM_MANDATORY_LABEL_NO_WRITE_UP`
        public static let noWriteUp: Self = .init(rawValue: ACCESS_MASK(SYSTEM_MANDATORY_LABEL_NO_WRITE_UP))
        /// `SYSTEM_MANDATORY_LABEL_NO_READ_UP`
        public static let noReadUp: Self = .init(rawValue: ACCESS_MASK(SYSTEM_MANDATORY_LABEL_NO_READ_UP))
        /// `SYSTEM_MANDATORY_LABEL_NO_EXECUTE_UP`
        public static let noExecuteUp: Self = .init(rawValue: ACCESS_MASK(SYSTEM_MANDATORY_LABEL_NO_EXECUTE_UP))
    }

}



extension WindowsMandatoryLabel {

    /// Parses the first mandatory label ACE in the given SACL, which is the one Windows uses.
    ///
    /// Returns `nil` if the SACL has no mandatory label ACE, or if the SID of that ACE is not a label SID.
    /// An inherit-only label is returned as well, although Windows treats the item itself as unlabeled.
    package init?(firstIn sacl: WindowsRawAcl.View) {
        for index in 0 ..< sacl.aceCount {
            let ace = sacl[index]
            guard ace.type == .systemMandatoryLabel else { continue }
            let rid = ace.permission.sid.withUnsafePSid { psid -> DWORD? in
                let authority = GetSidIdentifierAuthority(psid)!.pointee.Value
                guard authority == Self.labelAuthority.Value, GetSidSubAuthorityCount(psid)!.pointee == 1 else {
                    return nil
                }
                return GetSidSubAuthority(psid, 0)!.pointee
            }
            guard let rid else { return nil }
            self.init(level: .init(rawValue: rid), policy: .init(rawValue: ace.permission.mask.rawValue), inheritance: ace.flags)
            return
        }
        return nil
    }


    /// Provides a temporary `SYSTEM_MANDATORY_LABEL_ACE` built from this label to the closure.
    ///
    /// The ACE is built as is, including ``inheritance``, and only lives until the closure returns.
    public func withRawAceView<R: ~Copyable, E: Error>(_ body: (WindowsRawAceView) throws(E) -> R) throws(E) -> R {
        let sidOffset = MemoryLayout<SYSTEM_MANDATORY_LABEL_ACE>.offset(of: \.SidStart)!
        let aceSize = sidOffset + Int(GetSidLengthRequired(1))
        do {
            return try withUnsafeTemporaryAllocation(
                byteCount: aceSize, 
                alignment: MemoryLayout<SYSTEM_MANDATORY_LABEL_ACE>.alignment
            ) { buffer in
                let pace = buffer.baseAddress!
                pace.storeBytes(
                    of: ACE_HEADER(
                        AceType: BYTE(SYSTEM_MANDATORY_LABEL_ACE_TYPE),
                        AceFlags: inheritance.rawValue,
                        AceSize: WORD(aceSize)
                    ),
                    as: ACE_HEADER.self
                )
                pace.storeBytes(
                    of: policy.rawValue,
                    toByteOffset: MemoryLayout<SYSTEM_MANDATORY_LABEL_ACE>.offset(of: \.Mask)!,
                    as: ACCESS_MASK.self
                )
                let psid = pace + sidOffset
                var authority = Self.labelAuthority
                InitializeSid(psid, &authority, 1)
                GetSidSubAuthority(psid, 0)!.pointee = level.rawValue
                return try body(.init(pace: .init(unownedPointer: pace)))
            }
        } catch let error as E {
            throw error
        } catch {
            fatalError("Expect error of type \(E.self), but got: \(error)")
        }
    }


    /// `SECURITY_MANDATORY_LABEL_AUTHORITY`, whose macro is a brace initializer that Swift cannot import
    private static var labelAuthority: SID_IDENTIFIER_AUTHORITY { .init(Value: (0, 0, 0, 0, 0, 16)) }

}

#endif
