import SystemPackage
import FileSystemCore



extension FileSystem {

    public func createDirectory(at path: FilePath, withIntermediateDirectories: Bool = false, permissions: FilePermissions? = nil) throws(PlatformError) {
        try createDirectory(at: path, withIntermediateDirectories: withIntermediateDirectories) { path throws(LowLevelError) in
            try InternalFS.mkdir(at: path, permissions: permissions)
        }
    }


    #if canImport(WinSDK)
    public func createDirectory(at path: FilePath, withIntermediateDirectories: Bool = false, permissions: WindowsRawSecurityDescriptor.View) throws(PlatformError) {
        try createDirectory(at: path, withIntermediateDirectories: withIntermediateDirectories) { path throws(LowLevelError) in
            try InternalFS.mkdir(at: path, permissions: permissions)
        }
    }
    #endif

}



extension FileSystem {

    /// Creates the directory at `path` with `createLeaf`, and the missing intermediate directories, if they are asked
    /// for, with the default permissions.
    private func createDirectory(
        at path: FilePath,
        withIntermediateDirectories: Bool,
        createLeaf: (FilePath) throws(LowLevelError) -> Void
    ) throws(PlatformError) {

        if !withIntermediateDirectories {
            try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
                try createLeaf(path)
            }
            return
        }

        var path = path
        var components = [] as [FilePath.Component]

        // A trailing `.` names the directory before it, which is then the leaf
        while path.lastComponent?.kind == .currentDirectory { path.removeLastComponent() }

        try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in

            loop: while let component = path.lastComponent {
                switch try isDirectory(at: path) {
                    case true: break loop
                    case false: throw .init(kind: .alreadyExists)
                    case .none:
                        path.removeLastComponent()
                        components.append(component)
                }
            }

            while let component = components.popLast() {
                path.append(component)
                do throws(LowLevelError) {
                    if components.isEmpty {
                        try createLeaf(path)
                    } else {
                        try InternalFS.mkdir(at: path, permissions: nil)
                    }
                } catch let error where error.kind == .alreadyExists {
                    // Another call can have created the directory since the check above. `.` and `..` also exist as
                    // soon as the directory before them does.
                    guard try isDirectory(at: path) == true else { throw error }
                }
            }

        }

    }


    /// Whether the item at `path` is a directory or a link that leads to one, or `nil` if there is no item or it is a
    /// dangling link.
    private func isDirectory(at path: FilePath) throws(LowLevelError) -> Bool? {
        do throws(LowLevelError) {
            #if canImport(WinSDK)
            // Only a link is followed. Following may open the item, which fails if the item denies access, or if no
            // filter handles its reparse tag, e.g. that of a socket
            let type = try InternalFS.type(ofItemAt: path)
            guard type.isNameSurrogate else { return type == .directory }
            #endif
            return try InternalFS.getInfo(forItemAt: path, followSymlink: true).type == .directory
        } catch let error where error.kind == .notFound {
            return nil
        }
    }

}
