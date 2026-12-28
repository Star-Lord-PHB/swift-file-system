import SystemPackage
import FileSystemCore


extension FileSystem {
    
    public func canAccess(
        itemAt path: FilePath,
        for accessMode: AccessCheckMode = [.read, .write],
        followSymlink: Bool = true
    ) throws(PlatformError) -> Bool {
        try catchLowLevelError(operation: .checkAccess(path, accessMode: accessMode, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.canAccess(itemAt: path, for: accessMode, followSymlink: followSymlink)
        }
    }
    
    
    #if canImport(WinSDK)
    
    public func securityInfo(
        ofItemAt path: FilePath,
        querying members: WindowsSecurityInfoMembers = .allExceptAuditEntries,
        followSymlink: Bool = true
    ) throws(PlatformError) -> WindowsRawSecurityDescriptor {
        return try catchLowLevelError(operation: .fetchSecurityInfo(path, members: members, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.getSecurityInfo(forItemAt: path, flags: members.securityInfoFlags, followSymlink: followSymlink)
        }
    }
    
    
    public func setSecurityInfo(
        forItemAt path: FilePath,
        with request: WindowsSecurityInfoUpdateRequest,
        followSymlink: Bool = true
    ) throws(PlatformError) {
        try catchLowLevelError(operation: .setSecurityInfo(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try request.withSetSecurityInfoArguments { (flags, dacl, sacl, owner, group) throws(LowLevelError) in
                try InternalFS.setSecurityInfo(
                    forItemAt: path,
                    flags: flags,
                    dacl: dacl,
                    sacl: sacl,
                    owner: owner,
                    group: group,
                    followSymlink: followSymlink
                )
            }
        }
    }
    
    #else
    
    public func posixPermissions(ofItemAt path: FilePath, followSymlink: Bool = true) throws(PlatformError) -> FilePermissions {
        try catchLowLevelError(operation: .fetchPosixPermissions(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.getPosixPermissions(forItemAt: path, followSymlink: followSymlink)
        }
    }
    
    
    public func setPosixPermissions(forItemAt path: FilePath, permissions: FilePermissions, followSymlink: Bool = true) throws(PlatformError) {
        try catchLowLevelError(operation: .setPosixPermissions(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.setPosixPermissions(forItemAt: path, permissions: permissions, followSymlink: followSymlink)
        }
    }
    
    #endif
    
    
    public func owner(
        ofItemAt path: FilePath,
        followSymlink: Bool = true
    ) throws(PlatformError) -> (owner: PlatformIdentity, group: PlatformIdentity) {
        try catchLowLevelError(operation: .fetchOwner(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.getOwner(forItemAt: path, followSymlink: followSymlink)
        }
    }
    
    
    public func setOwner(forItemAt path: FilePath, owner: PlatformIdentity?, group: PlatformIdentity?, followSymlink: Bool = true) throws(PlatformError) {
        try catchLowLevelError(operation: .setOwner(path, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try InternalFS.chown(forItemAt: path, owner: owner, group: group, followSymlink: followSymlink)
        }
    }
    
}
