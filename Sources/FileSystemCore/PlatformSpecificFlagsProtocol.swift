/// A set of flags that belongs to one platform, and that code for every platform can use.
///
/// On any other platform the set never holds a flag, and every query returns `false`.
///
/// ## Conforming to the Protocol
///
/// To implement this protocol without writing the set operations by hand, conform to
/// ``NativePlatformSpecificFlagsProtocol`` (or `OptionSet`) on the native platform, and to
/// ``UnavailablePlatformSpecificFlagsProtocol`` on other platforms.
///
/// ```swift
/// struct ExampleFlags: PlatformSpecificFlagsProtocol {
///     #if canImport(Darwin)
///     let rawValue: UInt32
///     init(rawValue: UInt32) { self.rawValue = rawValue }
///     static var hidden: Self { .init(rawValue: UInt32(UF_HIDDEN)) }
///     #else
///     init() {}
///     static var hidden: Self { .init() }
///     #endif
/// }
///
/// #if canImport(Darwin)
/// extension ExampleFlags: NativePlatformSpecificFlagsProtocol {}
/// #else
/// extension ExampleFlags: UnavailablePlatformSpecificFlagsProtocol {}
/// #endif
/// ```
///
/// Keep these points in mind when you write a type that conforms to it:
/// - On any other platform, every query (`contains(_:)` and `contains(anyOf:)`) must return `false`, even for an
///   empty set, and mutating or combining operations must not retain any flags.
/// - Declare every flag on every platform.
/// - On any other platform, don't conform the type to `SetAlgebra`, `OptionSet`, or `Equatable`. All values are
///   indistinguishable there, so operations such as `==` and `isSuperset(of:)` would return `true` for flags that
///   aren't present. On the native platform, the type may conform to `OptionSet` and `Hashable`.
///
/// - Seealso: ``NativePlatformSpecificFlagsProtocol``
/// - Seealso: ``UnavailablePlatformSpecificFlagsProtocol``
public protocol PlatformSpecificFlagsProtocol: Sendable, ExpressibleByArrayLiteral where ArrayLiteralElement == Self {

    /// Creates an empty set of flags.
    init()

    /// Returns whether all of the given flags are present.
    ///
    /// It is always `false` on any other platform, even if `other` is empty.
    func contains(_ other: Self) -> Bool

    /// Returns whether at least one of the given flags is present.
    ///
    /// It is always `false` on any other platform.
    func contains(anyOf other: Self) -> Bool

    /// Returns a set with the flags of both sets.
    func union(_ other: Self) -> Self

    /// Returns a set with the flags that both sets have.
    func intersection(_ other: Self) -> Self

    /// Returns a set with the flags of this set that `other` doesn't have.
    func subtracting(_ other: Self) -> Self

    /// Adds the flags of `other`.
    mutating func formUnion(_ other: Self)

    /// Removes the flags of `other`.
    mutating func subtract(_ other: Self)

}



extension PlatformSpecificFlagsProtocol where Self: OptionSet {

    /// Returns whether at least one of the given flags is present.
    @inlinable
    public func contains(anyOf other: Self) -> Bool {
        !isDisjoint(with: other)
    }

}



/// Default implementation of ``PlatformSpecificFlagsProtocol`` for a type on its native platform that stores a
/// raw bitmask without conforming to `OptionSet` or `Equatable`.
///
/// - Seealso: ``PlatformSpecificFlagsProtocol``
public protocol NativePlatformSpecificFlagsProtocol: PlatformSpecificFlagsProtocol {

    associatedtype RawValue: FixedWidthInteger

    /// The native bitmask value.
    var rawValue: RawValue { get }

    /// Creates a set from a native bitmask value.
    init(rawValue: RawValue)

}



extension NativePlatformSpecificFlagsProtocol {

    @inlinable
    public init() {
        self.init(rawValue: 0)
    }

    @inlinable
    public init(arrayLiteral elements: Self...) {
        self = elements.reduce(.init(rawValue: 0)) { $0.union($1) }
    }

    @inlinable
    public func contains(_ other: Self) -> Bool {
        rawValue & other.rawValue == other.rawValue
    }

    @inlinable
    public func contains(anyOf other: Self) -> Bool {
        rawValue & other.rawValue != 0
    }

    @inlinable
    public func union(_ other: Self) -> Self {
        .init(rawValue: rawValue | other.rawValue)
    }

    @inlinable
    public func intersection(_ other: Self) -> Self {
        .init(rawValue: rawValue & other.rawValue)
    }

    @inlinable
    public func subtracting(_ other: Self) -> Self {
        .init(rawValue: rawValue & ~other.rawValue)
    }

    @inlinable
    public mutating func formUnion(_ other: Self) {
        self = union(other)
    }

    @inlinable
    public mutating func subtract(_ other: Self) {
        self = subtracting(other)
    }

}



/// Default implementation of ``PlatformSpecificFlagsProtocol`` for a type on platforms other than its own,
/// where it holds no storage and every query returns `false`.
///
/// - Seealso: ``PlatformSpecificFlagsProtocol``
public protocol UnavailablePlatformSpecificFlagsProtocol: PlatformSpecificFlagsProtocol {}



extension UnavailablePlatformSpecificFlagsProtocol {

    @inlinable
    public init(arrayLiteral elements: Self...) {
        self.init()
    }

    @inlinable
    public func contains(_ other: Self) -> Bool {
        false
    }

    @inlinable
    public func contains(anyOf other: Self) -> Bool {
        false
    }

    @inlinable
    public func union(_ other: Self) -> Self {
        .init()
    }

    @inlinable
    public func intersection(_ other: Self) -> Self {
        .init()
    }

    @inlinable
    public func subtracting(_ other: Self) -> Self {
        .init()
    }

    @inlinable
    public mutating func formUnion(_ other: Self) {}

    @inlinable
    public mutating func subtract(_ other: Self) {}

}
