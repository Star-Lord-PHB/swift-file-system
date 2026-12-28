import SystemPackage
import FileSystemCore


extension FileSystem {

    public func info(ofItemAt path: FilePath, followSymlink: Bool = true) throws(PlatformError) -> FileInfo {
        return try .init(forItemAt: path, followSymlink: followSymlink)
    }


    public func setTimes(
        forItemAt path: FilePath, 
        access: FileTimeSpec? = nil, 
        modification: FileTimeSpec? = nil, 
        creation: FileTimeSpec? = nil,
        followSymlink: Bool = true
    ) throws(PlatformError) {
        try catchLowLevelError(operation: .setTimes(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.setTimes(
                forItemAt: path, 
                access: access, 
                modification: modification,
                creation: creation,
                followSymlink: followSymlink
            )
        }
    }


    public func setAttributes(forItemAt path: FilePath, attributes: PlatformFileAttributes, followSymlink: Bool = true) throws(PlatformError) {

        try catchLowLevelError(operation: .setAttributes(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            #if os(Linux) || os(Android)
            try InternalFS.setInodeFlags(forItemAt: path, mappedFrom: attributes, followSymlink: followSymlink)
            #else
            try InternalFS.setAttributes(forItemAt: path, attributes: attributes, followSymlink: followSymlink)
            #endif
        }

    }


    #if os(Linux) || os(Android)
    public func inodeFlags(ofItemAt path: FilePath, followSymlink: Bool = true) throws(PlatformError) -> LinuxInodeFlags {
        try catchLowLevelError(operation: .fetchInodeFlags(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.readInodeFlags(forItemAt: path, followSymlink: followSymlink)
        }
    }


    public func setInodeFlags(forItemAt path: FilePath, flags: LinuxInodeFlags, followSymlink: Bool = true) throws(PlatformError) {
        try catchLowLevelError(operation: .setInodeFlags(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.setInodeFlags(forItemAt: path, flags: flags, followSymlink: followSymlink)
        }
    }
    #endif

}
