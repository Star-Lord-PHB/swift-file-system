#if canImport(WinSDK)

import PlatformCLib


extension WindowsRawSecurityDescriptor {

    /// An unowned view of a Windows Security Descriptor
    public struct View: ~Escapable {

        package let psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>

        @_lifetime(copy psd)
        package init(psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>) {
            self.psd = psd
        }

        /// Creates an unowned view from a pointer to a native SECURITY_DESCRIPTOR.
        /// 
        /// - Warning: The caller must ensure that the pointer is valid throughout the lifetime of the view.
        public init(unsafePSD: PSECURITY_DESCRIPTOR) {
            self.psd = .init(unownedPointer: unsafePSD.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self))
        }

    }

}



extension WindowsRawSecurityDescriptor.View {

    /// Make a detached copy of the security descriptor in the same format, with the same control flags.
    public func detach() -> WindowsRawSecurityDescriptor {
        return control.contains(.selfRelative) ? detachAsSelfRelative() : detachAsAbsolute()
    }


    /// Make a detached copy of the security descriptor as an absolute one, with the same control flags except
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/selfRelative``.
    ///
    /// Works whether the viewed security descriptor is self-relative or absolute.
    public func detachAsAbsolute() -> WindowsRawSecurityDescriptor {

        guard control.contains(.selfRelative) else {
            var descriptor = WindowsRawSecurityDescriptor(
                dacl: dacl.detach(),
                sacl: sacl.detach(),
                owner: owner?.detach(),
                group: group?.detach()
            )
            // Must run after the members are set, since setting them clears the defaulted flags.
            descriptor.withUnsafeMutableSdPtr { sdPtr in
                let header = sdPtr.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self)
                header.pointee.Sbz1 = psd.pointee.Sbz1
                header.pointee.Control = psd.pointee.Control
            }
            return descriptor
        }

        do throws(LowLevelError) {

            var sdPtr = nil as UnsafeMutablePointer<SECURITY_DESCRIPTOR>?
            var daclPtr = nil as UnsafeMutablePointer<ACL>?
            var saclPtr = nil as UnsafeMutablePointer<ACL>?
            var ownerPtr = nil as UnsafeMutablePointer<SID>?
            var groupPtr = nil as UnsafeMutablePointer<SID>?

            var sdSize = 0 as DWORD
            var daclSize = 0 as DWORD
            var saclSize = 0 as DWORD
            var ownerSize = 0 as DWORD
            var groupSize = 0 as DWORD

            guard
                MakeAbsoluteSD(
                    psd.unsafelyCastedMutableRawPtr,
                    sdPtr, &sdSize,
                    daclPtr, &daclSize,
                    saclPtr, &saclSize,
                    ownerPtr, &ownerSize,
                    groupPtr, &groupSize
                ) == false,
                GetLastError() == ERROR_INSUFFICIENT_BUFFER
            else {
                try LowLevelError.assertError()
            }

            // MakeAbsoluteSD reports every size in bytes.
            sdPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(sdSize), alignment: MemoryLayout<SECURITY_DESCRIPTOR>.alignment).assumingMemoryBound(to: SECURITY_DESCRIPTOR.self)

            if daclSize > 0 {
                daclPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(daclSize), alignment: MemoryLayout<ACL>.alignment).assumingMemoryBound(to: ACL.self)
            }

            if saclSize > 0 {
                saclPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(saclSize), alignment: MemoryLayout<ACL>.alignment).assumingMemoryBound(to: ACL.self)
            }

            if ownerSize > 0 {
                ownerPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(ownerSize), alignment: MemoryLayout<SID>.alignment).assumingMemoryBound(to: SID.self)
            }

            if groupSize > 0 {
                groupPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(groupSize), alignment: MemoryLayout<SID>.alignment).assumingMemoryBound(to: SID.self)
            }

            try execThrowingCFunction {
                MakeAbsoluteSD(
                    psd.unsafelyCastedMutableRawPtr,
                    sdPtr!, &sdSize,
                    daclPtr, &daclSize,
                    saclPtr, &saclSize,
                    ownerPtr, &ownerSize,
                    groupPtr, &groupSize
                )
            }

            // MakeAbsoluteSD preserves the present bits, so when it hands back no ACL pointer
            // the control word tells a present-but-null ACL apart from an absent one.
            let daclState = switch daclPtr {
                case .some(let daclPtr): .acl(.init(pacl: .init(owningPointer: daclPtr, allocator: .swift)))
                case .none: control.contains(.daclPresent) ? .null : .absent
            } as WindowsRawAclState

            let saclState = switch saclPtr {
                case .some(let saclPtr): .acl(.init(pacl: .init(owningPointer: saclPtr, allocator: .swift)))
                case .none: control.contains(.saclPresent) ? .null : .absent
            } as WindowsRawAclState

            return .init(
                psd: .init(owningPointer: sdPtr!, allocator: .swift),
                dacl: daclState,
                sacl: saclState,
                owner: ownerPtr.map { .init(psid: .init(owningResource: $0, freeingFunc: { $0.deallocate() })) },
                group: groupPtr.map { .init(psid: .init(owningResource: $0, freeingFunc: { $0.deallocate() })) }
            )

        } catch {
            Self.conversionFailure(error)
        }

    }


    /// Make a detached copy of the security descriptor as a self-relative one, with the same control flags except
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/selfRelative``.
    ///
    /// Works whether the viewed security descriptor is self-relative or absolute.
    public func detachAsSelfRelative() -> WindowsRawSecurityDescriptor {

        guard !control.contains(.selfRelative) else {
            // MakeSelfRelativeSD only takes an absolute descriptor. This also leaves out any gaps in the source buffer,
            // which GetSecurityDescriptorLength does not count, so copying that many bytes could cut off a member.
            return detachAsAbsolute().makeSelfRelative()
        }

        do throws(LowLevelError) {

            var sdSize = 0 as DWORD
            guard
                MakeSelfRelativeSD(psd.unsafelyCastedMutableRawPtr, nil, &sdSize) == false,
                GetLastError() == ERROR_INSUFFICIENT_BUFFER
            else {
                try LowLevelError.assertError()
            }

            let sdPtr = UnsafeOwnedRawAutoPointer.swiftAllocate(
                byteCount: Int(sdSize),
                alignment: MemoryLayout<SECURITY_DESCRIPTOR>.alignment
            ).assumingMemoryBound(to: SECURITY_DESCRIPTOR.self)

            try execThrowingCFunction {
                MakeSelfRelativeSD(psd.unsafelyCastedMutableRawPtr, sdPtr.unsafelyCastedMutableRawPtr, &sdSize)
            }

            return .init(psd: sdPtr)

        } catch {
            Self.conversionFailure(error)
        }

    }


    private static func conversionFailure(_ error: LowLevelError) -> Never {
        fatalError(
            """
            Unexpected failure when converting a security descriptor to another format: \(error). This should not \
            happen since the descriptor should have been validated. It can be a severe memory corruption issue (e.g.: \
            the pointer used to initialize this type is unexpectedly mutated by some other owner) or a bug in the \
            implementation.
            """
        )
    }

}



extension WindowsRawSecurityDescriptor.View {

    /// The revision number of the security descriptor
    public var revision: DWORD {
        var revision = 0 as DWORD
        var control = 0 as SECURITY_DESCRIPTOR_CONTROL
        GetSecurityDescriptorControl(psd.unsafelyCastedMutableRawPtr, &control, &revision)
        return revision
    }

    /// The control flags of the security descriptor
    public var control: WindowsSecurityDescriptorControl {
        get {
            return .make(unsafeExtractingFromPSD: psd).control
        }
    }

    /// The DACL state
    public var dacl: WindowsRawAclState.View {
        @_lifetime(copy self)
        get {
            .init(unsafeExtractingFromPSD: psd, type: .dacl)
        }
    }

    /// The SACL state
    public var sacl: WindowsRawAclState.View {
        @_lifetime(copy self)
        get {
            .init(unsafeExtractingFromPSD: psd, type: .sacl)
        }
    }

    /// The first mandatory label in the SACL, which is the one Windows uses, or `nil` if there is none
    /// or its SID is not a label SID
    ///
    /// A label with ``WindowsACEFlags/inheritOnly`` only applies to child items, so Windows treats the
    /// item itself as unlabeled.
    public var mandatoryLabel: WindowsMandatoryLabel? {
        guard let sacl = self.sacl.value else { return nil }
        return .init(firstIn: sacl)
    }


    /// The owner SID
    public var owner: WindowsSid.View? {
        @_lifetime(copy self)
        get {
            .make(unsafeExtractingOwnerFromPSD: psd)
        }
    }


    /// The group SID
    public var group: WindowsSid.View? {
        @_lifetime(copy self)
        get {
            .make(unsafeExtractingGroupFromPSD: psd)
        }
    }


    package var tempAbsoluteView: WindowsSecurityDescriptorTempAbsoluteView {
        @_lifetime(copy self)
        get {
            return .init(psd: psd)
        }
    }

}



extension WindowsRawSecurityDescriptor.View: @unchecked Sendable {}



package struct WindowsSecurityDescriptorTempAbsoluteView: ~Escapable {

    package var rawSdHeader: SECURITY_DESCRIPTOR

    @_lifetime(copy psd)
    package init(psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>) {
        precondition(IsValidSecurityDescriptor(psd.unsafelyCastedMutableRawPtr))
        var header = SECURITY_DESCRIPTOR()
        InitializeSecurityDescriptor(&header, DWORD(SECURITY_DESCRIPTOR_REVISION))
        do {
            var control = 0 as SECURITY_DESCRIPTOR_CONTROL
            var revision = 0 as DWORD
            GetSecurityDescriptorControl(psd.unsafelyCastedMutableRawPtr, &control, &revision)
            header.Control = control & ~SECURITY_DESCRIPTOR_CONTROL(SE_SELF_RELATIVE)
            header.Revision = BYTE(revision)
        }
        do {
            var owner: PSID? = nil
            var ownerDefaulted = false as WindowsBool
            GetSecurityDescriptorOwner(psd.unsafelyCastedMutableRawPtr, &owner, &ownerDefaulted)
            SetSecurityDescriptorOwner(&header, owner, ownerDefaulted.boolValue)
        }
        do {
            var group: PSID? = nil
            var groupDefaulted = false as WindowsBool
            GetSecurityDescriptorGroup(psd.unsafelyCastedMutableRawPtr, &group, &groupDefaulted)
            SetSecurityDescriptorGroup(&header, group, groupDefaulted.boolValue)
        }
        do {
            var daclPresent = false as WindowsBool
            var dacl: PACL? = nil
            var daclDefaulted = false as WindowsBool
            GetSecurityDescriptorDacl(psd.unsafelyCastedMutableRawPtr, &daclPresent, &dacl, &daclDefaulted)
            SetSecurityDescriptorDacl(&header, daclPresent.boolValue, dacl, daclDefaulted.boolValue)
        }
        do {
            var saclPresent = false as WindowsBool
            var sacl: PACL? = nil
            var saclDefaulted = false as WindowsBool
            GetSecurityDescriptorSacl(psd.unsafelyCastedMutableRawPtr, &saclPresent, &sacl, &saclDefaulted)
            SetSecurityDescriptorSacl(&header, saclPresent.boolValue, sacl, saclDefaulted.boolValue)
        }
        precondition(IsValidSecurityDescriptor(&header))
        self.rawSdHeader = header
    }


    package func withSdView<R: ~Copyable, E: Error>(_ body: (WindowsRawSecurityDescriptor.View) throws(E) -> R) throws(E) -> R {
        var header = rawSdHeader
        return try withUnsafePointer(to: &header) { sdPtr throws(E) in
            precondition(IsValidSecurityDescriptor(.init(mutating: sdPtr)))
            let sdView = WindowsRawSecurityDescriptor.View(psd: .init(unownedPointer: sdPtr))
            return try body(sdView)
        }
    }


    /// The control flags of the security descriptor
    public var control: WindowsSecurityDescriptorControl {
        get {
            return withSdView { $0.control }
        }
        @_lifetime(self: copy self)
        set {
            var header = rawSdHeader
            let writableBits = WindowsSecurityDescriptorControl.WrittableControlFlags.all.rawValue
            SetSecurityDescriptorControl(&header, writableBits, newValue.rawValue & writableBits)
            self.rawSdHeader = header
        }
    }

}

#endif
