import FileSystemCore



extension UnsafeSystemHandle.OpenOptions.Creation {

    /// Creates the option for a ``FileHandleOpenOptions/Writing/Creation`` value.
    ///
    /// - Parameters:
    ///   - createFile: Whether the open creates a file.
    ///   - truncate: Whether the open truncates an existing file. It is ignored for
    ///     ``FileHandleOpenOptions/Writing/Creation/assertMissing``.
    public init(_ createFile: FileHandleOpenOptions.Writing.Creation, truncate: Bool = false) {
        self = switch createFile {
            case .never:            .never(truncate: truncate)
            case .createIfMissing:  .createIfMissing(truncate: truncate)
            case .assertMissing:    .assertMissing
        }
    }

}
