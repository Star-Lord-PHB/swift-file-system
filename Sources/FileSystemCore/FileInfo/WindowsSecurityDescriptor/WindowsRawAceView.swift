#if canImport(WinSDK)

import PlatformCLib



/// Unowned view of a Windows ACE.
public struct WindowsRawAceView: ~Escapable {

    package let pace: UnsafeUnownedRawPointer

    @_lifetime(copy pace)
    package init(pace: UnsafeUnownedRawPointer) {
        self.pace = pace
    }

    /// The type of the ACE.
    public var type: WindowsACEType {
        let header = pace.unsafeRawPtr.load(as: ACE_HEADER.self)
        return .init(rawValue: header.AceType)
    }

    /// The flags associated with the ACE.
    public var flags: WindowsACEFlags {
        let header = pace.unsafeRawPtr.load(as: ACE_HEADER.self)
        return .init(rawValue: header.AceFlags)
    }

    /// The size in bytes of the ACE.
    public var size: Int {
        let header = pace.unsafeRawPtr.load(as: ACE_HEADER.self)
        return Int(header.AceSize)
    }

    /// The permission associated with the ACE, including the SID and access mask.
    ///
    /// For a compound ACE, the SID is the first (server) SID stored in the ACE.
    ///
    /// - Warning: The ACE type must be one of those declared on ``WindowsACEType`` and the SID must lie within
    ///   the ACE. Otherwise accessing this property traps.
    public var permission: (sid: WindowsSid.View, mask: WindowsAccessMask) {
        @_lifetime(copy self)
        get {
            let (maskOffset, sidOffset) = switch type {
                case .accessAllowed: (MemoryLayout<ACCESS_ALLOWED_ACE>.offset(of: \.Mask)!, MemoryLayout<ACCESS_ALLOWED_ACE>.offset(of: \.SidStart)!)
                case .accessAllowedCallBack: (MemoryLayout<ACCESS_ALLOWED_CALLBACK_ACE>.offset(of: \.Mask)!, MemoryLayout<ACCESS_ALLOWED_CALLBACK_ACE>.offset(of: \.SidStart)!)
                case .accessAllowedCallBackObject: (
                    MemoryLayout<ACCESS_ALLOWED_CALLBACK_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<ACCESS_ALLOWED_CALLBACK_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<ACCESS_ALLOWED_CALLBACK_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                // COMPOUND_ACCESS_ALLOWED_ACE is only declared in the kernel headers (ntifs.h): the mask is
                // followed by two USHORTs (CompoundAceType, Reserved), then the server SID and the client SID.
                case .accessAllowedCompound: (
                    MemoryLayout<ACE_HEADER>.size,
                    MemoryLayout<ACE_HEADER>.size + MemoryLayout<ACCESS_MASK>.size + 2 * MemoryLayout<USHORT>.size
                )
                case .accessAllowedObject: (
                    MemoryLayout<ACCESS_ALLOWED_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<ACCESS_ALLOWED_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<ACCESS_ALLOWED_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .accessDenied:  (MemoryLayout<ACCESS_DENIED_ACE>.offset(of: \.Mask)!, MemoryLayout<ACCESS_DENIED_ACE>.offset(of: \.SidStart)!)
                case .accessDeniedCallBack: (MemoryLayout<ACCESS_DENIED_CALLBACK_ACE>.offset(of: \.Mask)!, MemoryLayout<ACCESS_DENIED_CALLBACK_ACE>.offset(of: \.SidStart)!)
                case .accessDeniedCallBackObject: (
                    MemoryLayout<ACCESS_DENIED_CALLBACK_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<ACCESS_DENIED_CALLBACK_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<ACCESS_DENIED_CALLBACK_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .accessDeniedObject: (
                    MemoryLayout<ACCESS_DENIED_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<ACCESS_DENIED_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<ACCESS_DENIED_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .systemAlarm: (MemoryLayout<SYSTEM_ALARM_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_ALARM_ACE>.offset(of: \.SidStart)!)
                case .systemAlarmCallBack: (MemoryLayout<SYSTEM_ALARM_CALLBACK_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_ALARM_CALLBACK_ACE>.offset(of: \.SidStart)!)
                case .systemAlarmCallBackObject: (
                    MemoryLayout<SYSTEM_ALARM_CALLBACK_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<SYSTEM_ALARM_CALLBACK_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<SYSTEM_ALARM_CALLBACK_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .systemAlarmObject: (
                    MemoryLayout<SYSTEM_ALARM_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<SYSTEM_ALARM_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<SYSTEM_ALARM_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .systemAudit: (MemoryLayout<SYSTEM_AUDIT_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_AUDIT_ACE>.offset(of: \.SidStart)!)
                case .systemAuditCallBack: (MemoryLayout<SYSTEM_AUDIT_CALLBACK_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_AUDIT_CALLBACK_ACE>.offset(of: \.SidStart)!)
                case .systemAuditCallBackObject: (
                    MemoryLayout<SYSTEM_AUDIT_CALLBACK_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<SYSTEM_AUDIT_CALLBACK_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<SYSTEM_AUDIT_CALLBACK_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .systemAuditObject: (
                    MemoryLayout<SYSTEM_AUDIT_OBJECT_ACE>.offset(of: \.Mask)!,
                    objectAceSidOffset(
                        flagsOffset: MemoryLayout<SYSTEM_AUDIT_OBJECT_ACE>.offset(of: \.Flags)!,
                        objectTypeOffset: MemoryLayout<SYSTEM_AUDIT_OBJECT_ACE>.offset(of: \.ObjectType)!
                    )
                )
                case .systemAccessFilter: (MemoryLayout<SYSTEM_ACCESS_FILTER_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_ACCESS_FILTER_ACE>.offset(of: \.SidStart)!)
                case .systemMandatoryLabel: (MemoryLayout<SYSTEM_MANDATORY_LABEL_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_MANDATORY_LABEL_ACE>.offset(of: \.SidStart)!)
                case .systemProcessTrustLabel: (MemoryLayout<SYSTEM_PROCESS_TRUST_LABEL_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_PROCESS_TRUST_LABEL_ACE>.offset(of: \.SidStart)!)
                case .systemResourceAttribute: (MemoryLayout<SYSTEM_RESOURCE_ATTRIBUTE_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_RESOURCE_ATTRIBUTE_ACE>.offset(of: \.SidStart)!)
                case .systemScopedPolicyId: (MemoryLayout<SYSTEM_SCOPED_POLICY_ID_ACE>.offset(of: \.Mask)!, MemoryLayout<SYSTEM_SCOPED_POLICY_ID_ACE>.offset(of: \.SidStart)!)
                default: fatalError("Unsupported ACE type for permission extraction: \(type.rawValue)")
            }

            // The SID must lie entirely within the ACE: first its fixed header (needed to read the
            // sub-authority count), then its full length.
            precondition(sidOffset + Int(GetSidLengthRequired(0)) <= size, "Malformed ACE: no room for the SID")
            let sid = WindowsSid.View(psid: .init(unownedPointer: pace.unsafelyCastedMutableRawPtr + sidOffset))
            precondition(sidOffset + Int(GetLengthSid(sid.psid.unsafelyCastedMutableRawPtr)) <= size, "Malformed ACE: SID exceeds the ACE")

            let mask = WindowsAccessMask(rawValue: pace.unsafeRawPtr.load(fromByteOffset: maskOffset, as: ACCESS_MASK.self))

            return (sid: sid, mask: mask)
        }
    }


    /// Object ACEs only store the GUIDs whose presence bits are set in `Flags`, so the SID starts right
    /// after the GUIDs that are actually present rather than at the declared `SidStart` offset.
    private func objectAceSidOffset(flagsOffset: Int, objectTypeOffset: Int) -> Int {
        let flags = pace.unsafeRawPtr.load(fromByteOffset: flagsOffset, as: DWORD.self)
        var offset = objectTypeOffset
        if flags & DWORD(ACE_OBJECT_TYPE_PRESENT) != 0 {
            offset += MemoryLayout<GUID>.size
        }
        if flags & DWORD(ACE_INHERITED_OBJECT_TYPE_PRESENT) != 0 {
            offset += MemoryLayout<GUID>.size
        }
        return offset
    }

}



// A read-only view into an ACL that the lifetime system keeps immutably borrowed for as long as
// the view lives, so concurrent reads are safe; @unchecked only because the stored pointer
// wrapper is not Sendable. The exception is the view `WindowsMandatoryLabel.withRawAceView` hands
// to its closure: it points at a temporary buffer that nothing writes while the closure runs, and
// only the closure scope keeps it from outliving that buffer, since the closure cannot return it.
extension WindowsRawAceView: @unchecked Sendable {}



/// The type of a Windows ACE
public struct WindowsACEType: Sendable, RawRepresentable, Hashable {

    /// The native ACE type value
    public let rawValue: BYTE

    /// Creates from the native ACE type value
    @inlinable
    public init(rawValue: BYTE) {
        self.rawValue = rawValue
    }

    /// The lowest ACL revision whose ACLs may contain an ACE of this type
    package var requiredRevision: BYTE {
        switch self {
            case 
                .accessAllowedObject, .accessAllowedCallBackObject, 
                .accessDeniedObject, .accessDeniedCallBackObject, 
                .systemAlarmObject, .systemAlarmCallBackObject, 
                .systemAuditObject, .systemAuditCallBackObject: 
                return .init(ACL_REVISION_DS)
            case .accessAllowedCompound:
                return .init(ACL_REVISION3)
            default: 
                return .init(ACL_REVISION)
        }
    }

    /// Whether an ACE of this type in a SACL is an audit entry, i.e. one that `SACL_SECURITY_INFORMATION` covers
    ///
    /// These are all the types except those covered by their own `SECURITY_INFORMATION` bits.
    package var isAuditEntry: Bool {
        switch self {
            case .systemMandatoryLabel, .systemResourceAttribute, .systemScopedPolicyId, 
                 .systemProcessTrustLabel, .systemAccessFilter:
                return false
            default:
                return true
        }
    }

    /// Access-allowed ACE (`ACCESS_ALLOWED_ACE_TYPE`)
    public static var accessAllowed: Self { .init(rawValue: BYTE(ACCESS_ALLOWED_ACE_TYPE)) }
    /// Access-allowed callback ACE (`ACCESS_ALLOWED_CALLBACK_ACE_TYPE`)
    public static var accessAllowedCallBack: Self { .init(rawValue: BYTE(ACCESS_ALLOWED_CALLBACK_ACE_TYPE)) }
    /// Object-specific access-allowed callback ACE (`ACCESS_ALLOWED_CALLBACK_OBJECT_ACE_TYPE`)
    public static var accessAllowedCallBackObject: Self { .init(rawValue: BYTE(ACCESS_ALLOWED_CALLBACK_OBJECT_ACE_TYPE)) }
    /// Access-allowed compound ACE (`ACCESS_ALLOWED_COMPOUND_ACE_TYPE`)
    public static var accessAllowedCompound: Self { .init(rawValue: BYTE(ACCESS_ALLOWED_COMPOUND_ACE_TYPE)) }
    /// Object-specific access-allowed ACE (`ACCESS_ALLOWED_OBJECT_ACE_TYPE`)
    public static var accessAllowedObject: Self { .init(rawValue: BYTE(ACCESS_ALLOWED_OBJECT_ACE_TYPE)) }

    /// Access-denied ACE (`ACCESS_DENIED_ACE_TYPE`)
    public static var accessDenied: Self { .init(rawValue: BYTE(ACCESS_DENIED_ACE_TYPE)) }
    /// Access-denied callback ACE (`ACCESS_DENIED_CALLBACK_ACE_TYPE`)
    public static var accessDeniedCallBack: Self { .init(rawValue: BYTE(ACCESS_DENIED_CALLBACK_ACE_TYPE)) }
    /// Object-specific access-denied callback ACE (`ACCESS_DENIED_CALLBACK_OBJECT_ACE_TYPE`)
    public static var accessDeniedCallBackObject: Self { .init(rawValue: BYTE(ACCESS_DENIED_CALLBACK_OBJECT_ACE_TYPE)) }
    /// Object-specific access-denied ACE (`ACCESS_DENIED_OBJECT_ACE_TYPE`)
    public static var accessDeniedObject: Self { .init(rawValue: BYTE(ACCESS_DENIED_OBJECT_ACE_TYPE)) }

    /// System-alarm ACE (`SYSTEM_ALARM_ACE_TYPE`)
    public static var systemAlarm: Self { .init(rawValue: BYTE(SYSTEM_ALARM_ACE_TYPE)) }
    /// System-alarm callback ACE (`SYSTEM_ALARM_CALLBACK_ACE_TYPE`)
    public static var systemAlarmCallBack: Self { .init(rawValue: BYTE(SYSTEM_ALARM_CALLBACK_ACE_TYPE)) }
    /// Object-specific system-alarm callback ACE (`SYSTEM_ALARM_CALLBACK_OBJECT_ACE_TYPE`)
    public static var systemAlarmCallBackObject: Self { .init(rawValue: BYTE(SYSTEM_ALARM_CALLBACK_OBJECT_ACE_TYPE)) }
    /// Object-specific system-alarm ACE (`SYSTEM_ALARM_OBJECT_ACE_TYPE`)
    public static var systemAlarmObject: Self { .init(rawValue: BYTE(SYSTEM_ALARM_OBJECT_ACE_TYPE)) }
    /// System-audit ACE (`SYSTEM_AUDIT_ACE_TYPE`)
    public static var systemAudit: Self { .init(rawValue: BYTE(SYSTEM_AUDIT_ACE_TYPE)) }
    /// System-audit callback ACE (`SYSTEM_AUDIT_CALLBACK_ACE_TYPE`)
    public static var systemAuditCallBack: Self { .init(rawValue: BYTE(SYSTEM_AUDIT_CALLBACK_ACE_TYPE)) }
    /// Object-specific system-audit callback ACE (`SYSTEM_AUDIT_CALLBACK_OBJECT_ACE_TYPE`)
    public static var systemAuditCallBackObject: Self { .init(rawValue: BYTE(SYSTEM_AUDIT_CALLBACK_OBJECT_ACE_TYPE)) }
    /// Object-specific system-audit ACE (`SYSTEM_AUDIT_OBJECT_ACE_TYPE`)
    public static var systemAuditObject: Self { .init(rawValue: BYTE(SYSTEM_AUDIT_OBJECT_ACE_TYPE)) }

    /// Access filter ACE (`SYSTEM_ACCESS_FILTER_ACE_TYPE`)
    public static var systemAccessFilter: Self { .init(rawValue: BYTE(SYSTEM_ACCESS_FILTER_ACE_TYPE)) }
    /// Mandatory label ACE (`SYSTEM_MANDATORY_LABEL_ACE_TYPE`)
    public static var systemMandatoryLabel: Self { .init(rawValue: BYTE(SYSTEM_MANDATORY_LABEL_ACE_TYPE)) }
    /// Process trust label ACE (`SYSTEM_PROCESS_TRUST_LABEL_ACE_TYPE`)
    public static var systemProcessTrustLabel: Self { .init(rawValue: BYTE(SYSTEM_PROCESS_TRUST_LABEL_ACE_TYPE)) }
    /// Resource attribute ACE (`SYSTEM_RESOURCE_ATTRIBUTE_ACE_TYPE`)
    public static var systemResourceAttribute: Self { .init(rawValue: BYTE(SYSTEM_RESOURCE_ATTRIBUTE_ACE_TYPE)) }
    /// Central policy ID ACE (`SYSTEM_SCOPED_POLICY_ID_ACE_TYPE`)
    public static var systemScopedPolicyId: Self { .init(rawValue: BYTE(SYSTEM_SCOPED_POLICY_ID_ACE_TYPE)) }

}



/// The flags of a Windows ACE
public struct WindowsACEFlags: OptionSet, Sendable, Equatable, Hashable, CustomStringConvertible {

    /// The native ACE flags value
    @_alwaysEmitIntoClient
    public let rawValue: BYTE

    @inlinable
    public var description: String {
        let allWithNameAsArray = [
            (.objectInherit, "objectInherit"), (.containerInherit, "containerInherit"),
            (.noPropagateInherit, "noPropagateInherit"), (.inheritOnly, "inheritOnly"),
            (.inherited, "inherited"), (.successfulAccess, "successfulAccess"), (.failedAccess, "failedAccess"),
        ] as [(WindowsACEFlags, StaticString)]
        let flagDescriptions = allWithNameAsArray
            .compactMap { (flag, name) in
                self.contains(flag) ? name.description : nil
            }
            .joined(separator: ", ")
        return "0x\(String(rawValue, radix: 16)) [\(flagDescriptions)]"
    }

    /// Creates from the native ACE flags value
    @inlinable
    public init(rawValue: BYTE) {
        self.rawValue = rawValue
    }

    /// `OBJECT_INHERIT_ACE`
    public static let objectInherit: WindowsACEFlags = .init(rawValue: .init(OBJECT_INHERIT_ACE))
    /// `CONTAINER_INHERIT_ACE`
    public static let containerInherit: WindowsACEFlags = .init(rawValue: .init(CONTAINER_INHERIT_ACE))
    /// `NO_PROPAGATE_INHERIT_ACE`
    public static let noPropagateInherit: WindowsACEFlags = .init(rawValue: .init(NO_PROPAGATE_INHERIT_ACE))
    /// `INHERIT_ONLY_ACE`
    public static let inheritOnly: WindowsACEFlags = .init(rawValue: .init(INHERIT_ONLY_ACE))
    /// `INHERITED_ACE`
    public static let inherited: WindowsACEFlags = .init(rawValue: .init(INHERITED_ACE))
    /// `SUCCESSFUL_ACCESS_ACE_FLAG`
    public static let successfulAccess: WindowsACEFlags = .init(rawValue: .init(SUCCESSFUL_ACCESS_ACE_FLAG))
    /// `FAILED_ACCESS_ACE_FLAG`
    public static let failedAccess: WindowsACEFlags = .init(rawValue: .init(FAILED_ACCESS_ACE_FLAG))

}

#endif
