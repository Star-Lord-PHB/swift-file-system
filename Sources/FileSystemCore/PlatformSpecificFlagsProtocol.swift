/// A set of flags that belongs to one platform, and that code for every platform can use.
///
/// On any other platform the set never holds a flag, and every query returns `false`.
///
/// Keep these points in mind when you write a type that conforms to it:
/// - On any other platform, ``unsafeRawValue`` must always be `nil`, whatever value ``init(unsafeRawValue:)`` gets. The
///   compiler can't check this. For example, an empty array literal passes 0 to the initializer. If the type kept it,
///   the queries could return `true` for flags that aren't there.
/// - Declare every flag on every platform. On any other platform, create it from `nil`.
/// - Don't conform the type to `SetAlgebra` or `Equatable`. On any other platform all of its values are the same, so
///   operations such as `==` and `isSuperset(of:)` would return `true` for flags that aren't there.
public protocol PlatformSpecificFlagsProtocol: Sendable, ExpressibleByArrayLiteral where ArrayLiteralElement == Self {

    associatedtype RawValue: FixedWidthInteger

    /// The native value, or `nil` on any other platform.
    ///
    /// - Warning: Don't compare it to find out which flags are present. On any other platform, `nil == nil` and
    ///   `nil != 0` are both `true`.
    var unsafeRawValue: RawValue? { get }

    /// Creates a set from a native value.
    ///
    /// - Parameter unsafeRawValue: The native value. It is ignored on any other platform.
    init(unsafeRawValue: RawValue?)

}



extension PlatformSpecificFlagsProtocol {

    @inlinable
    public init(arrayLiteral elements: Self...) {
        // `.init()` would be this initializer again, with no elements.
        self = elements.reduce(.init(unsafeRawValue: 0)) { $0.union($1) }
    }

    /// Returns whether all of the given flags are present.
    ///
    /// It is always `false` on any other platform, even if `other` is empty.
    @inlinable
    public func contains(_ other: Self) -> Bool {
        guard let rawValue1 = self.unsafeRawValue else { return false }
        guard let rawValue2 = other.unsafeRawValue else { return false }
        return rawValue1 & rawValue2 == rawValue2
    }

    /// Returns whether at least one of the given flags is present.
    ///
    /// It is always `false` on any other platform.
    @inlinable
    public func contains(anyOf other: Self) -> Bool {
        guard let rawValue1 = self.unsafeRawValue else { return false }
        guard let rawValue2 = other.unsafeRawValue else { return false }
        return rawValue1 & rawValue2 != 0
    }

    /// Returns a set with the flags of both sets.
    @inlinable
    public func union(_ other: Self) -> Self {
        guard let rawValue1 = self.unsafeRawValue else { return other }
        guard let rawValue2 = other.unsafeRawValue else { return self }
        return .init(unsafeRawValue: rawValue1 | rawValue2)
    }

    /// Returns a set with the flags that both sets have.
    @inlinable
    public func intersection(_ other: Self) -> Self {
        guard let rawValue1 = self.unsafeRawValue else { return [] }
        guard let rawValue2 = other.unsafeRawValue else { return [] }
        return .init(unsafeRawValue: rawValue1 & rawValue2)
    }

    /// Returns a set with the flags of this set that `other` doesn't have.
    @inlinable
    public func subtracting(_ other: Self) -> Self {
        guard let rawValue1 = self.unsafeRawValue else { return self }
        guard let rawValue2 = other.unsafeRawValue else { return self }
        return .init(unsafeRawValue: rawValue1 & ~rawValue2)
    }

    /// Adds the flags of `other`.
    @inlinable
    public mutating func formUnion(_ other: Self) {
        self = self.union(other)
    }

    /// Removes the flags of `other`.
    @inlinable
    public mutating func subtract(_ other: Self) {
        self = self.subtracting(other)
    }

}
