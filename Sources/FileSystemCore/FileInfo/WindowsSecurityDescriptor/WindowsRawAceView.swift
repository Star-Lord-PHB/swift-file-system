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
            let sid = WindowsSid.View(psid: .init(unownedResource: pace.unsafelyCastedMutableRawPtr + sidOffset))
            precondition(sidOffset + Int(GetLengthSid(sid.psid.unsafeResourcePtr)) <= size, "Malformed ACE: SID exceeds the ACE")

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

#endif
