#if canImport(WinSDK)

import PlatformCLib



/// Flags of a Windows extended attribute entry.
///
/// Corresponds to `FILE_FULL_EA_INFORMATION.Flags`. Available only on Windows.
///
/// - Seealso: [FILE_FULL_EA_INFORMATION structure][ea-info]
///
/// [ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_full_ea_information
public struct WindowsExtendedAttributeFlags: OptionSet, Sendable, Hashable {

    /// The native flags byte.
    public let rawValue: UCHAR

    /// Creates flags from a native flags byte.
    ///
    /// - Parameter rawValue: The native flags byte. It isn't checked.
    public init(rawValue: UCHAR) {
        self.rawValue = rawValue
    }

    /// Marks the extended attribute as required (`FILE_NEED_EA`, `0x80`).
    public static var needEA: Self { .init(rawValue: 0x80) }

}



// Byte offsets of the fixed header fields in a Windows FILE_FULL_EA_INFORMATION entry.
private enum EaEntryLayout {
    static var nextEntryOffset: Int { 0 }  // ULONG
    static var flags: Int { 4 }            // UCHAR
    static var nameLength: Int { 5 }       // UCHAR
    static var valueLength: Int { 6 }      // USHORT
    static var headerSize: Int { 8 }       // Start of EaName bytes, followed by a NUL byte and value bytes
}



/// Unowned, zero-copy view of a single entry inside a Windows `FILE_FULL_EA_INFORMATION` chain.
///
/// Available only on Windows.
///
/// - Seealso: [FILE_FULL_EA_INFORMATION structure][ea-info]
///
/// [ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_full_ea_information
public struct WindowsRawExtendedAttributeEntryView: ~Escapable {

    package let entryPtr: UnsafeUnownedRawPointer

    // Wraps a pointer positioned at the start of a validated FILE_FULL_EA_INFORMATION entry.
    @_lifetime(copy entryPtr)
    package init(entryPtr: UnsafeUnownedRawPointer) {
        self.entryPtr = entryPtr
    }

    /// The flags of this extended attribute entry.
    public var flags: WindowsExtendedAttributeFlags {
        .init(rawValue: entryPtr.unsafeRawPtr.load(fromByteOffset: EaEntryLayout.flags, as: UCHAR.self))
    }

    /// The attribute name as raw bytes, excluding the terminating NUL.
    public var name: RawSpan {
        @_lifetime(copy self)
        get {
            let nameLength = Int(entryPtr.unsafeRawPtr.load(fromByteOffset: EaEntryLayout.nameLength, as: UCHAR.self))
            return _overrideLifetime(
                RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: entryPtr.unsafeRawPtr + EaEntryLayout.headerSize, count: nameLength)),
                copying: self
            )
        }
    }

    /// The attribute value as raw bytes.
    ///
    /// In a chain written through `NtSetEaFile`, an empty value deletes the named extended attribute.
    public var value: RawSpan {
        @_lifetime(copy self)
        get {
            let nameLength = Int(entryPtr.unsafeRawPtr.load(fromByteOffset: EaEntryLayout.nameLength, as: UCHAR.self))
            let valueLength = Int(entryPtr.unsafeRawPtr.loadUnaligned(fromByteOffset: EaEntryLayout.valueLength, as: UInt16.self))
            let valuePtr = entryPtr.unsafeRawPtr + EaEntryLayout.headerSize + nameLength + 1
            return _overrideLifetime(
                RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: valuePtr, count: valueLength)),
                copying: self
            )
        }
    }

}



/// Owns a `ULONG`-aligned `FILE_FULL_EA_INFORMATION` chain of Windows extended attributes.
///
/// Available only on Windows.
///
/// - Seealso: [FILE_FULL_EA_INFORMATION structure][ea-info]
///
/// [ea-info]: https://learn.microsoft.com/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_full_ea_information
public struct WindowsRawExtendedAttributeList: ~Copyable, @unchecked Sendable {

    private var storage: UnsafeOwnedMutableRawAutoPointer?
    private var capacity: Int
    private var lastEntryOffset: Int?

    /// The length of the chain in bytes, `0` when empty.
    public private(set) var byteCount: Int

    /// Whether the list has no entries.
    public var isEmpty: Bool {
        byteCount == 0
    }

    // Borrows the underlying mutable raw base pointer as a copyable pointer without consuming the optional storage.
    private var rawBasePtr: UnsafeMutableRawPointer? {
        switch storage {
            case .some(let ptr): ptr.unsafeRawPtr
            case .none: nil
        }
    }

    /// An unowned, zero-copy view of the chain.
    public var view: View {
        @_lifetime(borrow self)
        get {
            guard let ptr = rawBasePtr, byteCount > 0 else {
                return View()
            }
            return _overrideLifetime(
                View(unsafeBasePtr: UnsafeRawPointer(ptr), byteCount: byteCount),
                borrowing: self
            )
        }
    }

    /// Creates an empty extended attribute list.
    public init() {
        self.storage = nil
        self.capacity = 0
        self.byteCount = 0
        self.lastEntryOffset = nil
    }

    /// Validates a raw `FILE_FULL_EA_INFORMATION` chain and copies it into `ULONG`-aligned storage.
    ///
    /// - Parameter bytes: Raw bytes representing a `FILE_FULL_EA_INFORMATION` chain.
    ///
    /// Returns `nil` if `bytes` isn't a well-formed `FILE_FULL_EA_INFORMATION` chain.
    public init?(copyingRawBytes bytes: RawSpan) {
        guard bytes.byteCount > 0 else {
            self.init()
            return
        }
        guard let lastOffset = Self.validateChainAndFindLastEntryOffset(bytes) else {
            return nil
        }
        let copied = bytes.withUnsafeBytes { raw in
            Self.allocateAlignedCopy(from: raw.baseAddress, byteCount: raw.count)
        }
        self.init(uncheckedBuffer: consume copied, byteCount: bytes.byteCount, lastEntryOffset: lastOffset)
    }

    // Copies `byteCount` bytes into a ULONG-aligned buffer; shared by `init?(copyingRawBytes:)` and `View.detach()`.
    fileprivate static func allocateAlignedCopy(
        from basePtr: UnsafeRawPointer?,
        byteCount: Int
    ) -> UnsafeOwnedMutableRawAutoPointer? {
        guard let basePtr, byteCount > 0 else { return nil }
        let allocated = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
            byteCount: byteCount,
            alignment: MemoryLayout<ULONG>.alignment
        )
        allocated.unsafeRawPtr.copyMemory(from: basePtr, byteCount: byteCount)
        return allocated
    }

    // Takes ownership of a ULONG-aligned buffer holding a validated FILE_FULL_EA_INFORMATION chain.
    package init(
        uncheckedBuffer: consuming UnsafeOwnedMutableRawAutoPointer?,
        byteCount: Int,
        lastEntryOffset: Int? = nil
    ) {
        precondition(byteCount >= 0, "byteCount must be non-negative")
        precondition(byteCount == 0 || uncheckedBuffer != nil, "Non-empty list requires a buffer")
        if byteCount == 0 {
            self.storage = nil
            self.capacity = 0
            self.byteCount = 0
            self.lastEntryOffset = nil
        } else {
            self.storage = uncheckedBuffer
            self.capacity = byteCount
            self.byteCount = byteCount
            self.lastEntryOffset = lastEntryOffset
        }
    }

    /// Appends an extended attribute entry to the chain.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes (1 to 255 bytes, containing no NUL byte).
    ///   - value: The attribute value as raw bytes (0 to 65,535 bytes). An empty value encodes a deletion entry for
    ///     `NtSetEaFile`.
    ///   - flags: The entry flags. Defaults to empty.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` (without a system error code) if
    ///   `name` or `value` violates the format limits, or if the resulting chain would exceed `UInt32.max` bytes.
    public mutating func append(
        name: RawSpan,
        value: RawSpan,
        flags: WindowsExtendedAttributeFlags = []
    ) throws(LowLevelError) {
        try name.withUnsafeBytes { namePtr throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try appendValidated(nameBytes: namePtr, valueBytes: valuePtr, flags: flags)
            }
        }
    }

    /// Appends an extended attribute entry to the chain.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the attribute (1 to 255 bytes excluding the terminating NUL).
    ///   - value: The attribute value bytes (0 to 65,535 bytes). An empty buffer encodes a deletion entry for
    ///     `NtSetEaFile`.
    ///   - flags: The entry flags. Defaults to empty.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` (without a system error code) if
    ///   `name` or `value` violates the format limits, or if the resulting chain would exceed `UInt32.max` bytes.
    public mutating func append(
        name: UnsafePointer<CChar>,
        value: UnsafeRawBufferPointer,
        flags: WindowsExtendedAttributeFlags = []
    ) throws(LowLevelError) {
        let nameLength = strlen(name)
        let nameBuffer = UnsafeRawBufferPointer(start: UnsafeRawPointer(name), count: nameLength)
        try appendValidated(nameBytes: nameBuffer, valueBytes: value, flags: flags)
    }

    /// Appends a deletion entry (an entry with an empty value) for the named extended attribute.
    ///
    /// - Parameter name: The attribute name as raw bytes (1 to 255 bytes, containing no NUL byte).
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` (without a system error code) if
    ///   `name` violates the format limits, or if the resulting chain would exceed `UInt32.max` bytes.
    public mutating func appendDeletion(for name: RawSpan) throws(LowLevelError) {
        try append(name: name, value: RawSpan(), flags: [])
    }

    /// Appends a deletion entry (an entry with an empty value) for the named extended attribute.
    ///
    /// - Parameter name: A NUL-terminated C string naming the attribute (1 to 255 bytes excluding the terminating NUL).
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` (without a system error code) if
    ///   `name` violates the format limits, or if the resulting chain would exceed `UInt32.max` bytes.
    public mutating func appendDeletion(for name: UnsafePointer<CChar>) throws(LowLevelError) {
        try append(name: name, value: UnsafeRawBufferPointer(start: nil, count: 0), flags: [])
    }

    /// Accesses the underlying `ULONG`-aligned chain bytes in a closure.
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

    // Validates lengths and NUL bytes, patches the previous last entry's NextEntryOffset and padding, and encodes the new entry.
    private mutating func appendValidated(
        nameBytes: UnsafeRawBufferPointer,
        valueBytes: UnsafeRawBufferPointer,
        flags: WindowsExtendedAttributeFlags
    ) throws(LowLevelError) {
        let nameLength = nameBytes.count
        let valueLength = valueBytes.count
        guard nameLength >= 1, nameLength <= Int(UInt8.max), valueLength <= Int(UInt16.max) else {
            throw .init(kind: .invalidInput)
        }
        for index in 0 ..< nameLength {
            if nameBytes.load(fromByteOffset: index, as: UInt8.self) == 0 {
                throw .init(kind: .invalidInput)
            }
        }

        let newEntrySize = EaEntryLayout.headerSize + nameLength + 1 + valueLength

        let newEntryOffset: Int
        var previousEntryPatch = nil as (offset: Int, nextDelta: UInt32, zeroFillRange: Range<Int>)?

        if byteCount == 0 {
            newEntryOffset = 0
        } else {
            let prevOffset = resolvedLastEntryOffset()
            let base = rawBasePtr!
            let prevNameLen = Int(base.load(fromByteOffset: prevOffset + EaEntryLayout.nameLength, as: UCHAR.self))
            let prevValueLen = Int(base.loadUnaligned(fromByteOffset: prevOffset + EaEntryLayout.valueLength, as: UInt16.self))
            let prevContentEnd = prevOffset + EaEntryLayout.headerSize + prevNameLen + 1 + prevValueLen
            let prevUnalignedSize = prevContentEnd - prevOffset
            let prevAlignedSize = (prevUnalignedSize + 3) & ~3
            newEntryOffset = prevOffset + prevAlignedSize
            previousEntryPatch = (
                offset: prevOffset,
                nextDelta: UInt32(prevAlignedSize),
                zeroFillRange: prevContentEnd ..< newEntryOffset
            )
        }

        let (newByteCount, overflow) = newEntryOffset.addingReportingOverflow(newEntrySize)
        guard !overflow, newByteCount <= Int(UInt32.max) else {
            throw .init(kind: .invalidInput)
        }

        ensureCapacity(newByteCount)

        let base = rawBasePtr!
        if let patch = previousEntryPatch {
            base.storeBytes(of: patch.nextDelta, toByteOffset: patch.offset + EaEntryLayout.nextEntryOffset, as: UInt32.self)
            for padIndex in patch.zeroFillRange {
                base.storeBytes(of: 0 as UInt8, toByteOffset: padIndex, as: UInt8.self)
            }
        }

        base.storeBytes(of: 0 as UInt32, toByteOffset: newEntryOffset + EaEntryLayout.nextEntryOffset, as: UInt32.self)
        base.storeBytes(of: flags.rawValue, toByteOffset: newEntryOffset + EaEntryLayout.flags, as: UCHAR.self)
        base.storeBytes(of: UInt8(nameLength), toByteOffset: newEntryOffset + EaEntryLayout.nameLength, as: UCHAR.self)
        base.storeBytes(of: UInt16(valueLength), toByteOffset: newEntryOffset + EaEntryLayout.valueLength, as: UInt16.self)

        if let nameBase = nameBytes.baseAddress {
            (base + newEntryOffset + EaEntryLayout.headerSize).copyMemory(from: nameBase, byteCount: nameLength)
        }
        base.storeBytes(of: 0 as UInt8, toByteOffset: newEntryOffset + EaEntryLayout.headerSize + nameLength, as: UInt8.self)
        if valueLength > 0, let valueBase = valueBytes.baseAddress {
            (base + newEntryOffset + EaEntryLayout.headerSize + nameLength + 1).copyMemory(from: valueBase, byteCount: valueLength)
        }

        self.byteCount = newByteCount
        self.lastEntryOffset = newEntryOffset
    }

    // Returns the cached byte offset of the last entry, walking the chain once if constructed from a raw NT query buffer.
    private mutating func resolvedLastEntryOffset() -> Int {
        if let lastEntryOffset {
            return lastEntryOffset
        }
        let base = rawBasePtr!
        var offset = 0
        while true {
            let next = Int(base.loadUnaligned(fromByteOffset: offset + EaEntryLayout.nextEntryOffset, as: UInt32.self))
            if next == 0 {
                self.lastEntryOffset = offset
                return offset
            }
            offset += next
        }
    }

    // Grows the ULONG-aligned backing buffer to hold at least `required` bytes.
    private mutating func ensureCapacity(_ required: Int) {
        guard required > capacity else { return }
        let doubled = capacity <= (Int.max / 2) ? capacity * 2 : required
        let newCapacity = max(max(required, doubled), 64)
        let newStorage = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
            byteCount: newCapacity,
            alignment: MemoryLayout<ULONG>.alignment
        )
        if let oldBase = rawBasePtr, byteCount > 0 {
            newStorage.unsafeRawPtr.copyMemory(from: oldBase, byteCount: byteCount)
        }
        self.storage = consume newStorage
        self.capacity = newCapacity
    }

    // Validates a non-empty FILE_FULL_EA_INFORMATION chain and returns the byte offset of its last entry, or nil if invalid.
    private static func validateChainAndFindLastEntryOffset(_ bytes: RawSpan) -> Int? {
        let count = bytes.byteCount
        var offset = 0
        while true {
            guard offset + EaEntryLayout.headerSize <= count else { return nil }
            let nextEntryOffset = Int(bytes.unsafeLoadUnaligned(fromByteOffset: offset + EaEntryLayout.nextEntryOffset, as: UInt32.self))
            let nameLength = Int(bytes.unsafeLoad(fromByteOffset: offset + EaEntryLayout.nameLength, as: UCHAR.self))
            let valueLength = Int(bytes.unsafeLoadUnaligned(fromByteOffset: offset + EaEntryLayout.valueLength, as: UInt16.self))
            guard nameLength >= 1 else { return nil }

            let nameStart = offset + EaEntryLayout.headerSize
            let nulOffset = nameStart + nameLength
            let contentEnd = nulOffset + 1 + valueLength
            guard contentEnd <= count else { return nil }

            for index in nameStart ..< nulOffset {
                if bytes.unsafeLoad(fromByteOffset: index, as: UInt8.self) == 0 {
                    return nil
                }
            }
            guard bytes.unsafeLoad(fromByteOffset: nulOffset, as: UInt8.self) == 0 else {
                return nil
            }

            if nextEntryOffset == 0 {
                // Allow up to 3 bytes of trailing 4-byte alignment padding on the last entry.
                let maxPaddedEnd = (contentEnd + 3) & ~3
                guard count <= maxPaddedEnd else { return nil }
                return offset
            }

            guard nextEntryOffset % MemoryLayout<ULONG>.alignment == 0 else { return nil }
            let (nextOffset, overflow) = offset.addingReportingOverflow(nextEntryOffset)
            guard !overflow, nextOffset >= contentEnd, nextOffset < count else {
                return nil
            }
            offset = nextOffset
        }
    }

}



extension WindowsRawExtendedAttributeList {

    /// Unowned, zero-copy view of a ``WindowsRawExtendedAttributeList``.
    public struct View: ~Escapable {

        package let basePtr: UnsafeRawPointer?

        /// The length of the chain in bytes, `0` when empty.
        public let byteCount: Int

        // Creates an empty view with no backing storage.
        @_lifetime(immortal)
        package init() {
            self.basePtr = nil
            self.byteCount = 0
        }

        // Creates a view pointing to a validated FILE_FULL_EA_INFORMATION chain; caller overrides lifetime to owner.
        @_lifetime(immortal)
        package init(unsafeBasePtr: UnsafeRawPointer, byteCount: Int) {
            self.basePtr = unsafeBasePtr
            self.byteCount = byteCount
        }

        /// Whether the chain has no entries.
        public var isEmpty: Bool {
            byteCount == 0
        }

        /// Copies the view into an independent ``WindowsRawExtendedAttributeList``.
        public func detach() -> WindowsRawExtendedAttributeList {
            let copied = WindowsRawExtendedAttributeList.allocateAlignedCopy(from: basePtr, byteCount: byteCount)
            return .init(uncheckedBuffer: consume copied, byteCount: byteCount)
        }

        /// Accesses the underlying `ULONG`-aligned chain bytes in a closure.
        ///
        /// - Parameter body: A closure that receives the raw buffer. It is empty when ``isEmpty`` is `true`.
        /// - Returns: The value returned by `body`.
        ///
        /// - Warning: Don't return or store the buffer pointer outside `body`.
        public func withUnsafeRawBytes<R: ~Copyable, E: Error>(
            _ body: (UnsafeRawBufferPointer) throws(E) -> R
        ) throws(E) -> R {
            guard let basePtr, byteCount > 0 else {
                return try body(UnsafeRawBufferPointer(start: nil, count: 0))
            }
            return try body(UnsafeRawBufferPointer(start: basePtr, count: byteCount))
        }

    }


    /// An iterator over the entries of a ``WindowsRawExtendedAttributeList`` or its
    /// ``WindowsRawExtendedAttributeList/View``, in order.
    public struct Iterator: ~Escapable {

        private var nextEntryPtr: UnsafeRawPointer?

        // Creates an exhausted iterator for an empty chain.
        @_lifetime(immortal)
        fileprivate init() {
            self.nextEntryPtr = nil
        }

        // Starts iteration at the first entry of a validated chain; caller overrides lifetime to the parent view.
        @_lifetime(immortal)
        fileprivate init(unsafeBasePtr: UnsafeRawPointer) {
            self.nextEntryPtr = unsafeBasePtr
        }

        /// Returns the next entry in the chain, or `nil` after the last one.
        @_lifetime(copy self)
        public mutating func next() -> WindowsRawExtendedAttributeEntryView? {
            guard let current = nextEntryPtr else { return nil }
            let nextDelta = Int(current.loadUnaligned(fromByteOffset: EaEntryLayout.nextEntryOffset, as: UInt32.self))
            if nextDelta == 0 {
                nextEntryPtr = nil
            } else {
                nextEntryPtr = current + nextDelta
            }
            return .init(entryPtr: .init(unownedPointer: current))
        }

    }

}



// MARK: - Sequence-like operations

extension WindowsRawExtendedAttributeList.View {

    /// Returns an iterator over the entries in this chain, in order.
    @_lifetime(copy self)
    public func makeIterator() -> WindowsRawExtendedAttributeList.Iterator {
        guard let basePtr, byteCount > 0 else {
            return .init()
        }
        return _overrideLifetime(WindowsRawExtendedAttributeList.Iterator(unsafeBasePtr: basePtr), copying: self)
    }

    /// Calls `body` with each entry view in order.
    ///
    /// - Parameter body: A closure that receives each entry view.
    public func forEach<E: Error>(_ body: (WindowsRawExtendedAttributeEntryView) throws(E) -> Void) throws(E) {
        var iterator = makeIterator()
        while let entry = iterator.next() {
            try body(entry)
        }
    }

    /// Returns an array containing the results of transforming each entry view.
    ///
    /// - Parameter transform: A closure that transforms each entry view into a new value.
    public func map<T, E: Error>(_ transform: (WindowsRawExtendedAttributeEntryView) throws(E) -> T) throws(E) -> [T] {
        var results = [T]()
        var iterator = makeIterator()
        while let entry = iterator.next() {
            results.append(try transform(entry))
        }
        return results
    }

    /// Returns an array containing the non-`nil` results of transforming each entry view.
    ///
    /// - Parameter transform: A closure that transforms each entry view into an optional value.
    public func compactMap<T, E: Error>(_ transform: (WindowsRawExtendedAttributeEntryView) throws(E) -> T?) throws(E) -> [T] {
        var results = [T]()
        var iterator = makeIterator()
        while let entry = iterator.next() {
            if let result = try transform(entry) {
                results.append(result)
            }
        }
        return results
    }

    /// Combines the entries into a single value using the given closure.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - nextPartialResult: A closure that combines an accumulating value and an entry view into a new value.
    public func reduce<T: ~Copyable, E: Error>(
        _ initialResult: consuming T,
        _ nextPartialResult: (consuming T, WindowsRawExtendedAttributeEntryView) throws(E) -> T
    ) throws(E) -> T {
        var result = initialResult
        var iterator = makeIterator()
        while let entry = iterator.next() {
            result = try nextPartialResult(result, entry)
        }
        return result
    }

    /// Combines the entries into a single value by updating `initialResult` for each entry.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - updateAccumulatingResult: A closure that updates the accumulated value with each entry view.
    public func reduce<T: ~Copyable, E: Error>(
        into initialResult: consuming T,
        _ updateAccumulatingResult: (inout T, WindowsRawExtendedAttributeEntryView) throws(E) -> Void
    ) throws(E) -> T {
        var result = initialResult
        var iterator = makeIterator()
        while let entry = iterator.next() {
            try updateAccumulatingResult(&result, entry)
        }
        return result
    }

    /// The first entry in the chain, or `nil` if it is empty.
    public var first: WindowsRawExtendedAttributeEntryView? {
        @_lifetime(copy self)
        get {
            var iterator = makeIterator()
            return iterator.next()
        }
    }

    /// Returns the first entry that satisfies `predicate`, or `nil` if none does.
    ///
    /// - Parameter predicate: A closure checking whether an entry satisfies a condition.
    @_lifetime(copy self)
    public func first<E: Error>(
        where predicate: (WindowsRawExtendedAttributeEntryView) throws(E) -> Bool
    ) throws(E) -> WindowsRawExtendedAttributeEntryView? {
        var iterator = makeIterator()
        while let entry = iterator.next() {
            if try predicate(entry) {
                return entry
            }
        }
        return nil
    }

    /// Returns whether any entry satisfies `predicate`.
    ///
    /// - Parameter predicate: A closure checking whether an entry satisfies a condition.
    public func contains<E: Error>(
        where predicate: (WindowsRawExtendedAttributeEntryView) throws(E) -> Bool
    ) throws(E) -> Bool {
        var iterator = makeIterator()
        while let entry = iterator.next() {
            if try predicate(entry) {
                return true
            }
        }
        return false
    }

}



extension WindowsRawExtendedAttributeList {

    /// Returns an iterator over the entries in this chain, in order.
    ///
    /// - Seealso: ``View/makeIterator()``
    @_lifetime(borrow self)
    public func makeIterator() -> Iterator {
        view.makeIterator()
    }

    /// Calls `body` with each entry view in order.
    ///
    /// - Parameter body: A closure that receives each entry view.
    ///
    /// - Seealso: ``View/forEach(_:)``
    public func forEach<E: Error>(_ body: (WindowsRawExtendedAttributeEntryView) throws(E) -> Void) throws(E) {
        try view.forEach(body)
    }

    /// Returns an array containing the results of transforming each entry view.
    ///
    /// - Parameter transform: A closure that transforms each entry view into a new value.
    ///
    /// - Seealso: ``View/map(_:)``
    public func map<T, E: Error>(_ transform: (WindowsRawExtendedAttributeEntryView) throws(E) -> T) throws(E) -> [T] {
        try view.map(transform)
    }

    /// Returns an array containing the non-`nil` results of transforming each entry view.
    ///
    /// - Parameter transform: A closure that transforms each entry view into an optional value.
    ///
    /// - Seealso: ``View/compactMap(_:)``
    public func compactMap<T, E: Error>(_ transform: (WindowsRawExtendedAttributeEntryView) throws(E) -> T?) throws(E) -> [T] {
        try view.compactMap(transform)
    }

    /// Combines the entries into a single value using the given closure.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - nextPartialResult: A closure that combines an accumulating value and an entry view into a new value.
    ///
    /// - Seealso: ``View/reduce(_:_:)``
    public func reduce<T: ~Copyable, E: Error>(
        _ initialResult: consuming T,
        _ nextPartialResult: (consuming T, WindowsRawExtendedAttributeEntryView) throws(E) -> T
    ) throws(E) -> T {
        try view.reduce(initialResult, nextPartialResult)
    }

    /// Combines the entries into a single value by updating `initialResult` for each entry.
    ///
    /// - Parameters:
    ///   - initialResult: The initial accumulated value.
    ///   - updateAccumulatingResult: A closure that updates the accumulated value with each entry view.
    ///
    /// - Seealso: ``View/reduce(into:_:)``
    public func reduce<T: ~Copyable, E: Error>(
        into initialResult: consuming T,
        _ updateAccumulatingResult: (inout T, WindowsRawExtendedAttributeEntryView) throws(E) -> Void
    ) throws(E) -> T {
        try view.reduce(into: initialResult, updateAccumulatingResult)
    }

    /// The first entry in the chain, or `nil` if it is empty.
    public var first: WindowsRawExtendedAttributeEntryView? {
        @_lifetime(borrow self)
        get {
            view.first
        }
    }

    /// Returns the first entry that satisfies `predicate`, or `nil` if none does.
    ///
    /// - Parameter predicate: A closure checking whether an entry satisfies a condition.
    ///
    /// - Seealso: ``View/first(where:)``
    @_lifetime(borrow self)
    public func first<E: Error>(
        where predicate: (WindowsRawExtendedAttributeEntryView) throws(E) -> Bool
    ) throws(E) -> WindowsRawExtendedAttributeEntryView? {
        try view.first(where: predicate)
    }

    /// Returns whether any entry satisfies `predicate`.
    ///
    /// - Parameter predicate: A closure checking whether an entry satisfies a condition.
    ///
    /// - Seealso: ``View/contains(where:)``
    public func contains<E: Error>(
        where predicate: (WindowsRawExtendedAttributeEntryView) throws(E) -> Bool
    ) throws(E) -> Bool {
        try view.contains(where: predicate)
    }

}



// A read-only view whose storage the lifetime system keeps immutably borrowed for as long as the view lives
// (all mutations are `mutating` on the owner), so concurrent reads are safe.
extension WindowsRawExtendedAttributeList.View: @unchecked Sendable {}

#endif
