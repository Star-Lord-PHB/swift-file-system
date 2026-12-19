import SwiftFileSystem



/// A protocol for file handles for directories.
public protocol AsyncDirectoryHandleProtocol: AsyncFileHandleProtocol, ~Copyable, ~Escapable {

    // MARK: TODO: Add entrySequence into protocol when non-copyable associated types in protocols are supported
    // associatedtype DirectoryEntryDirectSequenceType: DirectoryEntryDirectSequenceProtocol & ~Escapable & ~Copyable
    // 
    // @_lifetime(borrow self)
    // func entrySequence(options: DirectoryEnumerationOptions) -> DirectoryEntryDirectSequenceType

    /// Gets all the direct entries in the directory.
    /// 
    /// - Parameter options: The options for enumerating the entries.
    @concurrent
    func entries(options: DirectoryEnumerationOptions) async throws(PlatformError) -> [DirectoryEntry]

}
