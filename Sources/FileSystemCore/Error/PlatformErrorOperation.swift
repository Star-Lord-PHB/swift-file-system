import SystemPackage



extension PlatformError {

    /// Context describing the operation that failed and produced a ``PlatformError``.
    ///
    /// An operation consists of a static ``Name`` and an ordered list of structured ``Field`` values
    /// (such as paths or attribute names) for logging, diagnostics, and occasional programmatic inspection.
    ///
    /// Modules and third-party callers can define additional operations by extending ``Name``,
    /// ``FieldLabel``, and ``PlatformError/Operation``.
    public struct Operation: Sendable, Equatable, Hashable, CustomStringConvertible {

        // Stored indirectly so `PlatformError` stays compact (with `cause` kept inline) on the success path.
        private final class Storage: Sendable {
            let name: Name
            let fields: [Field]

            init(name: Name, fields: [Field]) {
                self.name = name
                self.fields = fields
            }
        }

        private let storage: Storage

        /// The name of the operation that failed.
        public var name: Name { storage.name }

        /// The structured context fields associated with the operation, in display order.
        public var fields: [Field] { storage.fields }

        /// Creates an operation with the given name and structured context fields.
        /// - Parameters:
        ///   - name: The name identifying the operation.
        ///   - fields: Ordered context fields describing the operation's inputs or target.
        public init(name: Name, fields: [Field] = []) {
            self.storage = Storage(name: name, fields: fields)
        }

        /// Returns the value of the first field matching `label`, or `nil` if no such field is present.
        public subscript(_ label: FieldLabel) -> FieldValue? {
            storage.fields.first(where: { $0.label == label })?.value
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            if lhs.storage === rhs.storage {
                return true
            }
            return lhs.storage.name == rhs.storage.name && lhs.storage.fields == rhs.storage.fields
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(storage.name)
            hasher.combine(storage.fields)
        }

        public var description: String {
            let fields = storage.fields
            if fields.isEmpty {
                return "\(storage.name)"
            }
            if fields.count == 1, fields[0].label == .path {
                return "\(storage.name)(\(fields[0].value))"
            }
            let formattedFields = fields.map(\.description).joined(separator: ", ")
            return "\(storage.name)(\(formattedFields))"
        }

    }

}



extension PlatformError.Operation {

    /// Open static identifier naming a ``PlatformError/Operation``.
    public struct Name: Sendable, Equatable, Hashable, CustomStringConvertible, ExpressibleByStringLiteral {

        private let rawValue: StaticString

        /// Creates an operation name from a static string.
        public init(_ rawValue: StaticString) {
            self.rawValue = rawValue
        }

        public init(stringLiteral value: StaticString) {
            self.rawValue = value
        }

        public var description: String {
            String(describing: rawValue)
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            guard lhs.rawValue.utf8CodeUnitCount == rhs.rawValue.utf8CodeUnitCount else {
                return false
            }
            return lhs.rawValue.withUTF8Buffer { lhsBuffer in
                rhs.rawValue.withUTF8Buffer { rhsBuffer in
                    lhsBuffer.elementsEqual(rhsBuffer)
                }
            }
        }

        public func hash(into hasher: inout Hasher) {
            rawValue.withUTF8Buffer { buffer in
                hasher.combine(bytes: UnsafeRawBufferPointer(buffer))
            }
        }

    }


    /// Open static label identifying a field in a ``PlatformError/Operation``.
    public struct FieldLabel: Sendable, Equatable, Hashable, CustomStringConvertible, ExpressibleByStringLiteral {

        private let rawValue: StaticString

        /// Creates a field label from a static string.
        public init(_ rawValue: StaticString) {
            self.rawValue = rawValue
        }

        public init(stringLiteral value: StaticString) {
            self.rawValue = value
        }

        public var description: String {
            String(describing: rawValue)
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            guard lhs.rawValue.utf8CodeUnitCount == rhs.rawValue.utf8CodeUnitCount else {
                return false
            }
            return lhs.rawValue.withUTF8Buffer { lhsBuffer in
                rhs.rawValue.withUTF8Buffer { rhsBuffer in
                    lhsBuffer.elementsEqual(rhsBuffer)
                }
            }
        }

        public func hash(into hasher: inout Hasher) {
            rawValue.withUTF8Buffer { buffer in
                hasher.combine(bytes: UnsafeRawBufferPointer(buffer))
            }
        }

    }


    /// A typed value stored in a ``Field`` of a ``PlatformError/Operation``.
    public enum FieldValue: Sendable, Equatable, Hashable, CustomStringConvertible {

        /// A file system path value.
        case path(FilePath)
        /// A text value.
        case string(String)
        /// A signed integer value.
        case int(Int64)
        /// An unsigned integer value.
        case uint(UInt64)
        /// A Boolean value.
        case bool(Bool)

        /// The underlying `FilePath` if this value is ``path(_:)``, otherwise `nil`.
        public var pathValue: FilePath? {
            if case .path(let value) = self { return value }
            return nil
        }

        /// The underlying `String` if this value is ``string(_:)``, otherwise `nil`.
        public var stringValue: String? {
            if case .string(let value) = self { return value }
            return nil
        }

        /// The underlying `Int64` if this value is ``int(_:)``, otherwise `nil`.
        public var intValue: Int64? {
            if case .int(let value) = self { return value }
            return nil
        }

        /// The underlying `UInt64` if this value is ``uint(_:)``, otherwise `nil`.
        public var uintValue: UInt64? {
            if case .uint(let value) = self { return value }
            return nil
        }

        /// The underlying `Bool` if this value is ``bool(_:)``, otherwise `nil`.
        public var boolValue: Bool? {
            if case .bool(let value) = self { return value }
            return nil
        }

        public var description: String {
            switch self {
                case .path(let value): value.description
                case .string(let value): value
                case .int(let value): value.description
                case .uint(let value): value.description
                case .bool(let value): value.description
            }
        }

    }


    /// A labeled, typed context entry attached to a ``PlatformError/Operation``.
    public struct Field: Sendable, Equatable, Hashable, CustomStringConvertible {

        /// The label describing the role of this field.
        public let label: FieldLabel

        /// The typed value of this field.
        public let value: FieldValue

        /// Creates a field with the given label and value.
        public init(_ label: FieldLabel, _ value: FieldValue) {
            self.label = label
            self.value = value
        }

        public var description: String {
            "\(label): \(value)"
        }

    }

}



extension PlatformError.Operation.FieldLabel {

    /// Label for the primary target path of a path-based operation.
    public static var path: Self { "path" }

}
