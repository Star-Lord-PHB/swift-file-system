#if canImport(WinSDK)

import PlatformCLib
import SystemPackage


/// Wrapper of a Windows ACL.
public struct WindowsRawAcl: ~Copyable {

    private(set) var pacl: UnsafeOwnedAutoPointer<ACL>

    /// Get an unowned view of the ACL.
    public var view: View {
        @_lifetime(borrow self)
        get {
            // Checked when this instance was created, and the mutating members keep the ACL valid.
            .init(uncheckedPacl: pacl.unownedView())
        }
    }

    package init(pacl: consuming UnsafeOwnedAutoPointer<ACL>) {
        self.pacl = pacl
        precondition(IsValidAcl(self.pacl.unsafelyCastedMutableRawPtr), "Invalid ACL pointer")
    }

    /// Creates a new ACL with entries formed by the rules described in the given ``WindowsExplicitAccessArray``.
    /// - Parameter entries: The ``WindowsExplicitAccessArray`` describing the rules for the ACL.
    public init(entries: WindowsExplicitAccessArray = []) {
        let pacl = UnsafeMutablePointer<ACL>.allocate(capacity: 1)
        InitializeAcl(pacl, DWORD(MemoryLayout<ACL>.size), DWORD(ACL_REVISION))
        self.init(pacl: .init(owningPointer: pacl, allocator: .swift))
        if !entries.isEmpty {
            self.addEntries(entries)
        }
    }

    /// Creates a new ACL by taking ownership of an existing ACL pointer.
    /// - Parameters:
    ///   - unsafeOwningAclPtr: A pointer to an existing ACL that will be owned by the new ``WindowsRawAcl`` instance.
    ///   - deallocator: A C function that frees the ACL, such as `{ LocalFree($0) }`. It is called once, when this
    ///     instance no longer needs the ACL.
    /// 
    /// - Warning: The pointer must point to the start of a standalone ACL that `deallocator` frees (not, for example,
    ///            a DACL inside a security descriptor), and this instance must become its only owner: no other code may
    ///            read, modify or free it afterwards.
    public init(unsafeOwningAclPtr: PACL, deallocator: @convention(c) (UnsafeMutableRawPointer) -> Void) {
        self.init(pacl: .init(owningPointer: unsafeOwningAclPtr, allocator: .custom(deallocator)))
    }

    /// Updates the ACL by adding new rules described in the given ``WindowsExplicitAccessArray``.
    /// - Parameter entries: The ``WindowsExplicitAccessArray`` describing the new rules to be added to the ACL.
    public mutating func addEntries(_ entries: WindowsExplicitAccessArray) {
        entries.withUnsafeRawExplicitAccessBuffer { ptr in
            let newPacl = try! Self.addEntries(.init(unownedBuffer: ptr), toAcl: self.pacl.unownedView())
            self = .init(pacl: newPacl)
        }
    }

    /// Updates the ACL by adding a single new rule described in the given ``WindowsExplicitAccess``.
    /// - Parameter entry: The ``WindowsExplicitAccess`` describing the new rule to be added to the ACL.
    public mutating func addEntry(_ entry: WindowsExplicitAccess) {
        entry.withUnsafeRawExplicitAccess { rawEA in
            withUnsafePointer(to: rawEA) { ptr in
                let newPacl = try! Self.addEntries(.init(unownedBuffer: .init(start: ptr, count: 1)), toAcl: self.pacl.unownedView())
                self = .init(pacl: newPacl)
            }
        }
    }

    private mutating func allocateEnoughSpace(forAdditionalByteCount additionalByteCount: Int) {
        let currentSizeInUse = self.view.sizeInUse
        let currentSize = self.view.size
        let requiredByteCount = currentSizeInUse + additionalByteCount
        guard currentSize < requiredByteCount else { return }
        precondition(requiredByteCount <= 0xFFFC, "Requrie \(requiredByteCount) bytes for the new ACL, exceeding the maximum size (64K)")
        let newSize = min(max(currentSize * 2, requiredByteCount), 0xFFFC)
        let newPacl = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(byteCount: newSize, alignment: MemoryLayout<ACL>.alignment)
            .assumingMemoryBound(to: ACL.self)
        guard InitializeAcl(newPacl.unsafeRawPtr, DWORD(newSize), DWORD(self.revision)) else {
            preconditionFailure("Failed to initialize new ACL: \(LowLevelError.fromLastError()!)")
        }
        if self.aceCount > 0 {
            let currentAceListSize = currentSizeInUse - MemoryLayout<ACL>.size
            let currentAceListBasePtr = UnsafeMutableRawPointer(self.pacl.unsafelyCastedMutableRawPtr) + MemoryLayout<ACL>.size
            guard 
                AddAce(newPacl.unsafeRawPtr, DWORD(self.revision), DWORD(MAXDWORD), currentAceListBasePtr, DWORD(currentAceListSize)) 
            else {
                preconditionFailure("Failed to copy existing ACEs to new ACL: \(LowLevelError.fromLastError()!)")
            }
        }
        self.pacl = newPacl.immutableCast()
    }

    package mutating func insertAce(_ ace: WindowsRawAceView, at index: Int) {
        allocateEnoughSpace(forAdditionalByteCount: ace.size)
        guard 
            AddAce(
                self.pacl.unsafelyCastedMutableRawPtr,
                DWORD(max(self.revision, ace.type.requiredRevision)),
                DWORD(truncatingIfNeeded: index),
                ace.pace.unsafelyCastedMutableRawPtr,
                DWORD(ace.size)
            ) 
        else {
            preconditionFailure("Failed to insert ACE at index \(index): \(LowLevelError.fromLastError()!)")
        }
    }

    package mutating func appendAce(_ ace: WindowsRawAceView) {
        self.insertAce(ace, at: Int(truncatingIfNeeded: MAXDWORD))
    }

    package mutating func insertAceList(from acl: WindowsRawAcl.View, range: some RangeExpression<Int>, at index: Int) {
        let range = range.relative(to: 0 ..< acl.aceCount).clamped(to: 0 ..< acl.aceCount)
        var rangedListSize = 0
        var acePtr = UnsafeRawPointer(acl.pacl.unsafeRawPtr) + MemoryLayout<ACL>.size
        for _ in 0 ..< range.lowerBound {
            let size = Int(acePtr.load(as: ACE_HEADER.self).AceSize)
            acePtr += size
        }
        let srcAceCopyStartPtr = acePtr
        for _ in range {
            let size = Int(acePtr.load(as: ACE_HEADER.self).AceSize)
            rangedListSize += size
            acePtr += size
        }
        guard rangedListSize > 0 else { return }
        allocateEnoughSpace(forAdditionalByteCount: rangedListSize)
        guard
            AddAce(
                self.pacl.unsafelyCastedMutableRawPtr,
                DWORD(max(self.revision, acl.revision)),
                DWORD(truncatingIfNeeded: index),
                UnsafeMutableRawPointer(mutating: srcAceCopyStartPtr),
                DWORD(rangedListSize)
            ) 
        else {
            preconditionFailure("Failed to insert ACE list from ACL at index \(index): \(LowLevelError.fromLastError()!)")
        }
    }

    package mutating func appendAceList(from acl: WindowsRawAcl.View, range: some RangeExpression<Int>) {
        self.insertAceList(from: acl, range: range, at: Int(truncatingIfNeeded: MAXDWORD))
    }

    /// Access the underlying ACL pointer in a closure for reading.
    /// - Parameter operation: A closure for accessing the underlying ACL pointer.
    ///
    /// - Warning: Do not return or store the pointer outside the closure. The pointer is mutable only because the
    ///            Win32 APIs take `PACL`, do not modify the ACL through it.
    public func withUnsafePACL<R, E>(_ operation: (PACL) throws(E) -> R) throws(E) -> R where E : Error, R : ~Copyable {
        return try operation(pacl.unsafelyCastedMutableRawPtr)
    }

    /// Creates an independent copy of the ACL.
    public func copy() -> WindowsRawAcl {
        return self.view.detach()
    }

    /// An empty ACL with no entries.
    public static var emptyAcl: WindowsRawAcl { .init() }

}



extension WindowsRawAcl {

    /// The revision number of the ACL.
    public var revision: BYTE {
        view.revision
    }

    /// The total count of ACEs in this ACL.
    public var aceCount: Int {
        view.aceCount
    }

    /// Returns the ACE at the given position in the ACL.
    /// - Parameter index: The position of the ACE, from `0` to `aceCount - 1`.
    /// - Returns: The ACE at `index`.
    ///
    /// Each call steps through the ACEs before `index`. To read the ACEs in order, use ``makeIterator()`` or
    /// ``forEach(_:)``.
    ///
    /// - Complexity: O(*n*), where *n* is `index`.
    ///
    /// - Seealso: ``View/ace(at:)``
    @_lifetime(borrow self)
    public func ace(at index: Int) -> WindowsRawAceView {
        view.ace(at: index)
    }

    /// Returns an iterator over the ACEs in this ACL, in order.
    ///
    /// - Seealso: ``View/makeIterator()``
    @_lifetime(borrow self)
    public func makeIterator() -> Iterator {
        view.makeIterator()
    }

    /// Iterates over each ACE in the ACL with the given closure.
    /// - Parameter body: A closure for accessing each ACE.
    ///
    /// - Seealso: ``View/forEach(_:)``
    public func forEach<E: Error>(_ body: (WindowsRawAceView) throws(E) -> Void) throws(E) {
        try view.forEach(body)
    }

    /// Creates a new array by transforming each ACE with the given closure.
    /// - Parameter transform: A closure that transforms each ACE into a new value.
    ///
    /// - Seealso: ``View/map(_:)``
    public func map<T, E: Error>(_ transform: (WindowsRawAceView) throws(E) -> T) throws(E) -> [T] {
        try view.map(transform)
    }

    /// Aggregates the ACEs in the ACL into a single value by applying a closure to each ACE and an accumulating result.
    /// - Parameters:
    ///   - initialResult: The initial value to start the aggregation.
    ///   - nextPartialResult: A closure forms a new accumulated value from the current accumulated value and the next ACE.
    ///
    /// - Seealso: ``View/reduce(_:_:)``
    public func reduce<T: ~Copyable, E: Error>(
        _ initialResult: consuming T,
        _ nextPartialResult: (consuming T, WindowsRawAceView) throws(E) -> T
    ) throws(E) -> T {
        try view.reduce(initialResult, nextPartialResult)
    }

    /// Creates a new array by transforming each ACE with the given closure, filtering out any nil results.
    /// - Parameter transform: A closure that transforms each ACE into an optional new value.
    ///
    /// - Seealso: ``View/compactMap(_:)``
    public func compactMap<T, E: Error>(_ transform: (WindowsRawAceView) throws(E) -> T?) throws(E) -> [T] {
        try view.compactMap(transform)
    }

    /// Aggregates the ACEs in the ACL into a single value by applying a closure to each ACE and an accumulating result.
    /// - Parameters:
    ///   - initialResult: The initial value to start the aggregation.
    ///   - updateAccumulatingResult: A closure that updates the accumulated value with the next ACE.
    ///
    /// - Seealso: ``View/reduce(into:_:)``
    public func reduce<T: ~Copyable, E: Error>(
        into initialResult: consuming T,
        _ updateAccumulatingResult: (inout T, WindowsRawAceView) throws(E) -> Void
    ) throws(E) -> T {
        try view.reduce(into: initialResult, updateAccumulatingResult)
    }

    /// Returns the first ACE in the ACL, or nil if the ACL is empty.
    public var first: WindowsRawAceView? {
        @_lifetime(borrow self)
        get {
            view.first
        }
    }

    /// Finds the first ACE in the ACL that satisfies the given predicate, or nil if no such ACE exists.
    /// - Parameter predicate: A closure checking whether an ACE satisfies a certain condition.
    /// - Returns: The first ACE that satisfies the predicate, or nil if no such ACE exists.
    ///
    /// - Seealso: ``View/first(where:)``
    @_lifetime(borrow self)
    public func first<E: Error>(where predicate: (WindowsRawAceView) throws(E) -> Bool) throws(E) -> WindowsRawAceView? {
        try view.first(where: predicate)
    }

    /// Returns whether the ACL has an ACE that satisfies the given predicate.
    /// - Parameter predicate: A closure checking whether an ACE satisfies a certain condition.
    /// - Returns: `true` if an ACE satisfies the predicate, otherwise `false`.
    ///
    /// - Seealso: ``View/contains(where:)``
    public func contains<E: Error>(where predicate: (WindowsRawAceView) throws(E) -> Bool) throws(E) -> Bool {
        try view.contains(where: predicate)
    }

}



extension WindowsRawAcl {

    package static func makeForCurrentUser(fromPosixPermissions permissions: FilePermissions, forDir: Bool = false) throws(LowLevelError) -> Self {

        let processToken = try WindowsProcessToken.current()

        let tokenUserPtr = try processToken.getUser()
        let userSidPtr = tokenUserPtr.pointee.User.Sid

        let groupSidPtr = try processToken.getPrimaryGroups()
        let primaryGroupSid = groupSidPtr.pointee.PrimaryGroup

        return try .init(
            fromPosixPermissions: permissions,
            ownerSidPtr: userSidPtr == nil ? nil : .init(unownedPointer: userSidPtr!),
            groupSidPtr: primaryGroupSid == nil ? nil : .init(unownedPointer: primaryGroupSid!),
            forDir: forDir
        )

    }


    package init(
        fromPosixPermissions permissions: FilePermissions,
        ownerSidPtr: UnsafeUnownedRawPointer?,
        groupSidPtr: UnsafeUnownedRawPointer?,
        forDir: Bool = false
    ) throws(LowLevelError) {

        let ownerPermissions = Self.windowsAcePermissionBits(fromPosixPermissionBits: permissions.rawValue >> 6, forDir: forDir)
        let groupPermissions = Self.windowsAcePermissionBits(fromPosixPermissionBits: (permissions.rawValue >> 3) & 0b111, forDir: forDir)
        let othersPermissions = Self.windowsAcePermissionBits(fromPosixPermissionBits: permissions.rawValue & 0b111, forDir: forDir)

        let everyoneSidPtr = WindowsSid.everyone.psid

        var daclEntries = [] as [EXPLICIT_ACCESSW]

        do {
            // Will always be added to the DACL even if no permissions are granted.
            var entry = EXPLICIT_ACCESSW()
            entry.grfAccessMode = GRANT_ACCESS
            entry.grfAccessPermissions = ownerPermissions
            if forDir {
                entry.grfInheritance = DWORD(CONTAINER_INHERIT_ACE | OBJECT_INHERIT_ACE)
            }
            entry.Trustee.TrusteeForm = TRUSTEE_IS_SID
            entry.Trustee.TrusteeType = TRUSTEE_IS_USER
            entry.Trustee.ptstrName = ownerSidPtr?.unsafelyCastedMutableRawPtr.assumingMemoryBound(to: WCHAR.self)
            daclEntries.append(entry)
        }

        if groupPermissions != 0 {
            var entry = EXPLICIT_ACCESSW()
            entry.grfAccessMode = GRANT_ACCESS
            entry.grfAccessPermissions = groupPermissions
            if forDir {
                entry.grfInheritance = DWORD(CONTAINER_INHERIT_ACE | OBJECT_INHERIT_ACE)
            }
            entry.Trustee.TrusteeForm = TRUSTEE_IS_SID
            entry.Trustee.TrusteeType = TRUSTEE_IS_GROUP
            entry.Trustee.ptstrName = groupSidPtr?.unsafelyCastedMutableRawPtr.assumingMemoryBound(to: WCHAR.self)
            daclEntries.append(entry)
        }

        if othersPermissions != 0 {
            var entry = EXPLICIT_ACCESSW()
            entry.grfAccessMode = GRANT_ACCESS
            entry.grfAccessPermissions = othersPermissions
            if forDir {
                entry.grfInheritance = DWORD(CONTAINER_INHERIT_ACE | OBJECT_INHERIT_ACE)
            }
            entry.Trustee.TrusteeForm = TRUSTEE_IS_SID
            entry.Trustee.TrusteeType = TRUSTEE_IS_WELL_KNOWN_GROUP
            entry.Trustee.ptstrName = everyoneSidPtr.unsafelyCastedMutableRawPtr.assumingMemoryBound(to: WCHAR.self)
            daclEntries.append(entry)
        }

        self.pacl = try daclEntries.span.withUnsafeBufferPointer { (buffer) throws(LowLevelError) in
            try WindowsRawAcl.addEntries(.init(unownedBuffer: buffer), toAcl: nil)
        }

    }


    private static func windowsAcePermissionBits(fromPosixPermissionBits bits: CModeT, forDir: Bool = false) -> DWORD {
        var permissions = DWORD(0)
        if bits & 0b100 != 0 {
            permissions |= DWORD(FILE_READ_ATTRIBUTES | FILE_READ_EA | FILE_READ_DATA | STANDARD_RIGHTS_READ | SYNCHRONIZE)
            if forDir {
                permissions |= DWORD(FILE_LIST_DIRECTORY)
            }
        }
        if bits & 0b010 != 0 {
            permissions |= DWORD(FILE_WRITE_ATTRIBUTES | FILE_WRITE_EA | FILE_WRITE_DATA | FILE_APPEND_DATA | STANDARD_RIGHTS_WRITE | SYNCHRONIZE | DELETE)
            if forDir {
                permissions |= DWORD(FILE_ADD_FILE | FILE_ADD_SUBDIRECTORY | FILE_DELETE_CHILD)
            }
        }
        if bits & 0b001 != 0 {
            permissions |= DWORD(FILE_EXECUTE | STANDARD_RIGHTS_EXECUTE | SYNCHRONIZE)
            if forDir {
                permissions |= DWORD(FILE_TRAVERSE)
            }
        }
        return permissions
    }


    fileprivate static func addEntries(
        _ entries: UnsafeUnownedBufferPointer<EXPLICIT_ACCESSW>?,
        toAcl acl: UnsafeUnownedPointer<ACL>?
    ) throws(LowLevelError) -> UnsafeOwnedAutoPointer<ACL> {
        var newAclPtr = nil as PACL?
        try execThrowingCFunction {
            SetEntriesInAclW(
                DWORD(entries?.count ?? 0),
                entries?.baseAddress?.unsafeMutableCast().unsafeRawPtr,
                acl?.unsafelyCastedMutableRawPtr,
                &newAclPtr
            )
        } onError: { (code) throws(LowLevelError) in
            throw LowLevelError(rawSystemCode: code)!
        }
        guard let newAclPtr else {
            try LowLevelError.assertError()
        }
        return .init(owningPointer: newAclPtr, allocator: .localAlloc)
    }

}



// Every mutation of the ACL goes through mutating members, borrowing members only read it, and no other
// owner shares the buffer, so concurrent borrows are safe; @unchecked only because the stored pointer wrapper
// is not Sendable.
extension WindowsRawAcl: @unchecked Sendable {}



/// The type of a Windows ACL
package enum WindowsACLType: Sendable, Equatable, Hashable, CustomStringConvertible {
    case dacl
    case sacl

    package var description: String {
        switch self {
            case .dacl: "DACL"
            case .sacl: "SACL"
        }
    }
}

#endif
