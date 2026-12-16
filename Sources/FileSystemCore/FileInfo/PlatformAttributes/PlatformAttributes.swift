import CFileSystem


@usableFromInline
protocol PlatformFileAttributesProtocol: Sendable, ExpressibleByArrayLiteral {}



extension PlatformFileAttributesProtocol {

    @usableFromInline static var _allWithNameAsArray: [(Self, StaticString)]? { nil }
    @usableFromInline static var _all: Self { [] }

    @usableFromInline
    var _isReadOnly: Bool? {
        get { nil }
        set {  }
    }
    @usableFromInline
    var _isHidden: Bool? {
        get { nil }
        set { }
    }
    @usableFromInline
    var _isImmutable: Bool? {
        get { nil }
        set { }
    }
    @usableFromInline
    var _isCompressed: Bool? {
        nil
    }
    @usableFromInline
    var _isAppendOnly: Bool? {
        get { nil }
        set {  }
    }
    @usableFromInline
    var _isEncrypted: Bool? {
        nil
    }

}



/// The file attributes of an item, such as hidden, read-only or immutable.
///
/// Each platform has its own attributes, under its own name. They are the members of a type for that platform, such as
/// ``Darwin/isHidden``:
///
/// | Platform | Native name | Types |
/// | --- | --- | --- |
/// | Darwin | File flags (`UF_*` and `SF_*`) | ``Darwin`` and ``BSD`` |
/// | FreeBSD | File flags (`UF_*` and `SF_*`) | ``FreeBSD`` and ``BSD`` |
/// | OpenBSD | File flags (`UF_*` and `SF_*`) | ``OpenBSD`` and ``BSD`` |
/// | Linux and Android | File attributes that `statx` reports (`STATX_ATTR_*`) | ``Linux`` |
/// | Windows | File attributes (`FILE_ATTRIBUTE_*`) | ``Windows`` |
///
/// ``BSD`` has the flags that Darwin, FreeBSD and OpenBSD share.
///
/// On Linux and Android, some of these attributes mirror inode flags, which `LinuxInodeFlags` holds in full.
///
/// The properties ``isReadOnly``, ``isHidden``, ``isImmutable``, ``isAppendOnly``, ``isCompressed`` and ``isEncrypted``
/// check a meaning that several platforms share. Each of them is `nil` on a platform that does not have that meaning.
/// All of them except ``isCompressed`` and ``isEncrypted`` can also be set. Setting one has no effect on a platform
/// where it is `nil`, and setting one to `nil` has no effect on any platform.
///
/// ## Code for One Platform
///
/// The value itself holds the attributes of the current platform only. Create attributes with the function that has the
/// name of the platform. The function is available only on that platform:
///
/// ```swift
/// #if canImport(Darwin)
/// var attributes: PlatformFileAttributes = .darwin([.isHidden, .noDump])
/// attributes.remove(.darwin(.noDump))
/// #endif
/// ```
///
/// ## Code for Every Platform
///
/// The property that has the name of a platform, such as ``darwin``, gives the attributes of that platform. It is `nil`
/// on any other platform. Code that uses it compiles on every platform:
///
/// ```swift
/// if let flags = attributes.darwin, flags.contains(.isHidden) { … }
///
/// if attributes.windows?.contains(.isSystem) ?? false { … }
/// ```
///
/// To check that an attribute is missing, write `!= true`. The result is `true` on any other platform:
///
/// ```swift
/// if attributes.windows?.contains(.isSystem) != true { … }
/// ```
///
/// Don't write `== false` for this. The result is `false` on any other platform, as if the attribute were there.
///
/// Changes work the same way, and do nothing on any other platform:
///
/// ```swift
/// attributes.darwin?.formUnion([.isHidden, .noDump])
/// attributes.windows?.subtract(.isHidden)
/// ```
///
/// Setting the property itself, as in `attributes.darwin = [.isHidden]`, replaces all the attributes. The ``bsd``
/// property is only for queries and can't be set.
///
/// ## Setting the Attributes of an Item
///
/// Setting the attributes of an item replaces the ones it has. An attribute that you leave out is cleared. If the
/// system doesn't let you change it, it is kept or the call fails, depending on the attribute and the platform.
///
/// To change only some of the attributes, start from the ones that the item has. Skip the call on a platform that does
/// not have the attribute, because it can fail there even if nothing changes:
///
/// ```swift
/// var attributes = try fileSystem.info(ofItemAt: path).attributes
/// if attributes.isHidden != nil {
///     attributes.isHidden = true
///     try fileSystem.setAttributes(forItemAt: path, attributes: attributes)
/// }
/// ```
///
/// - Warning: On Darwin, don't leave out ``Darwin/isCompressed`` if the file has it. The file would then read as empty.
public struct PlatformFileAttributes: PlatformFileAttributesProtocol, SetAlgebra, Hashable {

    public typealias RawValue = PlatformInteropTypes.FileAttribute


    /// The native value on the current platform.
    public let rawValue: RawValue


    /// Creates attributes from a native value of the current platform.
    ///
    /// - Parameter unsafeRawValue: The native value. It isn't checked.
    ///
    /// The same value means other attributes on another platform. Use the members of the platform's type, such as
    /// ``Darwin/isHidden``, where you can.
    @inlinable
    public init(unsafeRawValue: RawValue) {
        self.rawValue = unsafeRawValue
    }


    /// Whether the file is read-only, and `nil` if not available on the current platform
    /// 
    /// Supported on FreeBSD and Windows
    @inlinable 
    public var isReadOnly: Bool? {
        get { _isReadOnly }
        set { _isReadOnly = newValue }
    }

    /// Whether the file is hidden, and `nil` if not available on the current platform
    ///
    /// It tells about the attribute only, and not about a name that starts with a dot.
    ///
    /// Supported on Darwin, FreeBSD and Windows
    @inlinable
    public var isHidden: Bool? {
        get { _isHidden }
        set { _isHidden = newValue }
    }

    /// Whether the file is immutable, and `nil` if not available on the current platform
    /// 
    /// Supported on BSD, Darwin and Linux
    @inlinable
    public var isImmutable: Bool? {
        get { _isImmutable }
        set { _isImmutable = newValue }
    }

    /// Whether the file is compressed, and `nil` if not available on the current platform
    /// 
    /// Supported on Darwin, Linux and Windows
    @inlinable 
    public var isCompressed: Bool? {
        _isCompressed
    }

    /// Whether the file is append-only, and `nil` if not available on the current platform
    /// 
    /// Supported on BSD, Darwin and Linux
    @inlinable 
    public var isAppendOnly: Bool? {
        get { _isAppendOnly }
        set { _isAppendOnly = newValue }
    }

    /// Whether the file is encrypted, and `nil` if not available on the current platform
    /// 
    /// Supported on Linux and Windows
    @inlinable 
    public var isEncrypted: Bool? {
        _isEncrypted
    }


    @inlinable public static var all: Self { _all }

}



extension PlatformFileAttributes {

    @inlinable
    public init() {
        self.init(unsafeRawValue: 0)
    }

    @inlinable
    public func contains(_ member: Self) -> Bool {
        rawValue & member.rawValue == member.rawValue
    }

    @inlinable
    public func union(_ other: Self) -> Self {
        .init(unsafeRawValue: rawValue | other.rawValue)
    }

    @inlinable
    public func intersection(_ other: Self) -> Self {
        .init(unsafeRawValue: rawValue & other.rawValue)
    }

    @inlinable
    public func symmetricDifference(_ other: Self) -> Self {
        .init(unsafeRawValue: rawValue ^ other.rawValue)
    }

    @inlinable
    public mutating func formUnion(_ other: Self) {
        self = union(other)
    }

    @inlinable
    public mutating func formIntersection(_ other: Self) {
        self = intersection(other)
    }

    @inlinable
    public mutating func formSymmetricDifference(_ other: Self) {
        self = symmetricDifference(other)
    }

    @inlinable
    @discardableResult
    public mutating func insert(_ newMember: Self) -> (inserted: Bool, memberAfterInsert: Self) {
        let inserted = !contains(newMember)
        formUnion(newMember)
        return (inserted, newMember)
    }

    @inlinable
    @discardableResult
    public mutating func remove(_ member: Self) -> Self? {
        let removed = intersection(member)
        subtract(member)
        return removed.isEmpty ? nil : removed
    }

    @inlinable
    @discardableResult
    public mutating func update(with newMember: Self) -> Self? {
        let replaced = intersection(newMember)
        formUnion(newMember)
        return replaced.isEmpty ? nil : replaced
    }

}



extension PlatformFileAttributes: CustomStringConvertible {

    @inlinable
    public var description: String {
        let componentString = Self._allWithNameAsArray?
            .compactMap { (attr, name) in
                self.contains(attr) ? name.description : nil
            }
            .joined(separator: ", ")
        if let componentString {
            return "0x\(String(rawValue, radix: 16)) [\(componentString)]"
        } else {
            return "0x\(String(rawValue, radix: 16))"
        }
    }
    
}
