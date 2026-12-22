#if canImport(WinSDK)

import PlatformCLib



/// A wrapper for a Windows SID.
public struct WindowsSid: @unchecked Sendable {

    private final class Storage {
        let psid: UnsafeOwnedRawAutoPointer
        init(psid: consuming UnsafeOwnedRawAutoPointer) {
            self.psid = psid
        }
    }

    private let storage: Storage

    /// Get an unowned view of the SID.
    public var view: View {
        @_lifetime(borrow self)
        get {
            // Checked when this instance was created, and after each access through `withUnsafePSid`.
            .init(uncheckedPSid: psid)
        }
    }

    package var psid: UnsafeUnownedRawPointer {
        @_lifetime(borrow self)
        get {
            // `storage` owns the SID and lives as long as `self`.
            _overrideLifetime(UnsafeUnownedRawPointer(unownedPointer: storage.psid.unsafeRawPtr), borrowing: self)
        }
    }

    /// The identifier authority of the SID.
    public var identifierAuthority: IdentifierAuthority {
        self.view.identifierAuthority
    }

    /// The number of sub-authorities in the SID.
    public var subAuthorityCount: Int {
        self.view.subAuthorityCount
    }

    /// The sub-authorities of the SID, copied out of it.
    public var subAuthorities: SubAuthorities {
        self.view.subAuthorities
    }

    package init(psid: consuming UnsafeOwnedRawAutoPointer) {
        self.storage = .init(psid: psid)
        precondition(IsValidSid(storage.psid.unsafelyCastedMutableRawPtr), "Invalid SID pointer")
    }

    /// Converts from a string represented SID.
    ///
    /// Windows does the conversion, and it is lenient. The string does not have to be in the form that ``string``
    /// returns (`S-1-0x5-18` converts to `S-1-5-18`), SDDL SID constants such as `BA` are accepted, and a
    /// sub-authority larger than `UInt32.max` is clamped to `UInt32.max`.
    ///
    /// Returns `nil` if `string` contains a null character, if Windows cannot convert `string`, or if the result is
    /// not a valid SID (such as one with more than 15 sub-authorities). Windows cannot parse the string form of a SID
    /// without sub-authorities (such as `S-1-5`), so this initializer returns `nil` for it as well.
    public init?(string: String) {
        guard let sidPtr = try? Self.psid(fromString: string) else {
            return nil
        }
        // The conversion also accepts more than 15 sub-authorities, and returns an invalid SID for them.
        guard IsValidSid(sidPtr.unsafelyCastedMutableRawPtr) else {
            return nil
        }
        self.init(psid: sidPtr)
    }

    /// Creates a SID from its identifier authority and sub-authorities.
    /// - Parameters:
    ///   - identifierAuthority: The identifier authority of the SID.
    ///   - subAuthorities: The sub-authorities of the SID, such as `[32, 544]`.
    ///
    /// This also creates a SID without sub-authorities. ``init(string:)`` cannot parse the string form of such a SID
    /// (such as `S-1-5`).
    public init(identifierAuthority: IdentifierAuthority, subAuthorities: SubAuthorities) {
        let psid = UnsafeMutableRawPointer.allocate(
            byteCount: Int(GetSidLengthRequired(UCHAR(subAuthorities.count))),
            alignment: MemoryLayout<SID>.alignment
        )
        var authority = identifierAuthority.rawValue
        guard InitializeSid(psid, &authority, BYTE(subAuthorities.count)) else {
            preconditionFailure("Failed to initialize the SID: \(LowLevelError.fromLastError()!)")
        }
        for (index, subAuthority) in subAuthorities.enumerated() {
            GetSidSubAuthority(psid, DWORD(index))!.pointee = subAuthority
        }
        self.init(psid: .init(owningPointer: psid, allocator: .swift))
    }

    /// Creates a new instance by taking ownership of an existing pointer to a SID.
    /// 
    /// - Parameters:
    ///   - psid: A pointer to a SID, whose ownership is transferred to this new instance.
    ///   - deallocator: A C function that frees the SID, such as `{ LocalFree($0) }`. It is called once, when the
    ///     last copy of this instance is destroyed, on whichever thread that happens.
    public init(unsafeOwningPSid psid: PSID, deallocator: @convention(c) (UnsafeMutableRawPointer) -> Void) {
        self.init(psid: .init(owningPointer: psid, allocator: .custom(deallocator)))
    }

    /// Converts to a string represented SID.
    public var string: String {
        return try! Self.string(fromPSid: psid)
    }

    /// Access the underlying SID pointer in a closure.
    /// - Parameter body: A closure for accessing the SID pointer.
    /// 
    /// - Warning: Do not return or store the pointer outside the closure. The SID must stay valid, which is checked
    ///            after the closure returns or throws.
    public func withUnsafePSid<R: ~Copyable, E: Error>(_ body: (PSID) throws(E) -> R) throws(E) -> R {
        defer { precondition(IsValidSid(storage.psid.unsafelyCastedMutableRawPtr), "SID pointer corrupted") }
        return try body(storage.psid.unsafelyCastedMutableRawPtr)
    }


    /// An unowned view of a Windows SID.
    public struct View: ~Escapable {

        let psid: UnsafeUnownedRawPointer

        @_lifetime(copy psid)
        init(psid: UnsafeUnownedRawPointer) {
            self.psid = psid
            precondition(IsValidSid(psid.unsafelyCastedMutableRawPtr), "Invalid SID pointer")
        }

        /// Creates a view of a SID that is already known to be valid, without checking it again.
        @_lifetime(copy psid)
        fileprivate init(uncheckedPSid psid: UnsafeUnownedRawPointer) {
            self.psid = psid
        }

        /// Converts to a string represented SID.
        public var string: String {
            return try! WindowsSid.string(fromPSid: psid)
        }

        /// The identifier authority of the SID.
        public var identifierAuthority: IdentifierAuthority {
            // These functions only compute the address of the field, and never return nil for a valid SID.
            .init(rawValue: GetSidIdentifierAuthority(psid.unsafelyCastedMutableRawPtr)!.pointee)
        }

        /// The number of sub-authorities in the SID.
        public var subAuthorityCount: Int {
            Int(GetSidSubAuthorityCount(psid.unsafelyCastedMutableRawPtr)!.pointee)
        }

        /// The sub-authorities of the SID, copied out of it.
        public var subAuthorities: SubAuthorities {
            .init(copyingFrom: self)
        }

        /// Access the underlying SID pointer in a closure.
        /// - Parameter body: A closure for accessing the SID pointer.
        /// 
        /// - Warning: Do not return or store the pointer outside the closure. The SID must stay valid, which is checked
        ///            after the closure returns or throws.
        public func withUnsafePSid<R: ~Copyable, E: Error>(_ body: (PSID) throws(E) -> R) throws(E) -> R {
            defer { precondition(IsValidSid(psid.unsafelyCastedMutableRawPtr), "SID pointer corrupted") }
            return try body(psid.unsafelyCastedMutableRawPtr)
        }
        
        /// Copies the unowned view into a standalone ``WindowsSid``.
        public func detach() -> WindowsSid {
            let len = GetLengthSid(psid.unsafelyCastedMutableRawPtr)
            let newPsid = UnsafeMutableRawPointer.allocate(byteCount: Int(len), alignment: MemoryLayout<SID>.alignment)
            guard CopySid(len, newPsid, psid.unsafelyCastedMutableRawPtr) else {
                preconditionFailure("Failed to copy the SID: \(LowLevelError.fromLastError()!)")
            }
            return .init(psid: .init(owningPointer: newPsid, allocator: .swift))
        }

    }


    /// The identifier authority of a SID, a 48-bit value that comes right after `S-1-` in the string form of the SID.
    public struct IdentifierAuthority: RawRepresentable, Sendable, Hashable {

        /// The identifier authority as a 48-bit integer.
        public let value: UInt64

        /// Creates an identifier authority from a 48-bit integer.
        /// - Parameter value: The identifier authority, which must be less than 2^48.
        public init(value: UInt64) {
            precondition(value >> 48 == 0, "An identifier authority has 48 bits")
            self.value = value
        }

        /// The native representation of the identifier authority.
        public var rawValue: SID_IDENTIFIER_AUTHORITY {
            .init(Value: (byte(0), byte(1), byte(2), byte(3), byte(4), byte(5)))
        }

        /// Creates from the native representation of an identifier authority.
        public init(rawValue: SID_IDENTIFIER_AUTHORITY) {
            // `Value` holds the most significant byte first.
            self.value = withUnsafeBytes(of: rawValue.Value) { bytes in
                bytes.reduce(0) { result, byte in result << 8 | UInt64(byte) }
            }
        }

        /// The byte of `value` at `index` in `Value` of the native representation, where `0` is the most significant.
        private func byte(_ index: Int) -> BYTE {
            BYTE(truncatingIfNeeded: value >> (8 * (5 - index)))
        }

        /// `SECURITY_NULL_SID_AUTHORITY`
        public static var null: Self { .init(value: 0) }
        /// `SECURITY_WORLD_SID_AUTHORITY`
        public static var world: Self { .init(value: 1) }
        /// `SECURITY_LOCAL_SID_AUTHORITY`
        public static var local: Self { .init(value: 2) }
        /// `SECURITY_CREATOR_SID_AUTHORITY`
        public static var creator: Self { .init(value: 3) }
        /// `SECURITY_NON_UNIQUE_AUTHORITY`
        public static var nonUnique: Self { .init(value: 4) }
        /// `SECURITY_NT_AUTHORITY`
        public static var nt: Self { .init(value: 5) }
        /// `SECURITY_RESOURCE_MANAGER_AUTHORITY`
        public static var resourceManager: Self { .init(value: 9) }
        /// `SECURITY_APP_PACKAGE_AUTHORITY`
        public static var appPackage: Self { .init(value: 15) }
        /// `SECURITY_MANDATORY_LABEL_AUTHORITY`
        public static var mandatoryLabel: Self { .init(value: 16) }
        /// `SECURITY_SCOPED_POLICY_ID_AUTHORITY`
        public static var scopedPolicyId: Self { .init(value: 17) }
        /// `SECURITY_AUTHENTICATION_AUTHORITY`
        public static var authentication: Self { .init(value: 18) }
        /// `SECURITY_PROCESS_TRUST_AUTHORITY`
        public static var processTrust: Self { .init(value: 19) }

    }


    /// The sub-authorities of a SID.
    ///
    /// ``WindowsSid/subAuthorities`` copies them out of a SID. To create a SID, make one from an array literal or a
    /// sequence, and pass it to ``WindowsSid/init(identifierAuthority:subAuthorities:)``.
    ///
    /// - Attention: A SID has at most 15 sub-authorities (`SID_MAX_SUB_AUTHORITIES`).
    public struct SubAuthorities: RandomAccessCollection, ExpressibleByArrayLiteral, Sendable {

        // The count is `SID_MAX_SUB_AUTHORITIES`, which is imported as `Int32` and cannot be used here.
        private let storage: InlineArray<15, DWORD>
        private let storedCount: UInt8

        /// Creates sub-authorities from the values of a sequence, in order.
        ///
        /// - Parameter subAuthorities: The values.
        ///
        /// - Attention: The sequence must have at most 15 values. A longer one traps.
        public init(_ subAuthorities: some Sequence<DWORD>) {
            var storage = InlineArray<15, DWORD>(repeating: 0)
            var count = 0
            for subAuthority in subAuthorities {
                precondition(count < 15, "A SID has at most 15 sub-authorities")
                storage[count] = subAuthority
                count += 1
            }
            self.storage = storage
            self.storedCount = UInt8(count)
        }

        /// Creates sub-authorities from an array literal.
        ///
        /// - Attention: The literal must have at most 15 values. A longer one traps.
        public init(arrayLiteral elements: DWORD...) {
            self.init(elements)
        }

        /// Copies the sub-authorities out of the SID that `sid` points at.
        fileprivate init(copyingFrom sid: WindowsSid.View) {
            let count = sid.subAuthorityCount
            precondition(count <= 15, "A valid SID has at most 15 sub-authorities")
            // Read as raw memory, because Windows accepts a SID at any address and the values may not be aligned.
            let first = UnsafeRawPointer(GetSidSubAuthority(sid.psid.unsafelyCastedMutableRawPtr, 0)!)
            self.storage = .init { index in
                index < count
                    ? first.loadUnaligned(fromByteOffset: index * MemoryLayout<DWORD>.stride, as: DWORD.self)
                    : 0
            }
            self.storedCount = UInt8(count)
        }

        public var startIndex: Int { 0 }

        public var endIndex: Int { Int(storedCount) }

        public subscript(index: Int) -> DWORD {
            precondition(index >= 0 && index < endIndex, "Index out of bounds")
            return storage[index]
        }

        /// A span over the sub-authorities.
        public var span: Span<DWORD> {
            @_lifetime(borrow self) get {
                storage.span.extracting(0 ..< endIndex)
            }
        }

    }

}


extension WindowsSid: Equatable, Hashable {

    public static func == (lhs: WindowsSid, rhs: WindowsSid) -> Bool {
        return EqualSid(lhs.psid.unsafelyCastedMutableRawPtr, rhs.psid.unsafelyCastedMutableRawPtr)
    }


    public func hash(into hasher: inout Hasher) {
        let length = GetLengthSid(psid.unsafelyCastedMutableRawPtr)
        let bufferPtr = UnsafeRawBufferPointer(start: psid.unsafeRawPtr, count: Int(length))
        hasher.combine(bytes: bufferPtr)
    }

}



extension WindowsSid.View {

    public static func == (lhs: Self, rhs: Self) -> Bool {
        return EqualSid(lhs.psid.unsafelyCastedMutableRawPtr, rhs.psid.unsafelyCastedMutableRawPtr)
    }


    public func hash(into hasher: inout Hasher) {
        let length = GetLengthSid(psid.unsafelyCastedMutableRawPtr)
        let bufferPtr = UnsafeRawBufferPointer(start: psid.unsafeRawPtr, count: Int(length))
        hasher.combine(bytes: bufferPtr)
    }

}



extension WindowsSid.SubAuthorities: Equatable, Hashable {

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.elementsEqual(rhs)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(count)
        span.withUnsafeBytes { bytes in
            hasher.combine(bytes: bytes)
        }
    }

}



extension WindowsSid.SubAuthorities: CustomStringConvertible {

    public var description: String { Array(self).description }

}



extension WindowsSid: CustomStringConvertible {

    public var description: String { string }

}



extension WindowsSid {

    // NOTE: Keep these as `public static var` backed by `private static let` rather than direct `public static let`.
    // Exposing them directly as `static let` causes borrowing `~Escapable` views across files/modules
    // (e.g. `let v = WindowsSid.everyone.view` or `.psid`) to fail with a lifetime-escape error (Swift 6.3/6.4).
    
    private static let _everyone: WindowsSid              = try! createWellKnownSid(type: WinWorldSid)
    private static let _administrators: WindowsSid        = try! createWellKnownSid(type: WinBuiltinAdministratorsSid)
    private static let _system: WindowsSid                = try! createWellKnownSid(type: WinLocalSystemSid)
    private static let _authenticatedUsers: WindowsSid    = try! createWellKnownSid(type: WinAuthenticatedUserSid)
    private static let _users: WindowsSid                 = try! createWellKnownSid(type: WinBuiltinUsersSid)
    private static let _localService: WindowsSid          = try! createWellKnownSid(type: WinLocalServiceSid)
    private static let _networkService: WindowsSid        = try! createWellKnownSid(type: WinNetworkServiceSid)
    private static let _anonymous: WindowsSid             = try! createWellKnownSid(type: WinAnonymousSid)

    private static let _creatorOwner: WindowsSid          = try! createWellKnownSid(type: WinCreatorOwnerSid)
    private static let _creatorGroup: WindowsSid          = try! createWellKnownSid(type: WinCreatorGroupSid)

    public static var everyone: WindowsSid              { _everyone }
    public static var administrators: WindowsSid        { _administrators }
    public static var system: WindowsSid                { _system }
    public static var authenticatedUsers: WindowsSid    { _authenticatedUsers }
    public static var users: WindowsSid                 { _users }
    public static var localService: WindowsSid          { _localService }
    public static var networkService: WindowsSid        { _networkService }
    public static var anonymous: WindowsSid             { _anonymous }

    public static var creatorOwner: WindowsSid          { _creatorOwner }
    public static var creatorGroup: WindowsSid          { _creatorGroup }


    package static func createWellKnownSid(type: WELL_KNOWN_SID_TYPE, domainSid: UnsafeUnownedRawPointer? = nil) throws(LowLevelError) -> Self {

        // 256 bytes should be enough for any well-known SID
        var buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 256, alignment: MemoryLayout<SID>.alignment)
        var size = DWORD(buffer.count)
        do {
            try execThrowingCFunction {
                CreateWellKnownSid(type, domainSid?.unsafelyCastedMutableRawPtr, buffer.baseAddress!, &size)
            }
            return .init(psid: .init(owningPointer: buffer.baseAddress!, allocator: .swift))
        } catch let error where error.systemCode == .insufficientBuffer {
            // ignore this error and retry
        }

        buffer.deallocate()
        buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<SID>.alignment)
        try execThrowingCFunction {
            CreateWellKnownSid(type, domainSid?.unsafelyCastedMutableRawPtr, buffer.baseAddress!, &size)
        }
        return .init(psid: .init(owningPointer: buffer.baseAddress!, allocator: .swift))

    }

}



extension WindowsSid {

    package static func string(fromPSid sidPtr: UnsafeUnownedRawPointer) throws(LowLevelError) -> String {

        var sidStrPtr = nil as LPWSTR?
        try execThrowingCFunction {
            ConvertSidToStringSidW(sidPtr.unsafelyCastedMutableRawPtr, &sidStrPtr)
        }
        guard let sidStrPtr else {
            try LowLevelError.assertError()
        }
        defer { LocalFree(sidStrPtr) }

        return String(decodingCString: sidStrPtr, as: UTF16.self)

    }


    package static func psid(fromString sidStr: String) throws(LowLevelError) -> UnsafeOwnedRawAutoPointer {

        // Windows reads the string up to the first null character, so the rest would be dropped without an error.
        guard !sidStr.utf16.contains(0) else {
            throw LowLevelError(kind: .invalidInput)
        }

        var sidPtr = nil as PSID?
        try execThrowingCFunction {
            sidStr.withCString(encodedAs: UTF16.self) { sidStrPtr in 
                ConvertStringSidToSidW(sidStrPtr, &sidPtr)
            }
        }

        guard let sidPtr else {
            try LowLevelError.assertError()
        }

        return .init(owningPointer: sidPtr, allocator: .localAlloc)

    }

}



extension WindowsSid.View {

    @_lifetime(copy psd)
    package static func make(
        unsafeExtractingOwnerFromPSD psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>
    ) -> Self? {
        
        var ownerSidPtr = nil as PSID?
        var ownerDefaulted = false as WindowsBool
        GetSecurityDescriptorOwner(psd.unsafelyCastedMutableRawPtr, &ownerSidPtr, &ownerDefaulted)

        guard let ownerSidPtr else { return nil }
        
        return .init(psid: .init(unownedPointer: ownerSidPtr))

    }


    @_lifetime(copy psd)
    package static func make(
        unsafeExtractingGroupFromPSD psd: UnsafeUnownedPointer<SECURITY_DESCRIPTOR>
    ) -> Self? {
        
        var groupSidPtr = nil as PSID?
        var groupDefaulted = false as WindowsBool
        GetSecurityDescriptorGroup(psd.unsafelyCastedMutableRawPtr, &groupSidPtr, &groupDefaulted)

        guard let groupSidPtr else { return nil }
        
        return .init(psid: .init(unownedPointer: groupSidPtr))

    }

}



extension WindowsSid.View: @unchecked Sendable {}


#endif
