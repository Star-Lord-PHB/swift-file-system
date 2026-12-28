import SystemPackage
import FileSystemCore



/// A protocol for general file handles.
public protocol FileHandleProtocol: ~Copyable, ~Escapable {

    /// The path to the item where this handle is opened.
    var path: FilePath { get }

}



/// A protocol for file handles that can provide an ``UnsafeSystemHandle`` and associated opening context.
public protocol SystemHandleSupportedFileHandleProtocol: ~Copyable, ~Escapable {

    /// Gets an unowned view to the underlying ``UnsafeSystemHandle`` and associated opening context.
    var unsafeHandleContext: UnsafeHandleContext.View {
        @_lifetime(borrow self) get 
    }

}



extension SystemHandleSupportedFileHandleProtocol where Self: ~Copyable & ~Escapable {

    /// Access the underlying ``UnsafeSystemHandle`` in a closure.
    /// 
    /// - Parameter body: A closure for accessing the underlying ``UnsafeSystemHandle``.
    /// 
    /// - Warning: Do not return or store the ``UnsafeSystemHandle`` outside of the closure.
    public func withUnsafeSystemHandle<R: ~Copyable, E: Error>(
        _ body: (borrowing UnsafeSystemHandle) throws(E) -> R
    ) throws(E) -> R {
        try unsafeHandleContext.withUnsafeSystemHandle(body)
    }

}



extension FileHandleProtocol where Self: ~Copyable & ~Escapable, Self: SystemHandleSupportedFileHandleProtocol {

    func withUnsafeSystemHandle<R: ~Copyable>(
        operation: PlatformError.Operation,
        _ body: (borrowing UnsafeSystemHandle) throws(LowLevelError) -> R
    ) throws(PlatformError) -> R {
        try catchLowLevelError(operation: operation) { () throws(LowLevelError) in
            try withUnsafeSystemHandle(body)
        }
    }


    func withUnsafeSystemHandleForMetadata<R: ~Copyable>(
        requiringWindowsAccess access: WindowsAccessMask,
        operation: PlatformError.Operation,
        _ body: (borrowing UnsafeSystemHandle) throws(LowLevelError) -> R
    ) throws(PlatformError) -> R {
        try catchLowLevelError(operation: operation) { () throws(LowLevelError) in
            #if canImport(WinSDK)
            try unsafeHandleContext.withUnsafeSystemHandle(requiringAccess: access, body)
            #else
            try unsafeHandleContext.withUnsafeSystemHandle(body)
            #endif
        }
    }


    /// Gets the metadata of the item referred by this handle.
    public func info() throws(PlatformError) -> FileInfo {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readAttributes,
            operation: .fetchFileInfo(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.info()
        }
    }


    /// Gets the type of the item referred by this handle.
    public func type() throws(PlatformError) -> FileKind {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readAttributes,
            operation: .fetchFileKind(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.type()
        }
    }


    /// Gets the file times of the item referred by this handle.
    /// 
    /// - Last access time
    /// - Last modification time
    /// - Status change time
    /// - Creation time (if supported by the platform)
    public func times() throws(PlatformError) -> FileTimes {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readAttributes,
            operation: .fetchTimes(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.times()
        }
    }


    /// Updates the file times of the item referred by this handle.
    /// - Parameters:
    ///   - access: The new last access time, or `nil` to leave unchanged.
    ///   - modification: The new last modification time, or `nil` to leave unchanged
    ///   - creation: The new creation time, or `nil` to leave unchanged.
    /// 
    /// > Attention: 
    /// > The behavior of this method varies across platforms:
    /// > * On Linux, setting the creation time is not supported and will be ignored.
    /// > * On Darwin and BSD, the new creation time cannot be later than the modification time.
    public func setTimes(
        access: FileTimeSpec? = nil, 
        modification: FileTimeSpec? = nil,
        creation: FileTimeSpec? = nil
    ) throws(PlatformError) {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .writeAttributes,
            operation: .setTimes(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.setTimes(access: access, modification: modification, creation: creation)
        }
    }


    /// Gets the file attributes of the item referred by this handle.
    public func attributes() throws(PlatformError) -> PlatformFileAttributes {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readAttributes,
            operation: .fetchAttributes(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.attributes()
        }
    }


    /// Updates the file attributes of the item referred by this handle.
    /// - Parameter attributes: The new file attributes to set.
    public func setAttributes(_ attributes: PlatformFileAttributes) throws(PlatformError) {
        #if os(Linux) || os(Android)
        try withUnsafeSystemHandle(operation: .setAttributes(openedPath: path)) { (handle) throws(LowLevelError) in
            let flags = try handle.inodeFlags().replacingFlags(mappedFrom: attributes)
            try handle.setInodeFlags(flags)
        }
        #else
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .writeAttributes,
            operation: .setAttributes(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.setAttributes(attributes)
        }
        #endif
    }


    #if os(Linux) || os(Android)
    /// Gets the inode flags of the item referred by this handle.
    public func inodeFlags() throws(PlatformError) -> LinuxInodeFlags {
        try withUnsafeSystemHandle(operation: .fetchInodeFlags(openedPath: path)) { (handle) throws(LowLevelError) in
            try handle.inodeFlags()
        }
    }


    /// Updates the inode flags of the item referred by this handle.
    /// - Parameter flags: The new inode flags to set.
    public func setInodeFlags(_ flags: LinuxInodeFlags) throws(PlatformError) {
        try withUnsafeSystemHandle(operation: .setInodeFlags(openedPath: path)) { (handle) throws(LowLevelError) in
            try handle.setInodeFlags(flags)
        }
    }
    #endif


    #if canImport(WinSDK)
    /// Gets the Windows security descriptor of the item referred by this handle.
    /// - Parameter members: The members of the security descriptor to retrieve. 
    ///                      Defaults to all members except the audit entries.
    public func securityInfo(
        querying members: WindowsSecurityInfoMembers = .allExceptAuditEntries
    ) throws(PlatformError) -> WindowsRawSecurityDescriptor {
        let flags = members.securityInfoFlags
        return try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: flags.accessRequiredToQuery,
            operation: .fetchSecurityInfo(openedPath: path, members: members)
        ) { (handle) throws(LowLevelError) in
            try handle.securityInfo(flags)
        }
    }


    /// Updates the Windows security descriptor of the item referred by this handle.
    /// - Parameter request: Which members of the security descriptor to update and how.
    /// 
    /// - Seealso: ``WindowsSecurityInfoUpdateRequest``
    public func setSecurityInfo(_ request: WindowsSecurityInfoUpdateRequest) throws(PlatformError) {
        try request.withSetSecurityInfoArguments { (flags, dacl, sacl, owner, group) throws(PlatformError) in
            guard !flags.isEmpty else { return }
            try withUnsafeSystemHandleForMetadata(
                requiringWindowsAccess: flags.accessRequiredBySetSecurityInfo,
                operation: .setSecurityInfo(openedPath: path)
            ) { (handle) throws(LowLevelError) in
                try handle.setSecurityInfo(flags, dacl: dacl, sacl: sacl, owner: owner, group: group)
            }
        }
    }
    #else
    /// Gets the POSIX permissions of the item referred by this handle.
    public func posixPermissions() throws(PlatformError) -> FilePermissions {
        try withUnsafeSystemHandle(operation: .fetchPosixPermissions(openedPath: path)) { (handle) throws(LowLevelError) in
            try handle.posixPermissions()
        }
    }
    
    /// Updates the POSIX permissions of the item referred by this handle.
    /// - Parameter permissions: The new POSIX permissions to set.
    public func setPosixPermissions(_ permissions: FilePermissions) throws(PlatformError) {
        try withUnsafeSystemHandle(operation: .setPosixPermissions(openedPath: path)) { (handle) throws(LowLevelError) in
            try handle.setPosixPermissions(permissions)
        }
    }
    #endif
    
    
    /// Gets the owner and group of the item referred by this handle.
    public func owner() throws(PlatformError) -> (owner: PlatformIdentity, group: PlatformIdentity) {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readControl,
            operation: .fetchOwner(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.owner()
        }
    }


    /// Updates the owner and group of the item referred by this handle.
    /// - Parameters:
    ///   - owner: The new owner to set, or `nil` to leave unchanged.
    ///   - group: The new group to set, or `nil` to leave unchanged.
    public func setOwner(owner: PlatformIdentity?, group: PlatformIdentity?) throws(PlatformError) {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .writeOwner,
            operation: .setOwner(openedPath: path)
        ) { (handle) throws(LowLevelError) in
            try handle.fchown(owner: owner, group: group)
        }
    }

}



/// A protocol for file handles that support seeking the file pointer.
public protocol SeekableFileHandleProtocol: ~Copyable, ~Escapable, FileHandleProtocol {

    /// Moves the file pointer to the position `offset` bytes from `origin`.
    /// - Parameters:
    ///   - offset: The signed distance in bytes from `origin` to the new position. When `origin` is `.beginning`, it
    ///     is the new position itself.
    ///   - origin: The position that `offset` is measured from.
    /// - Returns: The new position of the file pointer, relative to the beginning of the file.
    @discardableResult
    func seek(to offset: Int64, relativeTo origin: SeekOrigin) throws(PlatformError) -> Int64

    /// Gets the current position of the file pointer, relative to the beginning of the file.
    var currentOffset: Int64 { get throws(PlatformError) }

}



extension SeekableFileHandleProtocol where Self: ~Copyable & ~Escapable & SystemHandleSupportedFileHandleProtocol {

    @discardableResult
    public func seek(to offset: Int64, relativeTo origin: SeekOrigin) throws(PlatformError) -> Int64 {
        return try withUnsafeSystemHandle(operation: .seekHandle(openedPath: path, offset: offset, origin: origin)) { (handle) throws(LowLevelError) in
            try handle.seek(offset: offset, whence: origin.platformSeekWhence)
        }
    }


    public var currentOffset: Int64 {
        get throws(PlatformError) {
            try withUnsafeSystemHandle(operation: .readHandleOffset(openedPath: path)) { (handle) throws(LowLevelError) in
                try handle.tell()
            }
        }
    }

}
