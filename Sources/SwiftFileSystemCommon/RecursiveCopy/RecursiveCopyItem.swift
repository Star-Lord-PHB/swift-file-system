import SystemPackage
import FileSystemCore


/// An item encountered during a recursive copy, passed to the `onItem` callback
///
/// The copy invokes `onItem` once for each item it encounters, starting with the root item and then each entry
/// inside copied directories. For entries inside a directory, it runs before reading the item's full metadata or
/// opening it.
///
/// - Seealso: ``RecursiveCopyItemAction``
/// - Seealso: [Filtering and Stopping Early](<doc:RecursiveCopy#Filtering-and-Stopping-Early>)
public struct RecursiveCopyItem: Sendable, Equatable, Hashable {

    /// The path of the item, relative to the source and destination paths of the copy
    ///
    /// It is empty for the root item.
    public let relativePath: FilePath

    /// The type of the item
    ///
    /// For the root item, this is the type of the item at the source path, after resolving it when
    /// `followSrcRootSymlink` is `true`. For an entry inside a directory, this comes from directory enumeration.
    public let type: FileKind

    /// Whether this item is the root item of the copy
    ///
    /// It is `true` when ``relativePath`` is empty.
    public var isRoot: Bool { relativePath.isEmpty }

    /// The last path component of the item, or `nil` for the root item
    public var name: FilePath.Component? { relativePath.lastComponent }

    /// Creates a description of an item encountered during a recursive copy
    /// - Parameters:
    ///   - relativePath: The path of the item, relative to the source and destination paths of the copy. Must be
    ///     relative.
    ///   - type: The type of the item.
    public init(relativePath: FilePath, type: FileKind) {
        precondition(relativePath.isRelative, "relativePath should be relative")
        self.relativePath = relativePath
        self.type = type
    }

}


/// The action a recursive copy takes for an item, returned by the `onItem` callback
///
/// - Seealso: ``RecursiveCopyItem``
/// - Seealso: [Filtering and Stopping Early](<doc:RecursiveCopy#Filtering-and-Stopping-Early>)
public enum RecursiveCopyItemAction: Sendable, Equatable, Hashable {

    /// Copies the item as usual
    case copy

    /// Leaves the item out without reporting an error
    ///
    /// For a directory, the copy does not create or enter it, and none of its entries are visited or copied. For the
    /// root item, the copy ends immediately without touching the destination.
    case skip

    /// Stops the copy early without reporting an error
    ///
    /// The current item is not copied. Items already copied stay, in-progress directories get their permissions
    /// restored or written best effort, and read source items have their access times set back when
    /// ``CopyItemOptions/preserveSrcAccessTime`` is `true`. The copy is not marked as cancelled, and errors collected
    /// before this point are still reported by the error strategy.
    case abort

}
