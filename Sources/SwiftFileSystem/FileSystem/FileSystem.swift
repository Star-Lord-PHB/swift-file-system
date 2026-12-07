import SystemPackage
import FileSystemCore


/// Path-based file system APIs
public struct FileSystem: FileSystemProtocol {

    public init() {}

}



extension FileSystem {

    public func itemExists(at path: FilePath, followSymlink: Bool = true) -> Bool {

        #if canImport(WinSDK)

        if followSymlink {
            return (try? UnsafeSystemHandle.open(
                at: path, 
                openOptions: .init(access: .none, followSymlink: true, platformOpenFlagsDiff: .inserted(.windows.backupSemantics))
            )) != nil
        } else {
            return (try? InternalFS.getAttributes(forItemAt: path, followSymlink: followSymlink)) != nil
        }

        #else
        
        if followSymlink {
            return (try? InternalFS.ustat(path)) != nil
        } else {
            return (try? InternalFS.ulstat(path)) != nil
        }

        #endif 

    }


    public func createFile(at path: FilePath, replaceExisting: Bool = false, permissions: FilePermissions? = nil, contents: ByteBuffer? = nil) throws(PlatformError) {

        let handle = try catchLowLevelError(operation: .createFile(path)) { () throws(LowLevelError) in 
            try UnsafeSystemHandle.open(
                at: path, 
                openOptions: .init(access: .writeOnly, creation: replaceExisting ? .createIfMissing : .assertMissing, truncate: replaceExisting),
                creationPermissions: permissions
            )
        } kindConversion: { error in 
            switch error.systemCode {
                #if canImport(WinSDK)
                case .accessDenied: .windows.permissionDeniedOrIsADirectory
                #endif
                default: error.kind
            }
        }

        do {
            if let contents {
                try contents.withUnsafeBytes { (ptr) throws(LowLevelError) in 
                    _ = try handle.write(contentsOf: ptr)
                }
            }
            try handle.close()
        } catch {
            throw .init(lowLevelError: error, operation: .createFile(path))
        }

    }


    public func createDirectory(at path: FilePath, withIntermediateDirectories: Bool = false, permissions: FilePermissions? = nil) throws(PlatformError) {

        if !withIntermediateDirectories {
            try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
                try InternalFS.mkdir(at: path, permissions: permissions)
            }
            return
        }

        var path = path
        var components = [] as [FilePath.Component]

        try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
            loop: while let component = path.lastComponent {
                switch try isNonSymlinkDirectory(at: path) {
                    case true: break loop
                    case false: throw .init(kind: .alreadyExists)
                    case .none:
                        path.removeLastComponent()
                        components.append(component)
                }
            }
        }

        guard !components.isEmpty else { return }

        try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
            for component in components.suffix(from: 1).reversed() {
                path.append(component)
                try InternalFS.mkdir(at: path, permissions: nil)
            }
            // permission will only be applied to the leaf directory
            path.append(components.first!)
            try InternalFS.mkdir(at: path, permissions: permissions)
        }

    }


    #if canImport(WinSDK)

    public func createFile(at path: FilePath, replaceExisting: Bool = false, permissions: WindowsRawSecurityDescriptor.View, contents: ByteBuffer? = nil) throws(PlatformError) {

        let handle = try catchLowLevelError(operation: .createFile(path)) { () throws(LowLevelError) in 
            try UnsafeSystemHandle.open(
                at: path, 
                openOptions: .init(access: .writeOnly, creation: replaceExisting ? .createIfMissing : .assertMissing, truncate: replaceExisting),
                creationPermissions: permissions
            )
        } kindConversion: { error in 
            switch error.systemCode {
                case .accessDenied: .windows.permissionDeniedOrIsADirectory
                default: error.kind
            }
        }

        do {
            if let contents {
                try contents.withUnsafeBytes { (ptr) throws(LowLevelError) in 
                    _ = try handle.write(contentsOf: ptr)
                }
            }
            try handle.close()
        } catch {
            throw .init(lowLevelError: error, operation: .createFile(path))
        }

    }

    public func createDirectory(at path: FilePath, withIntermediateDirectories: Bool = false, permissions: WindowsRawSecurityDescriptor.View) throws(PlatformError) {

        if !withIntermediateDirectories {
            try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
                try InternalFS.mkdir(at: path, permissions: permissions)
            }
            return
        }

        var path = path
        var components = [] as [FilePath.Component]

        try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
            loop: while let component = path.lastComponent {
                switch try isNonSymlinkDirectory(at: path) {
                    case true: break loop
                    case false: throw .init(kind: .alreadyExists)
                    case .none:
                        path.removeLastComponent()
                        components.append(component)
                }
            }
        }

        guard !components.isEmpty else { return }

        try catchLowLevelError(operation: .createDirectory(path)) { () throws(LowLevelError) in
            for component in components.suffix(from: 1).reversed() {
                path.append(component)
                try InternalFS.mkdir(at: path, permissions: nil)
            }
            // permission will only be applied to the leaf directory
            path.append(components.first!)
            try InternalFS.mkdir(at: path, permissions: permissions)
        }

    }

    #endif


    // Unlike copyItem, moveItem never merges directories and has no option to follow a source symlink
    public func moveItem(
        at srcPath: FilePath, 
        to dstPath: FilePath, 
        onExistingTarget targetExistOption: FileOperationOptions.CopyTargetExistOption = .overwrite
    ) throws(PlatformError) {
        do {
            try InternalFS.rename(itemAt: srcPath, to: dstPath, replace: targetExistOption == .overwrite)
        } catch let error where error.kind == .alreadyExists && targetExistOption == .skip {
            return 
        } catch {
            throw PlatformError(
                lowLevelError: error, 
                operation: .move(srcPath: srcPath, dstPath: dstPath)
            )
        } 
    }


    public func contentsOfDirectory(at path: FilePath, options: FileOperationOptions.DirectoryTraversalOption = []) throws(PlatformError) -> [DirectoryEntry] {
        try DirectoryHandle(forDirAt: path).entries(options: options)
    }


    public func createSymlink(at path: FilePath, pointingTo destPath: FilePath) throws(PlatformError) {
        try catchLowLevelError(operation: .createSymlink(linkPath: path, dstPath: destPath)) { () throws(LowLevelError) in
            try InternalFS.symlink(dstPath: destPath, linkPath: path)
        }
    }


    public func createHardLink(at path: FilePath, for existingPath: FilePath) throws(PlatformError) {
        try catchLowLevelError(operation: .createHardLink(linkPath: path, existingPath: existingPath)) { () throws(LowLevelError) in
            try InternalFS.link(existingPath: existingPath, newPath: path)
        }
    }


    public func destinationOfSymlink(at path: FilePath, recursive: Bool = true) throws(PlatformError) -> FilePath {
        if recursive {
            try catchLowLevelError(operation: .recursiveResolveSymlink(path)) { () throws(LowLevelError) in
                try InternalFS.realpath(of: path)
            }
        } else {
            try catchLowLevelError(operation: .readSymlink(path)) { () throws(LowLevelError) in
                try InternalFS.readlink(fromSymlinkAt: path)
            }
        }
    }

}



extension FileSystem {

    func isNonSymlinkDirectory(at path: FilePath) throws(LowLevelError) -> Bool? {
        #if canImport(WinSDK)
        do throws(LowLevelError) {
            let attributes = try InternalFS.getAttributes(forItemAt: path, followSymlink: false)
            return attributes.contains(.windows.isDirectory) && !attributes.contains(.windows.isReparsePoint)
        } catch let error where error.kind == .notFound {
            return nil
        }
        #else
        do throws(LowLevelError) {
            return try FileKind(mode: InternalFS.ulstat(path).st_mode) == .directory
        } catch let error where error.kind == .notFound {
            return nil
        }
        #endif
    }

}
