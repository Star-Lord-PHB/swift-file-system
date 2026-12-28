//
//  AsyncFileHandleProtocol.swift
//  swift-file-system
//
//  Created by SerikaPHB  on 2026/8/29.
//

import SwiftFileSystem


/// A protocol for general file handles.
public protocol AsyncFileHandleProtocol: ~Copyable, ~Escapable {
    /// The path to the item where this handle is opened.
    var path: FilePath { get }
}



/// A protocol for file handles with operations executed on a specific ``AsyncFileSystemExecutor``.
public protocol ExecutorSupportedAsyncFileHandleProtocol: ~Copyable, ~Escapable {
    /// The executor on which the operations of this handle are executed.
    var executor: AsyncFileSystemExecutor { get }
}



/// A protocol for file handles that can provide an ``UnsafeSystemHandle`` and associated opening context.
public protocol SystemHandleSupportedAsyncFileHandleProtocol: ~Copyable, ~Escapable {

    /// Gets an unowned view to the underlying ``UnsafeSystemHandle`` and associated opening context.
    var unsafeHandleContext: UnsafeHandleContext.View {
        @_lifetime(borrow self) get
    }

}



extension SystemHandleSupportedAsyncFileHandleProtocol where Self: ~Copyable & ~Escapable {

    /// Access the underlying ``UnsafeSystemHandle`` in a closure.
    /// 
    /// - Parameter operation: A closure for accessing the underlying ``UnsafeSystemHandle``.
    /// 
    /// - Warning: Do not return or store the ``UnsafeSystemHandle`` outside of the closure.
    @concurrent
    public func withUnsafeSystemHandle<R: ~Copyable, E: Error>(
        _ operation: @concurrent (borrowing UnsafeSystemHandle) async throws(E) -> R
    ) async throws(E) -> R {
        try await unsafeHandleContext.withUnsafeSystemHandle(operation)
    }

}



/// A protocol for file handles that can provide an ``UnsafeSystemHandle`` with associated opening context 
/// and have its operations executed on a specific ``AsyncFileSystemExecutor``.
public protocol AutoSynthesisAsyncFileHandleProtocol
: ~Copyable, ~Escapable
, ExecutorSupportedAsyncFileHandleProtocol, SystemHandleSupportedAsyncFileHandleProtocol {}



extension AutoSynthesisAsyncFileHandleProtocol where Self: ~Copyable & ~Escapable {

    /// Access the unowned view to the underlying ``UnsafeSystemHandle`` and associated opening context in
    /// a closure executed on the handle's ``ExecutorSupportedAsyncFileHandleProtocol/executor``.
    /// 
    /// - Parameter operation: A closure executed on the executor for accessing the unowned view to the 
    ///                        underlying ``UnsafeSystemHandle`` with associated opening context.
    @concurrent
    public func withUnsafeHandleContextInExecutor<R: ~Copyable, E: Error>(
        _ operation: (UnsafeHandleContext.View) throws(E) -> R
    ) async -> AsyncFileSystemExecutor.Result<R, E> {
        await executor.runCancellable { () throws(E) in
            try operation(unsafeHandleContext)
        }
    }


    /// Access the underlying ``UnsafeSystemHandle`` in a closure executed on the handle's 
    /// ``ExecutorSupportedAsyncFileHandleProtocol/executor``.
    /// - Parameter operation: A closure executed on the executor for accessing the underlying 
    ///                        ``UnsafeSystemHandle``.
    /// 
    /// - Warning: Do not return or store the ``UnsafeSystemHandle`` outside of the closure.
    @concurrent
    public func withUnsafeSystemHandleInExecutor<R: ~Copyable, E: Error>(
        _ operation: (borrowing UnsafeSystemHandle) throws(E) -> R
    ) async -> AsyncFileSystemExecutor.Result<R, E> {
        // `executor` is in the capture list to keep `self` out of the closure: the optimizer of Swift 6.4 copies a
        // noncopyable value captured by nested closures and destroys the copies, closing the handle while it is in use.
        await self.withUnsafeSystemHandle { [executor] handle in
            await executor.runCancellable { () throws(E) in
                try operation(handle)
            }
        }
    }

}



extension AsyncFileHandleProtocol where Self: ~Copyable & ~Escapable & AutoSynthesisAsyncFileHandleProtocol {

    @concurrent
    func withSyncHandleAdapterInExecutor<R: ~Copyable, E: Error>(
        _ task: (borrowing SyncHandleAdapter) throws(E) -> R
    ) async -> AsyncFileSystemExecutor.Result<R, E> {
        let adapter = SyncHandleAdapter(unsafeHandleContext: unsafeHandleContext, path: path)
        return await executor.runCancellable { () throws(E) in
            try task(adapter)
        }
    }


    /// Gets the metadata of the item referred by this handle.
    @concurrent
    public func info() async throws(PlatformError) -> FileInfo {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.info()
        }
        .getThrowingPlatformError(operation: .fetchFileInfo(openedPath: path))
    }


    /// Gets the type of the item referred by this handle.
    @concurrent
    public func type() async throws(PlatformError) -> FileKind {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.type()
        }
        .getThrowingPlatformError(operation: .fetchFileKind(openedPath: path))
    }


    /// Gets the file times of the item referred by this handle.
    /// 
    /// - Last access time
    /// - Last modification time
    /// - Status change time
    /// - Creation time (if supported by the platform)
    @concurrent
    public func times() async throws(PlatformError) -> FileTimes {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.times()
        }
        .getThrowingPlatformError(operation: .fetchTimes(openedPath: path))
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
    @concurrent
    public func setTimes(
        access: FileTimeSpec? = nil,
        modification: FileTimeSpec? = nil,
        creation: FileTimeSpec? = nil
    ) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.setTimes(access: access, modification: modification, creation: creation)
        }
        .getThrowingPlatformError(operation: .setTimes(openedPath: path))
    }


    /// Gets the file attributes of the item referred by this handle.
    @concurrent
    public func attributes() async throws(PlatformError) -> PlatformFileAttributes {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.attributes()
        }
        .getThrowingPlatformError(operation: .fetchAttributes(openedPath: path))
    }


    /// Updates the file attributes of the item referred by this handle.
    /// - Parameter attributes: The new file attributes to set.
    @concurrent
    public func setAttributes(_ attributes: PlatformFileAttributes) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.setAttributes(attributes)
        }
        .getThrowingPlatformError(operation: .setAttributes(openedPath: path))
    }


    #if os(Linux) || os(Android)
    /// Gets the inode flags of the item referred by this handle.
    @concurrent
    public func inodeFlags() async throws(PlatformError) -> LinuxInodeFlags {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.inodeFlags()
        }
        .getThrowingPlatformError(operation: .fetchInodeFlags(openedPath: path))
    }


    /// Updates the inode flags of the item referred by this handle.
    /// - Parameter flags: The new inode flags to set.
    @concurrent
    public func setInodeFlags(_ flags: LinuxInodeFlags) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.setInodeFlags(flags)
        }
        .getThrowingPlatformError(operation: .setInodeFlags(openedPath: path))
    }
    #endif


    #if canImport(WinSDK)
    /// Gets the Windows security descriptor of the item referred by this handle.
    /// - Parameter members: The members of the security descriptor to retrieve. 
    ///                      Defaults to all members except the audit entries.
    @concurrent
    public func securityInfo(
        querying members: WindowsSecurityInfoMembers = .allExceptAuditEntries
    ) async throws(PlatformError) -> WindowsRawSecurityDescriptor {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.securityInfo(querying: members)
        }
        .getThrowingPlatformError(operation: .fetchSecurityInfo(openedPath: path, members: members))
    }


    /// Updates the Windows security descriptor of the item referred by this handle.
    /// - Parameter request: Which members of the security descriptor to update and how.
    /// 
    /// - Seealso: ``WindowsSecurityInfoUpdateRequest``
    @concurrent
    public func setSecurityInfo(_ request: WindowsSecurityInfoUpdateRequest) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.setSecurityInfo(request)
        }
        .getThrowingPlatformError(operation: .setSecurityInfo(openedPath: path))
    }
    #else

    /// Gets the POSIX permissions of the item referred by this handle.
    @concurrent
    public func posixPermissions() async throws(PlatformError) -> FilePermissions {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.posixPermissions()
        }
        .getThrowingPlatformError(operation: .fetchPosixPermissions(openedPath: path))
    }


    /// Updates the POSIX permissions of the item referred by this handle.
    /// - Parameter permissions: The new POSIX permissions to set.
    @concurrent
    public func setPosixPermissions(_ permissions: FilePermissions) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.setPosixPermissions(permissions)
        }
        .getThrowingPlatformError(operation: .setPosixPermissions(openedPath: path))
    }

    #endif


    /// Gets the owner and group of the item referred by this handle.
    @concurrent
    public func owner() async throws(PlatformError) -> (owner: PlatformIdentity, group: PlatformIdentity) {
        return try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.owner()
        }
        .getThrowingPlatformError(operation: .fetchOwner(openedPath: path))
    }


    /// Updates the owner and group of the item referred by this handle.
    /// - Parameters:
    ///   - owner: The new owner to set, or `nil` to leave unchanged.
    ///   - group: The new group to set, or `nil` to leave unchanged.
    @concurrent
    public func setOwner(owner: PlatformIdentity?, group: PlatformIdentity?) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { (adapter) throws(PlatformError) in
            try adapter.setOwner(owner: owner, group: group)
        }
        .getThrowingPlatformError(operation: .setOwner(openedPath: path))
    }

}
