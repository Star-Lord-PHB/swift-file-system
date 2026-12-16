import FileSystemCore



extension DirectoryEntry {

    /// The entry with the general type only. On Windows a listed link has the details of its reparse point in its type,
    /// which the entries a test expects leave out.
    var withoutTypeDetails: Self {
        .init(path: path, type: type.generalType)!
    }

}
