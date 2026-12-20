#if canImport(WinSDK)

import PlatformCLib
import SystemPackage


/// Wrapper of a Windows `SECURITY_DESCRIPTOR`, in either of its two formats.
///
/// ``control`` reports the current format through
/// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/selfRelative``:
/// - Self-relative: one buffer holds the header and all the members. Security descriptors read from the system have
///   this format.
/// - Absolute: the header points to separately allocated members. Security descriptors made by
///   ``init(control:dacl:sacl:owner:group:)`` have this format.
///
/// Every member can be read and modified in both formats. Reading never changes the format. Modifying the DACL, the
/// SACL, the owner or the group of a self-relative descriptor first converts it to absolute, which allocates a copy of
/// each member, and it stays absolute afterwards. Modifying ``control`` happens in place in both formats. Use
/// ``makeAbsolute()`` and ``makeSelfRelative()`` to get a copy in a specific format.
public struct WindowsRawSecurityDescriptor: ~Copyable {

    // The whole descriptor when self-relative, only the header when absolute.
    private var _psd: UnsafeOwnedMutableAutoPointer<SECURITY_DESCRIPTOR>
    // The members `_psd` points to when absolute. They stay empty while self-relative, since `_psd` then holds them.
    private var _dacl: WindowsRawAclState
    private var _sacl: WindowsRawAclState
    private var _owner: WindowsSid?
    private var _group: WindowsSid?

    package var psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR> {
        @_lifetime(borrow self)
        get { _psd.unownedView().immutableCast() }
    }

    private var isSelfRelative: Bool {
        control.contains(.selfRelative)
    }

    package init(
        psd: consuming UnsafeOwnedAutoPointer<SECURITY_DESCRIPTOR>,
        dacl: consuming WindowsRawAclState = .absent,
        sacl: consuming WindowsRawAclState = .absent,
        owner: WindowsSid? = nil,
        group: WindowsSid? = nil
    ) {

        self._psd = psd.unsafeMutableCast()
        self._dacl = dacl
        self._owner = owner
        self._group = group
        self._sacl = sacl

        preconditionValid()

    }

    /// Create a new security descriptor from an existing pointer to a SECURITY_DESCRIPTOR and its components.
    /// 
    /// - Parameters:
    ///   - sdPtr: A pointer to a SECURITY_DESCRIPTOR, whose ownership is transferred to this new instance.
    ///   - deallocator: A C function that frees the SECURITY_DESCRIPTOR, such as `{ LocalFree($0) }`. It is called
    ///     once, when this instance no longer needs the SECURITY_DESCRIPTOR.
    ///   - dacl: The DACL associated with the SECURITY_DESCRIPTOR pointer.
    ///   - sacl: The SACL associated with the SECURITY_DESCRIPTOR pointer.
    ///   - owner: The owner SID associated with the SECURITY_DESCRIPTOR pointer.
    ///   - group: The group SID associated with the SECURITY_DESCRIPTOR pointer.
    /// 
    /// - Attention: The memory must be writable, since ``control`` is modified in place. For an absolute descriptor,
    ///              the components must match the members of the SECURITY_DESCRIPTOR. A self-relative descriptor holds
    ///              its members itself, so the components must be left out.
    public init(
        unsafeOwningSdPtr sdPtr: PSECURITY_DESCRIPTOR,
        deallocator: @convention(c) (UnsafeMutableRawPointer) -> Void,
        dacl: consuming WindowsRawAclState = .absent,
        sacl: consuming WindowsRawAclState = .absent,
        owner: WindowsSid? = nil,
        group: WindowsSid? = nil
    ) {
        self.init(
            psd: .init(
                owningPointer: sdPtr.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self),
                allocator: .custom(deallocator)
            ),
            dacl: dacl,
            sacl: sacl,
            owner: owner,
            group: group
        )
    }

    /// Creates a new absolute security descriptor with the given components.
    /// 
    /// - Parameters:
    ///   - control: The control flags for the security descriptor.
    ///   - dacl: The DACL associated with the security descriptor.
    ///   - sacl: The SACL associated with the security descriptor.
    ///   - owner: The owner SID associated with the security descriptor.
    ///   - group: The group SID associated with the security descriptor.
    public init(
        control: WindowsSecurityDescriptorControl? = nil,
        dacl: consuming WindowsRawAclState = .absent,
        sacl: consuming WindowsRawAclState = .absent,
        owner: WindowsSid? = nil,
        group: WindowsSid? = nil
    ) {
        let psd = UnsafeOwnedAutoPointer<SECURITY_DESCRIPTOR>.swiftAllocate(capacity: 1)
        InitializeSecurityDescriptor(psd.unsafelyCastedMutableRawPtr, DWORD(SECURITY_DESCRIPTOR_REVISION))
        if let control {
            // SetSecurityDescriptorControl rejects the whole call (without changing
            // anything) unless both parameters stay within the writable control bits.
            let writableBits = WindowsSecurityDescriptorControl.WrittableControlFlags.all.rawValue
            SetSecurityDescriptorControl(
                psd.unsafelyCastedMutableRawPtr,
                writableBits,
                control.rawValue & writableBits
            )
        }
        Self.unsafeApplyAclState(dacl, to: psd.unsafelyCastedMutableRawPtr, type: .dacl)
        Self.unsafeApplyAclState(sacl, to: psd.unsafelyCastedMutableRawPtr, type: .sacl)
        SetSecurityDescriptorOwner(psd.unsafelyCastedMutableRawPtr, owner?.psid.unsafelyCastedMutableRawPtr, false)
        SetSecurityDescriptorGroup(psd.unsafelyCastedMutableRawPtr, group?.psid.unsafelyCastedMutableRawPtr, false)
        self.init(psd: psd, dacl: dacl, sacl: sacl, owner: owner, group: group)
    }

    fileprivate static func unsafeApplyAclState(
        _ state: borrowing WindowsRawAclState,
        to psdPtr: PSECURITY_DESCRIPTOR,
        type: WindowsACLType
    ) {
        // Without the present flag, the Set functions only clear that flag and ignore their other parameters. Setting a
        // NULL ACL first is what clears the defaulted flag and the pointer to the previous ACL.
        switch type {
            case .dacl:
                switch state {
                    case .absent:
                        SetSecurityDescriptorDacl(psdPtr, true, nil, false)
                        SetSecurityDescriptorDacl(psdPtr, false, nil, false)
                    case .null:             SetSecurityDescriptorDacl(psdPtr, true, nil, false)
                    case .acl(let acl):     SetSecurityDescriptorDacl(psdPtr, true, acl.pacl.unsafelyCastedMutableRawPtr, false)
                }
            case .sacl:
                switch state {
                    case .absent:
                        SetSecurityDescriptorSacl(psdPtr, true, nil, false)
                        SetSecurityDescriptorSacl(psdPtr, false, nil, false)
                    case .null:             SetSecurityDescriptorSacl(psdPtr, true, nil, false)
                    case .acl(let acl):     SetSecurityDescriptorSacl(psdPtr, true, acl.pacl.unsafelyCastedMutableRawPtr, false)
                }
        }
    }

    /// Get an unowned view of the security descriptor
    public var view: View {
        @_lifetime(borrow self)
        get { .init(psd: psd) }
    }

    /// Create an independent copy of the security descriptor in the same format, with the same control flags.
    public func copy() -> WindowsRawSecurityDescriptor {
        view.detach()
    }

    /// Create an absolute copy of the security descriptor, with the same control flags except
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/selfRelative``.
    public func makeAbsolute() -> WindowsRawSecurityDescriptor {
        view.detachAsAbsolute()
    }

    /// Create a self-relative copy of the security descriptor, with the same control flags except
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/selfRelative``.
    public func makeSelfRelative() -> WindowsRawSecurityDescriptor {
        view.detachAsSelfRelative()
    }

    private mutating func ensureAbsolute() {
        guard isSelfRelative else { return }
        self = makeAbsolute()
    }

    fileprivate func preconditionValid(file: StaticString = #file, line: UInt = #line) {

        precondition(IsValidSecurityDescriptor(_psd.unsafeRawPtr), "Invalid security descriptor", file: file, line: line)

        let control = self.control

        if control.contains(.selfRelative) {
            precondition(
                _dacl.isAbsent && _sacl.isAbsent && _owner == nil && _group == nil,
                "A self-relative SECURITY_DESCRIPTOR holds its members itself",
                file: file,
                line: line
            )
            return
        }

        // For .absent only the control bit is checked: clearing the present flag leaves the
        // ACL pointer field untouched, so a stale pointer may legitimately remain behind it.
        switch _dacl {
            case .absent:
                precondition(control.contains(.daclPresent) == false, "DACL state mismatch, expected absent", file: file, line: line)
            case .null:
                precondition(control.contains(.daclPresent), "DACL state mismatch, expected null", file: file, line: line)
                precondition(_psd.pointee.Dacl == nil, "DACL pointer mismatch, expected null", file: file, line: line)
            case .acl(let acl):
                precondition(control.contains(.daclPresent), "DACL state mismatch, expected present", file: file, line: line)
                precondition(_psd.pointee.Dacl == acl.pacl.unsafelyCastedMutableRawPtr, "DACL pointer mismatch", file: file, line: line)
        }

        switch _sacl {
            case .absent:
                precondition(control.contains(.saclPresent) == false, "SACL state mismatch, expected absent", file: file, line: line)
            case .null:
                precondition(control.contains(.saclPresent), "SACL state mismatch, expected null", file: file, line: line)
                precondition(_psd.pointee.Sacl == nil, "SACL pointer mismatch, expected null", file: file, line: line)
            case .acl(let acl):
                precondition(control.contains(.saclPresent), "SACL state mismatch, expected present", file: file, line: line)
                precondition(_psd.pointee.Sacl == acl.pacl.unsafelyCastedMutableRawPtr, "SACL pointer mismatch", file: file, line: line)
        }

        let sidPtr = switch _owner {
            case .some(let sid): sid.psid.unsafelyCastedMutableRawPtr
            case .none: nil as UnsafeMutableRawPointer?
        }
        precondition(_psd.pointee.Owner == sidPtr, "Owner SID pointer mismatch", file: file, line: line)

        let groupSidPtr = switch _group {
            case .some(let sid): sid.psid.unsafelyCastedMutableRawPtr
            case .none: nil as UnsafeMutableRawPointer?
        }
        precondition(_psd.pointee.Group == groupSidPtr, "Group SID pointer mismatch", file: file, line: line)

    }

    /// Access the underlying SECURITY_DESCRIPTOR pointer within a closure for reading.
    ///
    /// - Parameter body: A closure for accessing the SECURITY_DESCRIPTOR pointer.
    ///
    /// The pointer refers to the descriptor in its current format, which is not converted.
    ///
    /// - Warning: Do not return or store the pointer outside the closure. The pointer is mutable only because the
    ///            Win32 APIs take `PSECURITY_DESCRIPTOR`, do not modify the descriptor or anything it references
    ///            through it. Use ``withUnsafeMutableSdPtr(_:)`` for modifications.
    public func withUnsafeSdPtr<R: ~Copyable, E: Error>(_ body: (PSECURITY_DESCRIPTOR) throws(E) -> R) throws(E) -> R {
        return try body(_psd.unsafeRawPtr)
    }

    /// Access the underlying SECURITY_DESCRIPTOR pointer within a closure for modification.
    ///
    /// - Parameter body: A closure for accessing and modifying the SECURITY_DESCRIPTOR pointer.
    ///
    /// A self-relative descriptor is converted to absolute first, since the Win32 APIs that set a member reject the
    /// self-relative format.
    ///
    /// - Warning: Do not return or store the pointer outside the closure. The owner, group, DACL and SACL of the
    ///            descriptor must keep referring to the members of this instance, which is checked after the closure
    ///            returns or throws.
    public mutating func withUnsafeMutableSdPtr<R: ~Copyable, E: Error>(_ body: (PSECURITY_DESCRIPTOR) throws(E) -> R) throws(E) -> R {
        ensureAbsolute()
        defer { preconditionValid() }
        return try body(_psd.unsafeRawPtr)
    }

}



// Every mutation of the descriptor and the members it points to, including the conversion to absolute, goes through
// mutating members. Borrowing members only read them and may make temporaries but never write back to self, and the
// descriptor only points to memory owned by this instance, so concurrent borrows are safe; @unchecked only because the
// stored pointer wrapper is not Sendable.
extension WindowsRawSecurityDescriptor: @unchecked Sendable {}



extension WindowsRawSecurityDescriptor {

    /// The revision number of the security descriptor.
    public var revision: DWORD {
        var revision = 0 as DWORD
        var control = 0 as SECURITY_DESCRIPTOR_CONTROL
        GetSecurityDescriptorControl(_psd.unsafeRawPtr, &control, &revision)
        return revision
    }

    /// The control flags of the security descriptor.
    ///
    /// Setting the flags changes the writable ones in place, without converting the format of the descriptor. The
    /// flags that are not writable can still change along with the descriptor:
    /// - ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/selfRelative`` reports the current format, which
    ///   changes when a member is modified, see ``WindowsRawSecurityDescriptor``.
    /// - The present and defaulted flags of a member are written together with that member. Modifying a member means
    ///   specifying it explicitly, which clears its defaulted flag.
    public var control: WindowsSecurityDescriptorControl {
        get {
            return .make(unsafeExtractingFromPSD: psd).control
        }
        set {
            // See `init(control:...)`: both parameters must stay within the writable
            // control bits, or the call fails as a whole without changing anything.
            let writableBits = WindowsSecurityDescriptorControl.WrittableControlFlags.all.rawValue
            SetSecurityDescriptorControl(
                _psd.unsafeRawPtr,
                writableBits,
                newValue.rawValue & writableBits
            )
        }
    }

    // Lends out an ACL slot of a self-relative descriptor as if it were owned. The deallocator frees nothing, so the
    // buffer stays intact however the access ends. Only for a `_read`, which keeps the result from outliving the buffer.
    private static func unsafeBorrowedAclState(_ state: WindowsRawAclState.View) -> WindowsRawAclState {
        return switch state {
            case .absent: .absent
            case .null: .null
            case .acl(let acl): .acl(.init(pacl: .init(owningPointer: acl.pacl.unsafeRawPtr, allocator: .custom { _ in })))
        }
    }

    /// The DACL state.
    ///
    /// Reading never copies the ACL. Any modifying access, even one that leaves the ACL as it was, converts a
    /// self-relative descriptor to absolute and clears
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/daclDefaulted``.
    public var dacl: WindowsRawAclState {
        _read {
            if isSelfRelative {
                let state = Self.unsafeBorrowedAclState(view.dacl)
                yield state
            } else {
                yield _dacl
            }
        }
        _modify {
            ensureAbsolute()
            // In a defer so the pointer is re-applied even when the caller throws during the
            // access, which aborts the coroutine and skips any code after the yield.
            defer { Self.unsafeApplyAclState(_dacl, to: _psd.unsafeRawPtr, type: .dacl) }
            yield &_dacl
        }
    }

    /// The SACL state.
    ///
    /// Reading never copies the ACL. Any modifying access, even one that leaves the ACL as it was, converts a
    /// self-relative descriptor to absolute and clears
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/saclDefaulted``.
    public var sacl: WindowsRawAclState {
        _read {
            if isSelfRelative {
                let state = Self.unsafeBorrowedAclState(view.sacl)
                yield state
            } else {
                yield _sacl
            }
        }
        _modify {
            ensureAbsolute()
            defer { Self.unsafeApplyAclState(_sacl, to: _psd.unsafeRawPtr, type: .sacl) }
            yield &_sacl
        }
    }

    /// The first mandatory label in the SACL, which is the one Windows uses, or `nil` if there is none
    /// or its SID is not a label SID
    ///
    /// A label with ``WindowsACEFlags/inheritOnly`` only applies to child items, so Windows treats the
    /// item itself as unlabeled.
    public var mandatoryLabel: WindowsMandatoryLabel? {
        view.mandatoryLabel
    }

    /// The owner SID, if present.
    ///
    /// Setting it converts a self-relative descriptor to absolute and clears
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/ownerDefaulted``.
    ///
    /// - Note: Each read from a self-relative descriptor allocates a copy of the SID. Use ``ownerView`` to 
    ///         read it without copying.
    public var owner: WindowsSid? {
        get { isSelfRelative ? view.owner?.detach() : _owner }
        set {
            ensureAbsolute()
            SetSecurityDescriptorOwner(_psd.unsafeRawPtr, newValue?.psid.unsafelyCastedMutableRawPtr, false)
            _owner = newValue
        }
    }

    /// The group SID, if present.
    ///
    /// Setting it converts a self-relative descriptor to absolute and clears
    /// ``WindowsSecurityDescriptorControl/ReadOnlyControlFlags/groupDefaulted``.
    ///
    /// - Note: Each read from a self-relative descriptor allocates a copy of the SID. Use ``groupView`` to 
    ///         read it without copying.
    public var group: WindowsSid? {
        get { isSelfRelative ? view.group?.detach() : _group }
        set {
            ensureAbsolute()
            SetSecurityDescriptorGroup(_psd.unsafeRawPtr, newValue?.psid.unsafelyCastedMutableRawPtr, false)
            _group = newValue
        }
    }


    /// The view of the owner SID, if present.
    /// 
    /// - Seealso: ``owner``
    public var ownerView: WindowsSid.View? {
        @_lifetime(borrow self) get { view.owner }
    }


    /// The view of the group SID, if present.
    /// 
    /// - Seealso: ``group``
    public var groupView: WindowsSid.View? {
        @_lifetime(borrow self) get { view.group }
    }


    /// Removes the owner SID from the security descriptor.
    public mutating func removeOwner() {
        self.owner = nil
    }


    /// Removes the group SID from the security descriptor.
    public mutating func removeGroup() {
        self.group = nil
    }

}



extension WindowsRawSecurityDescriptor {

    package static func makeForCurrentUser(fromPosixPermissions posixPermissions: FilePermissions, forDir: Bool = false) throws(LowLevelError) -> Self {

        let processToken = try WindowsProcessToken.current()

        let tokenUserPtr = try processToken.getUser()
        let userSidPtr = tokenUserPtr.pointee.User.Sid

        let groupSidPtr = try processToken.getPrimaryGroups()
        let primaryGroupSid = groupSidPtr.pointee.PrimaryGroup

        let userSidLength = GetLengthSid(userSidPtr)
        let userSidBuffer = UnsafeOwnedRawAutoPointer.swiftAllocate(byteCount: Int(userSidLength), alignment: MemoryLayout<WCHAR>.alignment)
        try execThrowingCFunction {
            CopySid(userSidLength, userSidBuffer.unsafelyCastedMutableRawPtr, userSidPtr)
        }

        let groupSidLength = GetLengthSid(primaryGroupSid)
        let groupSidBuffer = UnsafeOwnedRawAutoPointer.swiftAllocate(byteCount: Int(groupSidLength), alignment: MemoryLayout<WCHAR>.alignment)
        try execThrowingCFunction {
            CopySid(groupSidLength, groupSidBuffer.unsafelyCastedMutableRawPtr, primaryGroupSid)
        }

        let dacl = try WindowsRawAcl(
            fromPosixPermissions: posixPermissions, 
            ownerSidPtr: userSidPtr != nil ? .init(unownedPointer: userSidPtr!) : nil,
            groupSidPtr: primaryGroupSid != nil ? .init(unownedPointer: primaryGroupSid!) : nil,
            forDir: forDir
        )

        let securityDescriptorPtr = UnsafeOwnedAutoPointer<SECURITY_DESCRIPTOR>.swiftAllocate(capacity: 1)
        try execThrowingCFunction {
            InitializeSecurityDescriptor(securityDescriptorPtr.unsafelyCastedMutableRawPtr, DWORD(SECURITY_DESCRIPTOR_REVISION))
        }
        try execThrowingCFunction {
            SetSecurityDescriptorOwner(securityDescriptorPtr.unsafelyCastedMutableRawPtr, userSidBuffer.unsafelyCastedMutableRawPtr, false)
        }
        try execThrowingCFunction {
            SetSecurityDescriptorGroup(securityDescriptorPtr.unsafelyCastedMutableRawPtr, groupSidBuffer.unsafelyCastedMutableRawPtr, false)
        }
        try execThrowingCFunction {
            SetSecurityDescriptorDacl(securityDescriptorPtr.unsafelyCastedMutableRawPtr, true, dacl.pacl.unsafelyCastedMutableRawPtr, false)
        }

        return .init(
            psd: securityDescriptorPtr,
            dacl: .acl(dacl),
            sacl: .absent,
            owner: .init(psid: userSidBuffer),
            group: .init(psid: groupSidBuffer)
        )

    }

}

#endif 
