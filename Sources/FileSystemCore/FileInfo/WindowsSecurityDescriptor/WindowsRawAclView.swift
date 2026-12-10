#if canImport(WinSDK)

import PlatformCLib


extension WindowsRawAcl {

    /// Unowned view of a Windows ACL.
    public struct View: ~Escapable {

        let pacl: UnsafeUnownedPointer<ACL>

        @_lifetime(copy pacl)
        init(pacl: UnsafeUnownedPointer<ACL>) {
            precondition(IsValidAcl(pacl.unsafelyCastedMutableRawPtr), "Invalid ACL pointer")
            self.pacl = pacl
        }

        /// Creates a view of an ACL that is already known to be valid, without checking it again.
        @_lifetime(copy pacl)
        init(uncheckedPacl pacl: UnsafeUnownedPointer<ACL>) {
            self.pacl = pacl
        }

        /// Access the underlying ACL pointer in a closure for reading.
        /// - Parameter operation: A closure for accessing the underlying ACL pointer.
        ///
        /// - Warning: Do not return or store the pointer outside the closure. The pointer is mutable only because the
        ///            Win32 APIs take `PACL`, do not modify the ACL through it.
        public func withUnsafePACL<R, E>(_ operation: (PACL) throws(E) -> R) throws(E) -> R where E : Error, R : ~Copyable {
            return try operation(pacl.unsafelyCastedMutableRawPtr)
        }

        /// Copies the view into a standalone ``WindowsRawAcl``.
        public func detach() -> WindowsRawAcl {
            let size = pacl.pointee.AclSize
            let newPacl = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(byteCount: Int(size), alignment: MemoryLayout<ACL>.alignment)
            newPacl.unsafeRawPtr.copyMemory(from: pacl.unsafeRawPtr, byteCount: Int(size))
            return .init(pacl: newPacl.assumingMemoryBound(to: ACL.self).immutableCast())
        }

    }

}



extension WindowsRawAcl.View {

    /// The revision number of the ACL.
    public var revision: BYTE {
        pacl.pointee.AclRevision
    }

    /// The total count of ACEs in this ACL.
    public var aceCount: Int {
        Int(pacl.pointee.AceCount)
    }

    package var size: Int {
        Int(pacl.pointee.AclSize)
    }

    package var sizeInUse: Int {
        var info = ACL_SIZE_INFORMATION()
        guard GetAclInformation(pacl.unsafelyCastedMutableRawPtr, &info, DWORD(MemoryLayout<ACL_SIZE_INFORMATION>.size), AclSizeInformation) else {
            preconditionFailure("Failed to get ACL size information: \(LowLevelError.fromLastError()!)")
        }
        return Int(info.AclBytesInUse)
    }

    /// Returns the ACE at the given position in the ACL.
    /// - Parameter index: The position of the ACE, from `0` to `aceCount - 1`.
    /// - Returns: The ACE at `index`.
    ///
    /// Each call steps through the ACEs before `index`. To read the ACEs in order, use ``makeIterator()`` or
    /// ``forEach(_:)``.
    ///
    /// - Complexity: O(*n*), where *n* is `index`.
    @_lifetime(copy self)
    public func ace(at index: Int) -> WindowsRawAceView {
        precondition(index >= 0 && index < self.aceCount, "Index out of bounds")
        var iterator = self.makeIterator()
        for _ in 0 ..< index {
            _ = iterator.next()
        }
        guard let ace = iterator.next() else {
            preconditionFailure("Index out of bounds")
        }
        return ace
    }

    /// Returns an iterator over the ACEs in this ACL, in order.
    @_lifetime(copy self)
    public func makeIterator() -> WindowsRawAcl.Iterator {
        return .init(pacl: pacl)
    }

    /// Iterates over each ACE in the ACL with the given closure.
    /// - Parameter body: A closure for accessing each ACE.
    public func forEach<E: Error>(_ body: (WindowsRawAceView) throws(E) -> Void) throws(E) {
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            try body(ace)
        }
    }

    /// Creates a new array by transforming each ACE with the given closure.
    /// - Parameter transform: A closure that transforms each ACE into a new value.
    public func map<T, E: Error>(_ transform: (WindowsRawAceView) throws(E) -> T) throws(E) -> [T] {
        var results = [T]()
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            let result = try transform(ace)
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
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            result = try nextPartialResult(result, ace)
        }
        return result
    }

    /// Creates a new array by transforming each ACE with the given closure, filtering out any nil results.
    /// - Parameter transform: A closure that transforms each ACE into an optional new value.
    public func compactMap<T, E: Error>(_ transform: (WindowsRawAceView) throws(E) -> T?) throws(E) -> [T] {
        var results = [T]()
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            if let result = try transform(ace) {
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
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            try updateAccumulatingResult(&result, ace)
        }
        return result
    }

    /// Returns the first ACE in the ACL, or nil if the ACL is empty.
    public var first: WindowsRawAceView? {
        @_lifetime(copy self)
        get {
            var iterator = self.makeIterator()
            return iterator.next()
        }
    }

    /// Finds the first ACE in the ACL that satisfies the given predicate, or nil if no such ACE exists.
    /// - Parameter predicate: A closure checking whether an ACE satisfies a certain condition.
    /// - Returns: The first ACE that satisfies the predicate, or nil if no such ACE exists.
    @_lifetime(copy self)
    public func first<E: Error>(where predicate: (WindowsRawAceView) throws(E) -> Bool) throws(E) -> WindowsRawAceView? {
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            if try predicate(ace) {
                return ace
            }
        }
        return nil
    }

    /// Returns whether the ACL has an ACE that satisfies the given predicate.
    /// - Parameter predicate: A closure checking whether an ACE satisfies a certain condition.
    /// - Returns: `true` if an ACE satisfies the predicate, otherwise `false`.
    public func contains<E: Error>(where predicate: (WindowsRawAceView) throws(E) -> Bool) throws(E) -> Bool {
        var iterator = self.makeIterator()
        while let ace = iterator.next() {
            if try predicate(ace) {
                return true
            }
        }
        return false
    }

}



extension WindowsRawAcl {

    /// An iterator over the ACEs of an ACL, in order.
    public struct Iterator: ~Escapable {

        private var nextAcePtr: UnsafeRawPointer
        private var remainingCount: Int

        @_lifetime(copy pacl)
        fileprivate init(pacl: UnsafeUnownedPointer<ACL>) {
            // The ACEs follow the ACL header one after another. The bytes after the last one, up to `AclSize`, are
            // unused, so the count decides where the list ends.
            self.nextAcePtr = UnsafeRawPointer(pacl.unsafeRawPtr) + MemoryLayout<ACL>.size
            self.remainingCount = Int(pacl.pointee.AceCount)
        }

        /// Returns the next ACE in the ACL, or `nil` after the last one.
        @_lifetime(copy self)
        public mutating func next() -> WindowsRawAceView? {
            guard remainingCount > 0 else { return nil }
            let acePtr = nextAcePtr
            nextAcePtr += Int(acePtr.load(as: ACE_HEADER.self).AceSize)
            remainingCount -= 1
            return .init(pace: .init(unownedPointer: acePtr))
        }

    }

}



// A read-only view whose storage the lifetime system keeps immutably borrowed for as long
// as the view lives (all ACL mutations are `mutating` on the owner), so concurrent reads
// are safe; @unchecked only because the stored pointer wrapper is not Sendable.
extension WindowsRawAcl.View: @unchecked Sendable {}

#endif
