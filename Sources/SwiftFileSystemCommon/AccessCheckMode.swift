/// The access to check for an item, such as reading or writing
public struct AccessCheckMode: OptionSet, Sendable {
    public let rawValue: Int8
    public init(rawValue: Int8) {
        self.rawValue = rawValue
    }
    /// Access mode for reading
    public static var read: AccessCheckMode { .init(rawValue: 1 << 0) }
    /// Access mode for writing
    public static var write: AccessCheckMode { .init(rawValue: 1 << 1) }
    /// Access mode for executing
    public static var execute: AccessCheckMode { .init(rawValue: 1 << 2) }
}
