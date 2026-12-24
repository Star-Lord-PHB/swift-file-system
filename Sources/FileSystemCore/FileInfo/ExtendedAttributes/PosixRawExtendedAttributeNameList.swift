#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

import PlatformCLib



/// Owns the raw buffer of extended attribute names returned by the system.
///
/// On Apple platforms, Linux and Android, names are stored as NUL-terminated byte sequences packed back-to-back.
/// On FreeBSD, each name is preceded by a 1-byte length prefix. Use ``view`` or the traversal methods on this type
/// to iterate the attribute names without allocating a `String` for each name.
///
/// - Seealso: [listxattr(2) (Darwin)][darwin-listxattr]
/// - Seealso: [listxattr(2) (Linux)][linux-listxattr]
/// - Seealso: [extattr(2) (FreeBSD)][freebsd-extattr]
///
/// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
/// [linux-listxattr]: https://man7.org/linux/man-pages/man2/listxattr.2.html
/// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
public struct PosixRawExtendedAttributeNameList: ~Copyable, @unchecked Sendable {

    private let storage: UnsafeOwnedRawAutoPointer?

    /// The length of the raw buffer in bytes.
    public let byteCount: Int

    /// Whether the list has no attribute names.
    public var isEmpty: Bool {
        byteCount == 0
    }

    // Borrows the underlying raw base pointer as a copyable pointer without consuming the optional storage.
    private var rawBasePtr: UnsafeRawPointer? {
        switch storage {
            case .some(let ptr): ptr.unsafeRawPtr
            case .none: nil
        }
    }

    /// The raw bytes of the name list in the current platform's native wire format.
    public var rawBytes: RawSpan {
        @_lifetime(borrow self)
        get {
            guard let ptr = rawBasePtr, byteCount > 0 else {
                return RawSpan()
            }
            return _overrideLifetime(
                RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: ptr, count: byteCount)),
                borrowing: self
            )
        }
    }

    /// An unowned, zero-copy view over the attribute names in this list.
    public var view: View {
        @_lifetime(borrow self)
        get {
            .init(uncheckedRawBytes: rawBytes)
        }
    }

    /// Creates an empty name list.
    public init() {
        self.storage = nil
        self.byteCount = 0
    }

    /// Validates and copies raw name-list bytes in the current platform's native format.
    ///
    /// - Parameter bytes: Raw bytes in the platform's native wire format.
    ///
    /// Performs the same validation as ``View/init(rawBytes:)`` and returns `nil` if `bytes` isn't a valid name list
    /// for the current platform.
    ///
    /// - Seealso: ``View/init(rawBytes:)``
    public init?(copyingRawBytes bytes: RawSpan) {
        guard View(rawBytes: bytes) != nil else {
            return nil
        }
        self.init(copyingUncheckedRawBytes: bytes)
    }

    // Allocates and copies already-validated raw name-list bytes; shared by `init?(copyingRawBytes:)` and `View.detach()`.
    package init(copyingUncheckedRawBytes bytes: RawSpan) {
        let count = bytes.byteCount
        guard count > 0 else {
            self.init()
            return
        }
        let allocated = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(byteCount: count, alignment: 1)
        bytes.withUnsafeBytes { src in
            if let base = src.baseAddress {
                allocated.unsafeRawPtr.copyMemory(from: base, byteCount: count)
            }
        }
        self.init(uncheckedBuffer: .some(UnsafeOwnedRawAutoPointer(consume allocated)), byteCount: count)
    }

    // Takes ownership of an already-validated raw buffer returned by the system.
    package init(uncheckedBuffer: consuming UnsafeOwnedRawAutoPointer?, byteCount: Int) {
        precondition(byteCount >= 0, "byteCount must be non-negative")
        precondition(byteCount == 0 || uncheckedBuffer != nil, "Non-empty list requires a buffer")
        if byteCount == 0 {
            self.storage = nil
            self.byteCount = 0
        } else {
            self.storage = uncheckedBuffer
            self.byteCount = byteCount
        }
    }

    /// Accesses the raw bytes of the name list in a closure.
    ///
    /// - Parameter body: A closure that receives the raw buffer. It is empty when ``isEmpty`` is `true`.
    /// - Returns: The value returned by `body`.
    ///
    /// - Warning: Don't return or store the buffer pointer outside `body`.
    public func withUnsafeRawBytes<R: ~Copyable, E: Error>(
        _ body: (UnsafeRawBufferPointer) throws(E) -> R
    ) throws(E) -> R {
        guard let ptr = rawBasePtr, byteCount > 0 else {
            return try body(UnsafeRawBufferPointer(start: nil, count: 0))
        }
        return try body(UnsafeRawBufferPointer(start: ptr, count: byteCount))
    }

}



extension PosixRawExtendedAttributeNameList {

    /// Unowned, zero-copy view over a platform-native extended attribute name list.
    ///
    /// Obtain a view from ``PosixRawExtendedAttributeNameList/view``, or construct one directly with
    /// ``init(rawBytes:)`` over a caller-provided buffer filled by the buffer-based `listExtendedAttributes` methods
    /// on ``UnsafeSystemHandle``.
    public struct View: ~Escapable {

        /// The raw bytes of the name list in the current platform's native format.
        public let rawBytes: RawSpan

        /// Creates a view by validating raw name-list bytes in the current platform's native format.
        ///
        /// - Parameter rawBytes: Raw bytes in the platform's native wire format.
        ///
        /// Validation checks that:
        /// - On Apple platforms, Linux and Android, `rawBytes` is empty or ends with a NUL byte (`0x00`), with no
        ///   empty name segment.
        /// - On FreeBSD, `rawBytes` is a sequence of `[1-byte length][name bytes]` records whose total length equals
        ///   `rawBytes.byteCount`, with no zero-length name record.
        @_lifetime(copy rawBytes)
        public init?(rawBytes: RawSpan) {
            guard Self.isValidWireFormat(rawBytes) else {
                return nil
            }
            self.rawBytes = rawBytes
        }

        // Creates a view from raw bytes that are already known to be well-formed.
        @_lifetime(copy rawBytes)
        package init(uncheckedRawBytes rawBytes: RawSpan) {
            self.rawBytes = rawBytes
        }

        // Checks whether rawBytes conforms to the current platform's xattr/extattr name-list wire format.
        private static func isValidWireFormat(_ rawBytes: RawSpan) -> Bool {
            let count = rawBytes.byteCount
            guard count > 0 else { return true }
            #if os(FreeBSD)
            var offset = 0
            while offset < count {
                let length = Int(rawBytes.unsafeLoad(fromByteOffset: offset, as: UInt8.self))
                guard length > 0 else { return false }
                let next = offset + 1 + length
                guard next <= count else { return false }
                offset = next
            }
            return true
            #else
            // Every entry must be non-empty and NUL-terminated.
            guard rawBytes.unsafeLoad(fromByteOffset: count - 1, as: UInt8.self) == 0 else {
                return false
            }
            var segmentStart = 0
            for index in 0 ..< count {
                if rawBytes.unsafeLoad(fromByteOffset: index, as: UInt8.self) == 0 {
                    guard index > segmentStart else { return false }
                    segmentStart = index + 1
                }
            }
            return true
            #endif
        }

        /// Whether the view has no attribute names.
        public var isEmpty: Bool {
            rawBytes.isEmpty
        }

        /// The length of the raw bytes in this view.
        public var byteCount: Int {
            rawBytes.byteCount
        }

        /// Copies the view into an independent ``PosixRawExtendedAttributeNameList``.
        public func detach() -> PosixRawExtendedAttributeNameList {
            PosixRawExtendedAttributeNameList(copyingUncheckedRawBytes: rawBytes)
        }

        /// Accesses the raw bytes of the view in a closure.
        ///
        /// - Parameter body: A closure that receives the raw buffer.
        /// - Returns: The value returned by `body`.
        ///
        /// - Warning: Don't return or store the buffer pointer outside `body`.
        public func withUnsafeRawBytes<R: ~Copyable, E: Error>(
            _ body: (UnsafeRawBufferPointer) throws(E) -> R
        ) throws(E) -> R {
            try rawBytes.withUnsafeBytes { ptr throws(E) in
                try body(ptr)
            }
        }

    }


    /// An iterator over the attribute names in a ``PosixRawExtendedAttributeNameList`` or its
    /// ``PosixRawExtendedAttributeNameList/View``.
    public struct Iterator: ~Escapable {

        private let rawBytes: RawSpan
        private var offset: Int

        // Starts iteration at byte offset 0 of rawBytes.
        @_lifetime(copy rawBytes)
        fileprivate init(rawBytes: RawSpan) {
            self.rawBytes = rawBytes
            self.offset = 0
        }

        /// Returns the next attribute name as raw bytes, or `nil` after the last one.
        ///
        /// The returned `RawSpan` excludes the trailing NUL byte on Apple platforms, Linux and Android, and excludes
        /// the 1-byte length prefix on FreeBSD.
        @_lifetime(copy self)
        public mutating func next() -> RawSpan? {
            let count = rawBytes.byteCount
            guard offset < count else { return nil }

            #if os(FreeBSD)
            let length = Int(rawBytes.unsafeLoad(fromByteOffset: offset, as: UInt8.self))
            let start = offset + 1
            let end = start + length
            guard end <= count else {
                offset = count
                return nil
            }
            offset = end
            return rawBytes.extracting(start ..< end)
            #else
            let start = offset
            var nulOffset = nil as Int?
            for index in start ..< count {
                if rawBytes.unsafeLoad(fromByteOffset: index, as: UInt8.self) == 0 {
                    nulOffset = index
                    break
                }
            }
            guard let nulOffset else {
                offset = count
                return rawBytes.extracting(start ..< count)
            }
            offset = nulOffset + 1
            return rawBytes.extracting(start ..< nulOffset)
            #endif
        }

    }

}



// MARK: - Sequence-like operations

extension PosixRawExtendedAttributeNameList.View {

    /// Returns an iterator over the attribute names in this view, in order.
    @_lifetime(copy self)
    public func makeIterator() -> PosixRawExtendedAttributeNameList.Iterator {
        .init(rawBytes: rawBytes)
    }

    /// Calls `body` with the raw bytes of each attribute name in order.
    ///
    /// - Parameter body: A closure that receives each attribute name as a `RawSpan` (excluding any trailing NUL
    ///   or length prefix).
    public func forEach<E: Error>(_ body: (RawSpan) throws(E) -> Void) throws(E) {
        var iterator = makeIterator()
        while let name = iterator.next() {
            try body(name)
        }
    }

    /// Returns an array containing the results of transforming each attribute name.
    ///
    /// - Parameter transform: A closure that transforms each attribute name into a new value.
    public func map<T, E: Error>(_ transform: (RawSpan) throws(E) -> T) throws(E) -> [T] {
        var results = [T]()
        var iterator = makeIterator()
        while let name = iterator.next() {
            results.append(try transform(name))
        }
        return results
    }

    /// Returns an array containing the non-`nil` results of transforming each attribute name.
    ///
    /// - Parameter transform: A closure that transforms each attribute name into an optional value.
    public func compactMap<T, E: Error>(_ transform: (RawSpan) throws(E) -> T?) throws(E) -> [T] {
        var results = [T]()
        var iterator = makeIterator()
        while let name = iterator.next() {
            if let result = try transform(name) {
                results.append(result)
            }
        }
        return results
    }

    /// Combines the attribute names into a single value using the given closure.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - nextPartialResult: A closure that combines an accumulating value and an attribute name into a new value.
    public func reduce<T: ~Copyable, E: Error>(
        _ initialResult: consuming T,
        _ nextPartialResult: (consuming T, RawSpan) throws(E) -> T
    ) throws(E) -> T {
        var result = initialResult
        var iterator = makeIterator()
        while let name = iterator.next() {
            result = try nextPartialResult(result, name)
        }
        return result
    }

    /// Combines the attribute names into a single value by updating `initialResult` for each name.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - updateAccumulatingResult: A closure that updates the accumulated value with each attribute name.
    public func reduce<T: ~Copyable, E: Error>(
        into initialResult: consuming T,
        _ updateAccumulatingResult: (inout T, RawSpan) throws(E) -> Void
    ) throws(E) -> T {
        var result = initialResult
        var iterator = makeIterator()
        while let name = iterator.next() {
            try updateAccumulatingResult(&result, name)
        }
        return result
    }

    /// The first attribute name in the view, or `nil` if it is empty.
    public var first: RawSpan? {
        @_lifetime(copy self)
        get {
            var iterator = makeIterator()
            return iterator.next()
        }
    }

    /// Returns the first attribute name that satisfies `predicate`, or `nil` if none does.
    ///
    /// - Parameter predicate: A closure checking whether an attribute name satisfies a condition.
    @_lifetime(copy self)
    public func first<E: Error>(where predicate: (RawSpan) throws(E) -> Bool) throws(E) -> RawSpan? {
        var iterator = makeIterator()
        while let name = iterator.next() {
            if try predicate(name) {
                return name
            }
        }
        return nil
    }

    /// Returns whether any attribute name satisfies `predicate`.
    ///
    /// - Parameter predicate: A closure checking whether an attribute name satisfies a condition.
    public func contains<E: Error>(where predicate: (RawSpan) throws(E) -> Bool) throws(E) -> Bool {
        var iterator = makeIterator()
        while let name = iterator.next() {
            if try predicate(name) {
                return true
            }
        }
        return false
    }

}



extension PosixRawExtendedAttributeNameList {

    /// Returns an iterator over the attribute names in this list, in order.
    ///
    /// - Seealso: ``View/makeIterator()``
    @_lifetime(borrow self)
    public func makeIterator() -> Iterator {
        view.makeIterator()
    }

    /// Calls `body` with the raw bytes of each attribute name in order.
    ///
    /// - Parameter body: A closure that receives each attribute name as a `RawSpan`.
    ///
    /// - Seealso: ``View/forEach(_:)``
    public func forEach<E: Error>(_ body: (RawSpan) throws(E) -> Void) throws(E) {
        try view.forEach(body)
    }

    /// Returns an array containing the results of transforming each attribute name.
    ///
    /// - Parameter transform: A closure that transforms each attribute name into a new value.
    ///
    /// - Seealso: ``View/map(_:)``
    public func map<T, E: Error>(_ transform: (RawSpan) throws(E) -> T) throws(E) -> [T] {
        try view.map(transform)
    }

    /// Returns an array containing the non-`nil` results of transforming each attribute name.
    ///
    /// - Parameter transform: A closure that transforms each attribute name into an optional value.
    ///
    /// - Seealso: ``View/compactMap(_:)``
    public func compactMap<T, E: Error>(_ transform: (RawSpan) throws(E) -> T?) throws(E) -> [T] {
        try view.compactMap(transform)
    }

    /// Combines the attribute names into a single value using the given closure.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - nextPartialResult: A closure that combines an accumulating value and an attribute name into a new value.
    ///
    /// - Seealso: ``View/reduce(_:_:)``
    public func reduce<T: ~Copyable, E: Error>(
        _ initialResult: consuming T,
        _ nextPartialResult: (consuming T, RawSpan) throws(E) -> T
    ) throws(E) -> T {
        try view.reduce(initialResult, nextPartialResult)
    }

    /// Combines the attribute names into a single value by updating `initialResult` for each name.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - updateAccumulatingResult: A closure that updates the accumulated value with each attribute name.
    ///
    /// - Seealso: ``View/reduce(into:_:)``
    public func reduce<T: ~Copyable, E: Error>(
        into initialResult: consuming T,
        _ updateAccumulatingResult: (inout T, RawSpan) throws(E) -> Void
    ) throws(E) -> T {
        try view.reduce(into: initialResult, updateAccumulatingResult)
    }

    /// The first attribute name in the list, or `nil` if it is empty.
    public var first: RawSpan? {
        @_lifetime(borrow self)
        get {
            view.first
        }
    }

    /// Returns the first attribute name that satisfies `predicate`, or `nil` if none does.
    ///
    /// - Parameter predicate: A closure checking whether an attribute name satisfies a condition.
    ///
    /// - Seealso: ``View/first(where:)``
    @_lifetime(borrow self)
    public func first<E: Error>(where predicate: (RawSpan) throws(E) -> Bool) throws(E) -> RawSpan? {
        try view.first(where: predicate)
    }

    /// Returns whether any attribute name satisfies `predicate`.
    ///
    /// - Parameter predicate: A closure checking whether an attribute name satisfies a condition.
    ///
    /// - Seealso: ``View/contains(where:)``
    public func contains<E: Error>(where predicate: (RawSpan) throws(E) -> Bool) throws(E) -> Bool {
        try view.contains(where: predicate)
    }

}



// A read-only view whose storage the lifetime system keeps immutably borrowed for as long as the view lives.
extension PosixRawExtendedAttributeNameList.View: @unchecked Sendable {}

#endif
