/// Options for enumerating the entries of a directory
public struct DirectoryEnumerationOptions: OptionSet, Sendable {
    public let rawValue: Int32
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
    /// Whether to include the `.` and `..` entries in the enumeration results
    public static var includeDotEntries: DirectoryEnumerationOptions { .init(rawValue: 1 << 0) }
    // TODO: Add more options if needed
}
