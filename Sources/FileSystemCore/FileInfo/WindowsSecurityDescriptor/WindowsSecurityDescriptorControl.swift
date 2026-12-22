#if canImport(WinSDK)

import PlatformCLib



/// The control flags of a Windows Security Descriptor
public struct WindowsSecurityDescriptorControl: Sendable, Equatable, Hashable, ExpressibleByArrayLiteral, CustomStringConvertible {

    /// The native SECURITY_DESCRIPTOR_CONTROL value
    public let rawValue: SECURITY_DESCRIPTOR_CONTROL

    /// Creates from the native SECURITY_DESCRIPTOR_CONTROL value
    public init(unsafeRawValue: SECURITY_DESCRIPTOR_CONTROL) {
        self.rawValue = unsafeRawValue
    }
    /// Creates from a set of modificable flags as WrittableControlFlags
    public init(rawValue: WrittableControlFlags) {
        self.rawValue = rawValue.rawValue
    }
    public init(arrayLiteral elements: WrittableControlFlags...) {
        self.rawValue = elements.reduce(into: .zero) { $0 |= $1.rawValue }
    }

    /// Whether the control flags contains the given flags
    public func contains(_ flag: ReadOnlyControlFlags) -> Bool {
        return (self.rawValue & flag.rawValue) == flag.rawValue
    }

    /// Inserts the given flags into the control flags
    public mutating func insert(_ flag: WrittableControlFlags) {
        self = self.union(flag)
    }

    /// Union the given flags into the control flags
    public mutating func formUnion(_ flag: WrittableControlFlags) {
        self = self.union(flag)
    }

    /// Creates a new instance that is the union of the current flags and the given flags
    public func union(_ flag: WrittableControlFlags) -> Self {
        return .init(unsafeRawValue: self.rawValue | flag.rawValue)
    }

    /// Intersects the control flags with the given flags
    public mutating func formIntersection(_ flag: WrittableControlFlags) {
        self = self.intersection(flag)
    }

    /// Creates a new instance that is the intersection of the current flags and the given flags
    public func intersection(_ flag: WrittableControlFlags) -> Self {
        return .init(unsafeRawValue: self.rawValue & flag.rawValue)
    }

    /// Creates a new instance by subtracting the given flags from the current flags
    public func removing(_ flag: WrittableControlFlags) -> Self {
        return .init(unsafeRawValue: self.rawValue & ~flag.rawValue)
    }

    /// Removes the given flags from the control flags
    public mutating func remove(_ flag: WrittableControlFlags) {
        self = self.removing(flag)
    }

    /// Removes the given flags from the control flags
    public mutating func subtract(_ flag: WrittableControlFlags) {
        self = self.removing(flag)
    }

    /// Create a new instance by subtracting the given flags from the current flags
    public func subtracting(_ flag: WrittableControlFlags) -> Self {
        return self.removing(flag)
    }

    /// `SE_DACL_PROTECTED`
    public static var daclProtected: Self { [.daclProtected] }
    /// `SE_SACL_PROTECTED`
    public static var saclProtected: Self { [.saclProtected] }
    /// `SE_DACL_AUTO_INHERIT_REQ`
    public static var daclAutoInheritReq: Self { [.daclAutoInheritReq] }
    /// `SE_SACL_AUTO_INHERIT_REQ`
    public static var saclAutoInheritReq: Self { [.saclAutoInheritReq] }
    /// `SE_DACL_AUTO_INHERITED`
    public static var daclAutoInherited: Self { [.daclAutoInherited] }
    /// `SE_SACL_AUTO_INHERITED`
    public static var saclAutoInherited: Self { [.saclAutoInherited] }

    @inlinable
    public var description: String {
        let allWithNameAsArray = [
            (.daclAutoInheritReq, "daclAutoInheritReq"), (.daclAutoInherited, "daclAutoInherited"), (.daclDefaulted, "daclDefaulted"), 
            (.daclPresent, "daclPresent"), (.daclProtected, "daclProtected"), (.groupDefaulted, "groupDefaulted"), 
            (.ownerDefaulted, "ownerDefaulted"), (.rmControlValid, "rmControlValid"), (.saclAutoInheritReq, "saclAutoInheritReq"), 
            (.saclAutoInherited, "saclAutoInherited"), (.saclDefaulted, "saclDefaulted"), (.saclPresent, "saclPresent"), 
            (.saclProtected, "saclProtected"), (.selfRelative, "selfRelative"), (.daclUntrusted, "daclUntrusted"),
            (.serverSecurity, "serverSecurity"),
        ] as [(ReadOnlyControlFlags, StaticString)]
        let flagDescriptions = allWithNameAsArray
            .compactMap { (flag, name) in
                self.contains(flag) ? name.description : nil
            }
            .joined(separator: ", ")
        return "0x\(String(rawValue, radix: 16)) [\(flagDescriptions)]"
    }


    /// The control flags of a Windows Security Descriptor that can be modified
    public struct WrittableControlFlags: Sendable, ExpressibleByArrayLiteral, Equatable, Hashable {
        /// The native SECURITY_DESCRIPTOR_CONTROL value
        public let rawValue: SECURITY_DESCRIPTOR_CONTROL
        private init(rawValue: SECURITY_DESCRIPTOR_CONTROL) {
            self.rawValue = rawValue
        }
        /// Creates a new instance by combining the given flags
        public init(arrayLiteral elements: Self...) {
            var rawValue = 0 as SECURITY_DESCRIPTOR_CONTROL
            for element in elements {
                rawValue |= element.rawValue
            }
            self.rawValue = rawValue
        }
        /// Creates a new instance by combining two sets of flags
        public static func | (lhs: Self, rhs: Self) -> Self {
            return .init(rawValue: lhs.rawValue | rhs.rawValue)
        }
        /// `SE_DACL_PROTECTED`
        public static var daclProtected: Self { .init(rawValue: .init(SE_DACL_PROTECTED)) }
        /// `SE_SACL_PROTECTED`
        public static var saclProtected: Self { .init(rawValue: .init(SE_SACL_PROTECTED)) }
        /// `SE_DACL_AUTO_INHERIT_REQ`
        public static var daclAutoInheritReq: Self { .init(rawValue: .init(SE_DACL_AUTO_INHERIT_REQ)) }
        /// `SE_SACL_AUTO_INHERIT_REQ`
        public static var saclAutoInheritReq: Self { .init(rawValue: .init(SE_SACL_AUTO_INHERIT_REQ)) }
        /// `SE_DACL_AUTO_INHERITED`
        public static var daclAutoInherited: Self { .init(rawValue: .init(SE_DACL_AUTO_INHERITED)) }
        /// `SE_SACL_AUTO_INHERITED`
        public static var saclAutoInherited: Self { .init(rawValue: .init(SE_SACL_AUTO_INHERITED)) }
        /// All flags that can be modified
        public static var all: Self {
            [
                .daclProtected, .saclProtected, .daclAutoInheritReq, .saclAutoInheritReq,
                .daclAutoInherited, .saclAutoInherited,
            ]
        }
    }


    /// The control flags of a Windows Security Descriptor that can be read
    public struct ReadOnlyControlFlags: Sendable, OptionSet, Equatable, Hashable {
        /// The native SECURITY_DESCRIPTOR_CONTROL value
        public let rawValue: SECURITY_DESCRIPTOR_CONTROL
        /// Creates from the native SECURITY_DESCRIPTOR_CONTROL value
        public init(rawValue: SECURITY_DESCRIPTOR_CONTROL) {
            self.rawValue = rawValue
        }
        /// `SE_DACL_AUTO_INHERIT_REQ`
        public static var daclAutoInheritReq: Self { .init(rawValue: .init(SE_DACL_AUTO_INHERIT_REQ)) }
        /// `SE_DACL_AUTO_INHERITED`
        public static var daclAutoInherited: Self { .init(rawValue: .init(SE_DACL_AUTO_INHERITED)) }
        /// `SE_DACL_DEFAULTED`
        public static var daclDefaulted: Self { .init(rawValue: .init(SE_DACL_DEFAULTED)) }
        /// `SE_DACL_PRESENT`
        public static var daclPresent: Self { .init(rawValue: .init(SE_DACL_PRESENT)) }
        /// `SE_DACL_PROTECTED`
        public static var daclProtected: Self { .init(rawValue: .init(SE_DACL_PROTECTED)) }
        /// `SE_GROUP_DEFAULTED`
        public static var groupDefaulted: Self { .init(rawValue: .init(SE_GROUP_DEFAULTED)) }
        /// `SE_OWNER_DEFAULTED`
        public static var ownerDefaulted: Self { .init(rawValue: .init(SE_OWNER_DEFAULTED)) }
        /// `SE_RM_CONTROL_VALID`
        public static var rmControlValid: Self { .init(rawValue: .init(SE_RM_CONTROL_VALID)) }
        /// `SE_SACL_AUTO_INHERIT_REQ`
        public static var saclAutoInheritReq: Self { .init(rawValue: .init(SE_SACL_AUTO_INHERIT_REQ)) }
        /// `SE_SACL_AUTO_INHERITED`
        public static var saclAutoInherited: Self { .init(rawValue: .init(SE_SACL_AUTO_INHERITED)) }
        /// `SE_SACL_DEFAULTED`
        public static var saclDefaulted: Self { .init(rawValue: .init(SE_SACL_DEFAULTED)) }
        /// `SE_SACL_PRESENT`
        public static var saclPresent: Self { .init(rawValue: .init(SE_SACL_PRESENT)) }
        /// `SE_SACL_PROTECTED`
        public static var saclProtected: Self { .init(rawValue: .init(SE_SACL_PROTECTED)) }
        /// `SE_SELF_RELATIVE`
        public static var selfRelative: Self { .init(rawValue: .init(SE_SELF_RELATIVE)) }
        /// `SE_DACL_UNTRUSTED`
        public static var daclUntrusted: Self { .init(rawValue: 0x0040) }     // SE_DACL_UNTRUSTED
        /// `SE_SERVER_SECURITY`
        public static var serverSecurity: Self { .init(rawValue: 0x0080) }    // SE_SERVER_SECURITY
    }

}



extension WindowsSecurityDescriptorControl {

    package static func make(unsafeExtractingFromPSD psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>) -> (control: Self, revision: DWORD) {
        var revision = 0 as DWORD
        var control = 0 as SECURITY_DESCRIPTOR_CONTROL
        GetSecurityDescriptorControl(psd.unsafelyCastedMutableRawPtr, &control, &revision)
        return (.init(unsafeRawValue: control), revision)
    }

}

#endif
