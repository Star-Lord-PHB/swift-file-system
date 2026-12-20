#if canImport(WinSDK)

import PlatformCLib


/// The state of an Windows ACL slot (DACL or SACL) of a security descriptor, owning the ACL when one is present.
public enum WindowsRawAclState: ~Copyable, Sendable {

    /// The ACL is not specified
    /// 
    /// When creating a new file, this state means that the file will inherit the ACL from its parent directory.
    case absent
    /// The ACL is specified but is NULL, granting everyone full access for a DACL
    case null
    /// The ACL is specified and is present
    case acl(WindowsRawAcl)

    /// The case of the ACL state, without the associated value.
    public var `case`: Case {
        return switch self {
            case .absent:  .absent
            case .null:    .null
            case .acl:     .acl
        }
    }

    /// The unowned view to the ACL value, if present.
    public var value: WindowsRawAcl.View? {
        @_lifetime(borrow self)
        get {
            switch self {
                case .absent: return nil
                case .null: return nil
                case .acl(let acl): return acl.view
            }
        }
    }

    /// Get an unowned view of the ACL state.
    public var view: View {
        @_lifetime(borrow self)
        get {
            switch self {
                case .absent: return .absent
                case .null: return .null
                case .acl(let acl): return .acl(acl.view)
            }
        }
    }

    /// Whether the ACL state is `.absent`.
    public var isAbsent: Bool {
        switch self {
            case .absent:  return true
            case .null:    return false
            case .acl:     return false
        }
    }

    /// Whether the ACL state is `.null`.
    public var isNull: Bool {
        switch self {
            case .absent:  return false
            case .null:    return true
            case .acl:     return false
        }
    }

    /// Update the ACL by adding new rules described by the given ``WindowsExplicitAccessArray``, and create a new 
    /// one if not exist.
    public mutating func addEntries(_ entries: WindowsExplicitAccessArray) {
        switch consume self {
            case .acl(var acl):
                acl.addEntries(entries)
                self = .acl(acl)
            case .absent:
                self = .acl(.init(entries: entries))
            case .null:
                self = .acl(.init(entries: entries))
        }
    }

    package mutating func insertAce(_ ace: WindowsRawAceView, at index: Int) {
        switch consume self {
            case .acl(var acl):
                acl.insertAce(ace, at: index)
                self = .acl(acl)
            case .absent:
                var newAcl = WindowsRawAcl()
                newAcl.insertAce(ace, at: index)
                self = .acl(newAcl)
            case .null:
                var newAcl = WindowsRawAcl()
                newAcl.insertAce(ace, at: index)
                self = .acl(newAcl)
        }
    }

    package mutating func appendAce(_ ace: WindowsRawAceView) {
        switch consume self {
            case .acl(var acl):
                acl.appendAce(ace)
                self = .acl(acl)
            case .absent:
                var newAcl = WindowsRawAcl()
                newAcl.appendAce(ace)
                self = .acl(newAcl)
            case .null:
                var newAcl = WindowsRawAcl()
                newAcl.appendAce(ace)
                self = .acl(newAcl)
        }
    }

    package mutating func appendAceList(from acl: WindowsRawAcl.View, range: some RangeExpression<Int>) {
        switch consume self {
            case .acl(var selfAcl):
                selfAcl.appendAceList(from: acl, range: range)
                self = .acl(selfAcl)
            case .absent:
                var newAcl = WindowsRawAcl()
                newAcl.appendAceList(from: acl, range: range)
                self = .acl(newAcl)
            case .null:
                var newAcl = WindowsRawAcl()
                newAcl.appendAceList(from: acl, range: range)
                self = .acl(newAcl)
        }
    }

    /// Takes the ACL value out of an `.acl` state, leaving `newState` behind
    /// 
    /// The state always becomes `newState` even when there was no ACL to take.
    public mutating func take(leaving newState: consuming WindowsRawAclState) -> WindowsRawAcl? {
        switch consume self {
            case .acl(let acl):
                self = newState
                return acl
            case .absent:
                self = newState
                return nil
            case .null:
                self = newState
                return nil
        }
    }


    /// Creates an independent copy of the state, including its own copy of the ACL if one is present.
    public func copy() -> WindowsRawAclState {
        switch self {
            case .absent: return .absent
            case .null: return .null
            case .acl(let acl): return .acl(acl.copy())
        }
    }

}



extension WindowsRawAclState {

    /// The case of an ACL state, without the associated value.
    public enum Case: Sendable, Equatable, Hashable, CustomStringConvertible {
        /// The ACL is not specified
        case absent
        /// The ACL is specified but is NULL, granting everyone full access for a DACL
        case null
        /// The ACL is specified and is present
        case acl

        @inlinable
        public var description: String {
            switch self {
                case .absent:  "absent"
                case .null:    "null"
                case .acl:     "acl"
            }
        }
    }

}



extension WindowsRawAclState {

    /// An unowned view of a Windows ACL slot (DACL or SACL) as stored in a security descriptor
    public enum View: ~Escapable, Sendable {

        /// The ACL is not specified
        case absent
        /// The ACL is specified but is NULL, granting everyone full access for a DACL
        case null
        /// The ACL is specified and is present
        case acl(WindowsRawAcl.View)

        /// The case of the ACL state, without the associated value.
        public var `case`: Case {
            return switch self {
                case .absent:  .absent
                case .null:    .null
                case .acl:     .acl
            }
        }

        /// The unowned view to the ACL value, if present.
        public var value: WindowsRawAcl.View? {
            @_lifetime(copy self)
            get {
                switch self {
                    case .absent, .null: return nil
                    case .acl(let view): return view
                }
            }
        }

        /// Whether the ACL state is `.absent`.
        public var isAbsent: Bool {
            switch self {
                case .absent:     return true
                case .acl, .null: return false
            }
        }

        /// Whether the ACL state is `.null`.
        public var isNull: Bool {
            switch self {
                case .absent, .acl: return false
                case .null: return true
            }
        }

        /// Copies the unowned view into a standalone ``WindowsRawAclState``.
        public func detach() -> WindowsRawAclState {
            switch self {
                case .absent: return .absent
                case .null: return .null
                case .acl(let view): return .acl(view.detach())
            }
        }

    }

}



extension WindowsRawAclState.View {

    @_lifetime(copy psd)
    package init(unsafeExtractingFromPSD psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>, type: WindowsACLType) {

        precondition(IsValidSecurityDescriptor(psd.unsafelyCastedMutableRawPtr), "Invalid SECURITY_DESCRIPTOR pointer")

        var aclPtr = nil as PACL?
        var aclPresent = false as WindowsBool
        var aclDefaulted = false as WindowsBool

        switch type {
            case .dacl: GetSecurityDescriptorDacl(psd.unsafelyCastedMutableRawPtr, &aclPresent, &aclPtr, &aclDefaulted)
            case .sacl: GetSecurityDescriptorSacl(psd.unsafelyCastedMutableRawPtr, &aclPresent, &aclPtr, &aclDefaulted)
        }

        guard aclPresent.boolValue else {
            self = .absent
            return
        }

        switch aclPtr {
            case .some(let aclPtr): self = .acl(.init(pacl: .init(unownedPointer: aclPtr)))
            case .none: self = .null
        }

    }

}


#endif
