#if canImport(WinSDK)

import PlatformCLib


/// An unowned view of a Windows Security Descriptor
public struct WindowsSecurityDescriptorView: ~Escapable {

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


    /// Make a detached copy of the security descriptor as an absolute one.
    ///
    /// Works whether the viewed security descriptor is self-relative or absolute.
    public func detachAsAbsolute() -> WindowsAbsoluteSecurityDescriptor {
        if self.control.contains(.selfRelative) {
            return try! .init(converting: psd)
        } else {
            return try! .init(copying: psd)
        }
    }

}



extension WindowsSecurityDescriptorView {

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

    /// The DACL
    public var dacl: WindowsRawAcl.View? {
        @_lifetime(copy self)
        get {
            WindowsRawAclStateView(unsafeExtractingFromPSD: psd, type: .dacl).value
        }
    }

    /// The SACL
    public var sacl: WindowsRawAcl.View? {
        @_lifetime(copy self)
        get {
            WindowsRawAclStateView(unsafeExtractingFromPSD: psd, type: .sacl).value
        }
    }

    /// The first mandatory label in the SACL, which is the one Windows uses, or `nil` if there is none
    /// or its SID is not a label SID
    ///
    /// A label with ``WindowsACEFlags/inheritOnly`` only applies to child items, so Windows treats the
    /// item itself as unlabeled.
    public var mandatoryLabel: WindowsMandatoryLabel? {
        guard let sacl = self.sacl else { return nil }
        return .init(firstIn: sacl)
    }


    /// The owner SID
    public var owner: WindowsSid.View? {
        @_lifetime(copy self)
        get {
            WindowsSid.View.make(unsafeExtractingOwnerFromPSD: psd)?.sid
        }
    }


    /// The group SID
    public var group: WindowsSid.View? {
        @_lifetime(copy self)
        get {
            WindowsSid.View.make(unsafeExtractingGroupFromPSD: psd)?.sid
        }
    }


    package var tempAbsoluteView: WindowsSecurityDescriptorTempAbsoluteView {
        @_lifetime(copy self)
        get {
            return .init(psd: psd)
        }
    }

}



extension WindowsSecurityDescriptorView: @unchecked Sendable {}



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


    package func withSdView<R: ~Copyable, E: Error>(_ body: (WindowsSecurityDescriptorView) throws(E) -> R) throws(E) -> R {
        var header = rawSdHeader
        return try withUnsafePointer(to: &header) { sdPtr throws(E) in
            precondition(IsValidSecurityDescriptor(.init(mutating: sdPtr)))
            let sdView = WindowsSecurityDescriptorView(psd: .init(unownedPointer: sdPtr))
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
