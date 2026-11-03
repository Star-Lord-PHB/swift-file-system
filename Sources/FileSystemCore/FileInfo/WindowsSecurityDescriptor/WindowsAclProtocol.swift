#if canImport(WinSDK)

import PlatformCLib


/// Protocol for all types of Windows ACLs for shared APIs.
public protocol WindowRawAclProtocol: ~Copyable, ~Escapable {
    /// Access the underlying ACL pointer in a closure for reading.
    ///
    /// - Warning: Do not return or store the pointer outside the closure, and do not modify the ACL through it.
    func withUnsafePACL<R: ~Copyable, E: Error>(_ operation: (PACL) throws(E) -> R) throws(E) -> R
}



extension WindowRawAclProtocol where Self: ~Copyable & ~Escapable {

    /// The revision number of the ACL.
    public var revision: BYTE {
        return self.withUnsafePACL { pacl in
            pacl.pointee.AclRevision
        }
    }

    /// The total count of ACEs in this ACL.
    public var aceCount: Int {
        return self.withUnsafePACL { pacl in
            Int(pacl.pointee.AceCount)
        }
    }

    package var size: Int {
        return self.withUnsafePACL { pacl in
            Int(pacl.pointee.AclSize)
        }
    }

    package var sizeInUse: Int {
        var info = ACL_SIZE_INFORMATION()
        self.withUnsafePACL { pacl in
            guard GetAclInformation(pacl, &info, DWORD(MemoryLayout<ACL_SIZE_INFORMATION>.size), AclSizeInformation) else {
                preconditionFailure("Failed to get ACL size information: \(LowLevelError.fromLastError()!)")
            }
        }
        return Int(info.AclBytesInUse)
    }

    /// Access the ACE at the specified index.
    public subscript(_ index: Int) -> WindowsRawAceView {
        @_lifetime(borrow self)
        get {
            precondition(index >= 0 && index < self.aceCount, "Index out of bounds")
            let acePtr = self.withUnsafePACL { pacl in
                var acePtr = nil as LPVOID?
                do throws(LowLevelError) {
                    try execThrowingCFunction {
                        GetAce(pacl, DWORD(index), &acePtr)
                    }
                    guard let acePtr else {
                        try LowLevelError.assertError()
                    }
                    return acePtr
                } catch {
                    fatalError("Failed to get ACE at index \(index): \(error)")
                }
            }
            return .init(pace: .init(unownedPointer: acePtr))
        }
    }

    /// Iterates over each ACE in the ACL with the given closure.
    /// - Parameter body: A closure for accessing each ACE.
    public func forEach<E: Error>(_ body: (WindowsRawAceView) throws(E) -> Void) throws(E) {
        for i in 0 ..< self.aceCount {
            try body(self[i])
        }
    }


    /// Creates a new array by transforming each ACE with the given closure.
    /// - Parameter transform: A closure that transforms each ACE into a new value.
    public func map<T, E: Error>(_ transform: (WindowsRawAceView) throws(E) -> T) throws(E) -> [T] {
        var results = [T]()
        for i in 0 ..< self.aceCount {
            let result = try transform(self[i])
            results.append(result)
        }
        return results
    }


    /// Aggregates the ACEs in the ACL into a single value by applying a closure to each ACE and an accumulating result.
    /// - Parameters:
    ///   - initialResult: The initial value to start the aggregation.
    ///   - nextPartialResult: A closure forms a new accumulated value from the current accumulated value and the next ACE.
    public func reduce<T: ~Copyable, E: Error>(
        _ initialResult: consuming T,
        _ nextPartialResult: (consuming T, WindowsRawAceView) throws(E) -> T
    ) throws(E) -> T {
        var result = initialResult
        for i in 0 ..< self.aceCount {
            let aceView = self[i]
            result = try nextPartialResult(result, aceView)
        }
        return result
    }

    /// Creates a new array by transforming each ACE with the given closure, filtering out any nil results.
    /// - Parameter transform: A closure that transforms each ACE into an optional new value.
    public func compactMap<T, E: Error>(_ transform: (WindowsRawAceView) throws(E) -> T?) throws(E) -> [T] {
        var results = [T]()
        for i in 0 ..< self.aceCount {
            let aceView = self[i]
            if let result = try transform(aceView) {
                results.append(result)
            }
        }
        return results
    }

    /// Aggregates the ACEs in the ACL into a single value by applying a closure to each ACE and an accumulating result.
    /// - Parameters:
    ///   - initialResult: The initial value to start the aggregation.
    ///   - updateAccumulatingResult: A closure that updates the accumulated value with the next ACE.
    public func reduce<T: ~Copyable, E: Error>(
        into initialResult: consuming T,
        _ updateAccumulatingResult: (inout T, WindowsRawAceView) throws(E) -> Void
    ) throws(E) -> T {
        var result = initialResult
        for i in 0 ..< self.aceCount {
            let aceView = self[i]
            try updateAccumulatingResult(&result, aceView)
        }
        return result
    }

    /// Returns the first ACE in the ACL, or nil if the ACL is empty.
    public var first: WindowsRawAceView? {
        @_lifetime(borrow self)
        get {
            guard self.aceCount > 0 else { return nil }
            return self[0]
        }
    }


    /// Finds the first ACE in the ACL that satisfies the given predicate, or nil if no such ACE exists.
    /// - Parameter predicate: A closure checking whether an ACE satisfies a certain condition.
    /// - Returns: The first ACE that satisfies the predicate, or nil if no such ACE exists.
    @_lifetime(borrow self)
    public func first<E: Error>(where predicate: (WindowsRawAceView) throws(E) -> Bool) throws(E) -> WindowsRawAceView? {
        for i in 0 ..< self.aceCount {
            let aceView = self[i]
            if try predicate(aceView) {
                return aceView
            }
        }
        return nil
    }

}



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
