/// What an operation does when an item is already at its destination
///
/// A copy applies it to its destination path and to each item inside a copied directory. A copy does not merge
/// into an existing directory that is the source of the copy.
///
/// - Seealso: [Existing Destination Items](<doc:RecursiveCopy#Existing-Destination-Items>)
/// - Seealso: [Copying a Directory into Itself](<doc:RecursiveCopy#Copying-a-Directory-into-Itself>)
public enum ExistingTargetOption: Sendable, Equatable, Hashable {
    /// Keeps the existing item and fails with ``PlatformErrorKind/alreadyExists``
    ///
    /// A copy reports this with ``RecursiveCopyResult/ItemOperation/copyContents``. A directory then does not
    /// merge into the existing one, so nothing below it is copied.
    case error
    /// Replaces the existing item
    ///
    /// A copy merges a directory into an existing directory instead. A move replaces an existing directory only
    /// when it is empty. A directory and an item of another kind never replace each other.
    case overwrite
    /// Keeps the existing item without an error
    ///
    /// A copy still merges a directory into an existing directory.
    case skip
}
