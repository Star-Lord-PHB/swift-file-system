//
//  AsyncFileSystemProtocol.swift
//  swift-file-system
//
//  Created by SerikaPHB  on 2026/8/28.
//

import SwiftFileSystem


/// A protocol for path-based file system APIs.
public protocol AsyncFileSystemProtocol: Sendable {

    // MARK: Basic Operations

    /// Checks if an item exists at the specified path.
    /// - Parameters:
    ///   - path: The path to check.
    ///   - followSymlink: Whether to follow symbolic links.
    /// 
    /// - Note: Errors are treated as not exist.
    @concurrent
    func itemExists(at path: FilePath, followSymlink: Bool) async -> Bool

    /// Creates a new file at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new file.
    ///   - replaceExisting: Whether to replace the existing file if there is one.
    ///   - permissions: The permissions for the new file, or `nil` to use the default permissions, 
    ///                  ignored if there is an existing file.
    ///   - contents: The content to write to the new file, or `nil` for an empty file.
    /// 
    /// The default permissions being used when `permissions` is not specified are `0o644` for Posix
    /// and inheriting from parent directory for Windows.
    /// 
    /// - Attention: Windows does not support Posix style permissions directly, so this API will try to map
    ///              the Posix permissions to Windows DACL with best effort. If more fine-grained control is 
    ///              required, use the overloads that accept Windows security descriptors.
    @concurrent
    func createFile(at path: FilePath, replaceExisting: Bool, permissions: FilePermissions?, contents: RawSpan?) async throws(PlatformError)

    /// Creates a new directory at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new directory.
    ///   - withIntermediateDirectories: Whether to create intermediate directories if they do not exist.
    ///   - permissions: The permissions for the new directory, or `nil` to use the default permissions,
    ///                  ignored if there is an existing directory.
    /// 
    /// If `withIntermediateDirectories` is `true`, a directory that already exists at `path` is left as it is, and no
    /// error is thrown. This also applies to a directory, at `path` or an intermediate one, that another call creates
    /// at the same time. A link that leads to a directory counts as that directory, both at `path` and in place of an
    /// intermediate directory. The link can be a symbolic link, or on Windows a junction or a mount point.
    /// 
    /// The default permissions being used when `permissions` is not specified are `0o755` for Posix
    /// and inheriting from parent directory for Windows.
    /// 
    /// - Attention: the permission will only be applied to the leaf directory, not the intermediate 
    ///              directories
    /// 
    /// - Attention: Windows does not support Posix style permissions directly, so this API will try to map
    ///              the Posix permissions to Windows DACL with best effort. If more fine-grained control is 
    ///              required, use the overloads that accept Windows security descriptors.
    @concurrent
    func createDirectory(at path: FilePath, withIntermediateDirectories: Bool, permissions: FilePermissions?) async throws(PlatformError)

    #if canImport(WinSDK)
    /// Creates a new file at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new file.
    ///   - replaceExisting: Whether to replace the existing file if there is one.
    ///   - permissions: The security descriptor specifying the permissions for the new file, ignored if
    ///                  there is an existing file.
    ///   - contents: The content to write to the new file, or `nil` for an empty file.
    @concurrent
    func createFile(at path: FilePath, replaceExisting: Bool, permissions: WindowsRawSecurityDescriptor.View, contents: RawSpan?) async throws(PlatformError)

    /// Creates a new directory at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new directory.
    ///   - withIntermediateDirectories: Whether to create intermediate directories if they do not exist.
    ///   - permissions: The security descriptor specifying the permissions for the new directory, ignored 
    ///                  if there is an existing directory.
    /// 
    /// If `withIntermediateDirectories` is `true`, a directory that already exists at `path` is left as it is, and no
    /// error is thrown. This also applies to a directory, at `path` or an intermediate one, that another call creates
    /// at the same time. A link that leads to a directory counts as that directory, both at `path` and in place of an
    /// intermediate directory. The link can be a symbolic link, or on Windows a junction or a mount point.
    /// 
    /// - Attention: the permission will only be applied to the leaf directory, not the intermediate 
    ///              directories
    @concurrent
    func createDirectory(at path: FilePath, withIntermediateDirectories: Bool, permissions: WindowsRawSecurityDescriptor.View) async throws(PlatformError)
    #endif

    /// Removes the item at the specified path.
    /// - Parameter path: The path of the item to remove.
    /// 
    /// If the item is a non-empty directory, recursively remove all its children. If errors occur during 
    /// the recursive removal, the operation will still continue to the end and only throw the first error
    /// occurred.
    /// 
    /// - Note: This method never follows symbolic links. Applying it on a symbolic link will remove the link
    ///        itself instead of the target.
    @concurrent
    func removeItem(at path: FilePath) async throws(PlatformError)

    /// Copies the item at the specified path to another location.
    ///
    /// - Parameters:
    ///   - srcPath: The path of the item to copy. It can be a file, a symbolic link or a directory.
    ///   - dstPath: The path of the copy itself. Its parent directory must already exist.
    ///   - followSrcRootSymlink: Whether to copy the item that `srcPath` leads to when `srcPath` is a symbolic link, or
    ///     on Windows a junction or a mount point. The default is `false`.
    ///   - options: What happens to items already at the destination, and which metadata goes with each item.
    ///   - errorStrategy: What happens when an item fails, and what the call returns or throws.
    ///   - onItem: A synchronous closure executed on the executor once for each encountered item (the root item
    ///     included) to decide whether to copy it, skip it or stop the copy early. The default copies every item.
    /// - Returns: What ``RecursiveCopyErrorStrategyProtocol/reportResult(_:)`` of `errorStrategy`
    ///   returns. Of the built-in strategies, only
    ///   ``RecursiveCopyErrorStrategyProtocol/collectAndReturn`` and
    ///   ``RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)`` return a
    ///   value, which is the ``RecursiveCopyResult``.
    /// - Throws: What ``RecursiveCopyErrorStrategyProtocol/reportResult(_:)`` of `errorStrategy`
    ///   throws. The default, ``RecursiveCopyErrorStrategyProtocol/collectAndThrow``, throws a
    ///   ``PlatformError`` once the copy has ended, if anything failed or the task was cancelled. It throws even when
    ///   every item is in place but some metadata could not be written.
    ///   ``RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)`` ignores the
    ///   failures of the steps it is given.
    ///
    /// A directory is copied with everything below it. These rules cover most copies:
    ///
    /// - Regular files, symbolic links and directories are copied. Other items, such as FIFOs, sockets, device files
    ///   and Windows junctions, are reported as unsupported and left out.
    /// - A symbolic link inside a copied directory is always copied as a link. `followSrcRootSymlink` decides only how
    ///   the item at `srcPath` is copied.
    /// - On Windows, a symbolic link is copied only when the process has `SeCreateSymbolicLinkPrivilege` enabled. The
    ///   copy does not enable it. Without it, each link is reported and left out.
    /// - By default, an existing file or link is replaced, and an existing directory is merged into. A directory and an
    ///   item of another kind never replace each other.
    /// - A file or link is built under a temporary name and then renamed into place, so its contents never show up half
    ///   copied.
    /// - By default, each item takes most of its metadata from its source, but not its owner and group. On Linux and
    ///   Android, it gets no extended attributes either.
    /// - A failed item does not stop the copy, unless the error strategy aborts. Some failures at the root, such as a
    ///   source that does not exist, stop it anyway. The copy never removes what it has already copied.
    ///
    /// The copy runs in short steps on the executor of the file system, so other work there does not wait for long.
    /// When its task is cancelled, it stops at its next check and keeps what it has already copied. A task that is
    /// already cancelled does not start the copy.
    ///
    /// - Note: A directory copied onto itself is left as it is, also when a path is spelled another way, for example
    ///   through a symbolic link to a parent directory. With ``ExistingTargetOption/overwrite``
    ///   and ``ExistingTargetOption/skip``, the copy then ends at once and does not report this.
    ///   A directory copied to a directory inside it, such as `photos` to `photos/backup`, is copied without `backup`.
    ///   The copy reports `backup` with ``PlatformErrorKind/invalidInput``, so the default error strategy throws once
    ///   the copy has ended. Only directories are checked this way. A file or link copied onto itself is handled like
    ///   any other existing item.
    ///
    /// For the full behavior, see [Recursive Copy](<doc:RecursiveCopy>):
    /// - [Supported Item Types](<doc:RecursiveCopy#Supported-Item-Types>)
    /// - [Symbolic Links](<doc:RecursiveCopy#Symbolic-Links>)
    /// - [Existing Destination Items](<doc:RecursiveCopy#Existing-Destination-Items>)
    /// - [Copying a Directory into Itself](<doc:RecursiveCopy#Copying-a-Directory-into-Itself>)
    /// - [Filtering and Stopping Early](<doc:RecursiveCopy#Filtering-and-Stopping-Early>)
    /// - [Metadata](<doc:RecursiveCopy#Metadata>)
    /// - [Windows Alternate Data Streams](<doc:RecursiveCopy#Windows-Alternate-Data-Streams>)
    /// - [Source Access Time](<doc:RecursiveCopy#Source-Access-Time>)
    /// - [Error Handling](<doc:RecursiveCopy#Error-Handling>)
    /// - [Error Strategies](<doc:RecursiveCopy#Error-Strategies>)
    /// - [Cancellation](<doc:RecursiveCopy#Cancellation>)
    ///
    /// - Seealso: ``CopyItemOptions``
    /// - Seealso: ``RecursiveCopyErrorStrategyProtocol``
    /// - Seealso: ``RecursiveCopyItem``
    /// - Seealso: ``RecursiveCopyItemAction``
    @concurrent
    func copyItem<ErrorStrategy: RecursiveCopyErrorStrategyProtocol>(
        at srcPath: FilePath,
        to dstPath: FilePath,
        followSrcRootSymlink: Bool,
        options: CopyItemOptions,
        errorStrategy: ErrorStrategy,
        onItem: (RecursiveCopyItem) -> RecursiveCopyItemAction
    ) async throws(ErrorStrategy.ThrowedError) -> ErrorStrategy.Returned

    /// Moves the item at the specified path to another location.
    /// - Parameters:
    ///   - srcPath: The path of the item to move.
    ///   - dstPath: The destination path to move the item to.
    ///   - existingTarget: The behavior when the destination already exists.
    /// 
    /// When `existingTarget` is set to ``ExistingTargetOption/overwrite``,
    /// the behavior may vary depending on the type of the source and destination items:
    /// 
    /// | Source Type | Destination Type | Behavior |
    /// | --- | --- | --- |
    /// | File | File | Replace |
    /// | File | Directory | Fails |
    /// | Directory | File | Fails |
    /// | Directory | Empty Directory | Replace |
    /// | Directory | Non-Empty Directory | Fails |
    @concurrent
    func moveItem(at srcPath: FilePath, to dstPath: FilePath, onExistingTarget existingTarget: ExistingTargetOption) async throws(PlatformError)

    /// Gets all the direct entries of the directory at the specified path.
    /// - Parameters:
    ///   - path: The path of the directory to read.
    ///   - options: The options for enumerating the entries.
    @concurrent
    func contentsOfDirectory(at path: FilePath, options: DirectoryEnumerationOptions) async throws(PlatformError) -> [DirectoryEntry]

    /// Creates a symbolic link at the specified path pointing to the specified destination path.
    /// - Parameters:
    ///   - path: The path for creating the symbolic link.
    ///   - destPath: The path that the symbolic link points to. Is not required to be a path to an 
    ///     existing item. If relative, it should be relative to the symbolic link itself.
    @concurrent
    func createSymlink(at path: FilePath, pointingTo destPath: FilePath) async throws(PlatformError)

    /// Creates a hard link at the specified path for an existing item.
    /// - Parameters:
    ///   - path: The path for creating the hard link.
    ///   - existingPath: The path to the existing item to create a hard link for. The existing item must 
    ///                   exist.
    @concurrent
    func createHardLink(at path: FilePath, for existingPath: FilePath) async throws(PlatformError)

    /// Gets the destination path of a symbolic link at the specified path.
    /// - Parameters:
    ///   - path: The path of the symbolic link to resolve.
    ///   - recursive: Whether to recursively resolve the symbolic link.
    /// 
    /// This method has completely different semantics depending on the `recursive` parameter:
    /// * if `false`: Only the direct target stored in the link is read, and the specified path must be a 
    ///   symbolic link
    /// * If `true`, the specified path will be resolved recursively until reaching an absolute path without 
    ///   any symbolic link components, and the specified path can be of arbitrary type.
    @concurrent
    func destinationOfSymlink(at path: FilePath, recursive: Bool) async throws(PlatformError) -> FilePath


    // MARK: File Information Operations

    /// Gets the metadata of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to get the metadata for.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the metadata of the symbolic link
    ///                    itself will be retrieved instead of the target.
    @concurrent
    func info(ofItemAt path: FilePath, followSymlink: Bool) async throws(PlatformError) -> FileInfo

    /// Updates the file times of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to update the file times for.
    ///   - access: The new last access time, or `nil` to leave unchanged.
    ///   - modification: The new last modification time, or `nil` to leave unchanged
    ///   - creation: The new creation time, or `nil` to leave unchanged.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the file times of the symbolic link
    ///                    itself will be updated instead of the target.
    /// 
    /// > Attention: 
    /// > The behavior of this method varies across platforms:
    /// > * On Linux, setting the creation time is not supported and will be ignored.
    /// > * On Darwin and BSD, the new creation time cannot be later than the modification time.
    @concurrent
    func setTimes(
        forItemAt path: FilePath,
        access: FileTimeSpec?,
        modification: FileTimeSpec?,
        creation: FileTimeSpec?,
        followSymlink: Bool
    ) async throws(PlatformError)

    /// Updates the file attributes of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to update the file attributes for.
    ///   - attributes: The new file attributes to set.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the file attributes of the symbolic
    ///                    link itself will be updated instead of the target; on Linux and Android, a symbolic link
    ///                    fails with ``PlatformErrorKind/pathResolutionFailed`` instead.
    ///
    /// On Linux and Android, only a regular file or a directory is opened to update its attributes: a FIFO, a socket
    /// or a device fails with ``PlatformErrorKind/unsupported``. The open does not wait: a regular file on which
    /// another process holds a write lease (`F_SETLEASE`) fails with `EAGAIN` instead of waiting for the lease break.
    @concurrent
    func setAttributes(forItemAt path: FilePath, attributes: PlatformFileAttributes, followSymlink: Bool) async throws(PlatformError)

    #if os(Linux) || os(Android)
    /// Gets the inode flags of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to get the inode flags for.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, a symbolic link is not followed and fails
    ///                    with ``PlatformErrorKind/pathResolutionFailed``.
    ///
    /// Only a regular file or a directory is opened to read its inode flags: a FIFO, a socket or a device fails with
    /// ``PlatformErrorKind/unsupported``. The open does not wait: a regular file on which another process holds a
    /// write lease (`F_SETLEASE`) fails with `EAGAIN` instead of waiting for the lease break.
    @concurrent
    func inodeFlags(ofItemAt path: FilePath, followSymlink: Bool) async throws(PlatformError) -> LinuxInodeFlags

    /// Updates the inode flags of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to update the inode flags for.
    ///   - flags: The new inode flags to set.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, a symbolic link is not followed and fails
    ///                    with ``PlatformErrorKind/pathResolutionFailed``.
    ///
    /// Only a regular file or a directory is opened to update its inode flags: a FIFO, a socket or a device fails with
    /// ``PlatformErrorKind/unsupported``. The open does not wait: a regular file on which another process holds a
    /// write lease (`F_SETLEASE`) fails with `EAGAIN` instead of waiting for the lease break.
    @concurrent
    func setInodeFlags(forItemAt path: FilePath, flags: LinuxInodeFlags, followSymlink: Bool) async throws(PlatformError)
    #endif


    // MARK: File Permission Operations

    /// Checks if the current process is able to access the item at the specified path with the
    /// specified access mode.
    ///
    /// - Attention: On Windows, the check runs on an executor thread, so impersonation on the calling
    ///              thread is not carried over: the executor thread's impersonation token is used if it
    ///              has one, otherwise the process token. To check for an impersonated client, use the
    ///              synchronous `FileSystem` on the impersonating thread.
    ///
    /// - Parameters:
    ///   - path: The path to the item to check access for.
    ///   - accessMode: The access mode to check.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the access to the symbolic link
    ///                    itself will be checked instead of the target.
    @concurrent
    func canAccess(itemAt path: FilePath, for accessMode: AccessCheckMode, followSymlink: Bool) async throws(PlatformError) -> Bool

    #if canImport(WinSDK)
    /// Gets the Windows security descriptor of the item at the specified path.
    /// - Parameters: 
    ///   - path: The path to the item for which to retrieve the security descriptor.
    ///   - members: The members of the security descriptor to retrieve.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the security descriptor of the
    ///                    symbolic link itself will be retrieved instead of the target.
    @concurrent
    func securityInfo(
        ofItemAt path: FilePath,
        querying members: WindowsSecurityInfoMembers,
        followSymlink: Bool
    ) async throws(PlatformError) -> WindowsRawSecurityDescriptor

    /// Updates the Windows security descriptor of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item for which to update the security descriptor.
    ///   - request: Which members of the security descriptor to update and how.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the security descriptor of the
    ///                    symbolic link itself will be updated instead of the target.
    /// 
    /// - Seealso: ``WindowsSecurityInfoUpdateRequest``
    @concurrent
    func setSecurityInfo(
        forItemAt path: FilePath,
        with request: WindowsSecurityInfoUpdateRequest,
        followSymlink: Bool
    ) async throws(PlatformError)
    #else
    /// Gets the POSIX permissions of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item for which to retrieve the permissions.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the permissions of the symbolic link
    ///                    itself will be retrieved instead of the target.
    @concurrent
    func posixPermissions(ofItemAt path: FilePath, followSymlink: Bool) async throws(PlatformError) -> FilePermissions

    /// Updates the POSIX permissions of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item for which to update the permissions.
    ///   - permissions: The new POSIX permissions to set.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the permissions of the symbolic link
    ///                    itself will be updated instead of the target.
    @concurrent
    func setPosixPermissions(forItemAt path: FilePath, permissions: FilePermissions, followSymlink: Bool) async throws(PlatformError)
    #endif

    /// Gets the owner and group of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item for which to retrieve the owner and group.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the owner and group of the symbolic 
    ///                    link itself will be retrieved instead of the target.
    @concurrent
    func owner(ofItemAt path: FilePath, followSymlink: Bool) async throws(PlatformError) -> (owner: PlatformIdentity, group: PlatformIdentity)

    /// Updates the owner and group of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item for which to update the owner and group.
    ///   - owner: The new owner to set, or `nil` to leave unchanged.
    ///   - group: The new group to set, or `nil` to leave unchanged.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, the owner and group of the symbolic
    ///                    link itself will be updated instead of the target.
    @concurrent
    func setOwner(forItemAt path: FilePath, owner: PlatformIdentity?, group: PlatformIdentity?, followSymlink: Bool) async throws(PlatformError)


    // MARK: Extended Attribute Operations

    /// Gets the value of an extended attribute of the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to read the extended attribute from.
    ///   - name: The name of the extended attribute.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, reads the extended attribute of the
    ///                    symbolic link itself instead of the target. The default is `true`.
    /// - Returns: The attribute value as a ``ByteBuffer``, or `nil` if the attribute does not exist on the item.
    ///
    /// - Note: On OpenBSD and on file systems that do not support extended attributes, this method throws a
    ///         ``PlatformError`` with kind ``PlatformErrorKind/unsupported``.
    @concurrent
    func extendedAttribute(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool
    ) async throws(PlatformError) -> ByteBuffer?

    /// Reads the value of an extended attribute of the item at the specified path into a temporary buffer and
    /// passes it to a closure executed on the file system's executor.
    /// - Parameters:
    ///   - path: The path to the item to read the extended attribute from.
    ///   - name: The name of the extended attribute.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, reads the extended attribute of the
    ///                    symbolic link itself instead of the target. The default is `true`.
    ///   - body: A synchronous closure executed on the executor that receives a `RawSpan` of the attribute value,
    ///           or `nil` if the attribute does not exist on the item. The span is valid only for the duration of
    ///           the closure call.
    /// - Returns: The value returned by `body`.
    ///
    /// This method manages buffer sizing and retrying internally, avoiding heap allocation when the attribute value
    /// is small. `body` is executed synchronously on the executor once if reading succeeds (with `nil` when the
    /// attribute is absent), and is not called if the task is cancelled before execution or the file system
    /// operation fails.
    ///
    /// Errors from the file system operation or cancellation are thrown as ``PlatformError``; errors thrown by
    /// `body` are propagated unchanged.
    ///
    /// - Note: On OpenBSD and on file systems that do not support extended attributes, this method throws a
    ///         ``PlatformError`` with kind ``PlatformErrorKind/unsupported`` without invoking `body`.
    @concurrent
    func withExtendedAttribute<R: ~Copyable>(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool,
        _ body: (RawSpan?) throws -> R
    ) async throws -> R

    /// Sets the value of an extended attribute of the item at the specified path, creating or replacing it.
    /// - Parameters:
    ///   - path: The path to the item to update.
    ///   - name: The name of the extended attribute.
    ///   - value: The bytes to store for the attribute.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, updates the extended attribute on the
    ///                    symbolic link itself instead of the target. The default is `true`.
    ///
    /// > Attention:
    /// > Behavior varies across platforms:
    /// > * On Windows, NTFS extended attributes cannot store an empty (0-byte) value; passing an empty `value`
    /// >   throws ``PlatformErrorKind/unsupported``. Use ``removeExtendedAttribute(forItemAt:name:followSymlink:)``
    /// >   to delete an attribute.
    /// > * On Windows, NTFS normalizes extended attribute names to uppercase and enforces a ~64 KiB total size
    /// >   limit across all extended attributes on an item.
    /// > * On Linux and Android, setting `user.` extended attributes on symbolic links is rejected by the kernel.
    /// > * On OpenBSD and unsupported file systems, throws ``PlatformErrorKind/unsupported``.
    @concurrent
    func setExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        value: RawSpan,
        followSymlink: Bool
    ) async throws(PlatformError)

    /// Removes an extended attribute from the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to update.
    ///   - name: The name of the extended attribute to remove.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, removes the extended attribute from the
    ///                    symbolic link itself instead of the target. The default is `true`.
    ///
    /// If the named attribute does not exist on the item, this method succeeds without throwing. Other errors
    /// (such as a missing item or unsupported file system) are still thrown.
    @concurrent
    func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool
    ) async throws(PlatformError)

    /// Lists the names of extended attributes on the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to inspect.
    ///   - scope: Which extended attributes to include. The default is ``ExtendedAttributeScope/user``.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, lists extended attributes on the
    ///                    symbolic link itself instead of the target. The default is `true`.
    /// - Returns: The extended attribute names matching `scope`.
    @concurrent
    func extendedAttributeNames(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope,
        followSymlink: Bool
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName]

    /// Reads all extended attributes matching `scope` from the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to inspect.
    ///   - scope: Which extended attributes to include. The default is ``ExtendedAttributeScope/user``.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, reads extended attributes from the
    ///                    symbolic link itself instead of the target. The default is `true`.
    /// - Returns: A dictionary mapping each attribute name to its value. Attributes removed concurrently
    ///            between listing and reading are omitted.
    @concurrent
    func extendedAttributes(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope,
        followSymlink: Bool
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer]

    /// Reads a specified set of extended attributes from the item at the specified path.
    /// - Parameters:
    ///   - path: The path to the item to inspect.
    ///   - names: The extended attribute names to read.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, reads extended attributes from the
    ///                    symbolic link itself instead of the target. The default is `true`.
    /// - Returns: A dictionary containing the values for attributes that exist on the item; missing attributes
    ///            are omitted.
    ///
    /// When `names` is empty, returns an empty dictionary without querying the file system (except on platforms
    /// without extended attribute support, such as OpenBSD, which still throw ``PlatformErrorKind/unsupported``).
    @concurrent
    func extendedAttributes(
        ofItemAt path: FilePath,
        names: some Sequence<PlatformExtendedAttributeName>,
        followSymlink: Bool
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer]


    // MARK: Common Paths and Directories

    /// Gets the path to the current working directory of the process.
    @concurrent
    func currentWorkingDirectoryPath() async throws(PlatformError) -> FilePath

    /// Gets the path to the executable of the current process.
    @concurrent
    func executablePath() async throws(PlatformError) -> FilePath

    /// Gets the path to the home directory of the current user.
    @concurrent
    func homeDirectoryPath() async throws(PlatformError) -> FilePath

    /// Get the path to the temporary directory of the current process.
    @concurrent
    func tempDirectoryPath() async throws(PlatformError) -> FilePath

    /// Gets the path to the cache directory of the current process.
    @concurrent
    func cacheDirectoryPath() async throws(PlatformError) -> FilePath

}



extension AsyncFileSystemProtocol {

    /// Creates a new file at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new file.
    ///   - replaceExisting: Whether to replace the existing file if there is one.
    ///   - permissions: The permissions for the new file, or `nil` to use the default permissions, 
    ///                  ignored if there is an existing file.
    ///   - contents: The content to write to the new file.
    /// 
    /// The default permissions being used when `permissions` is not specified are `0o644` for Posix
    /// and inheriting from parent directory for Windows.
    /// 
    /// - Attention: Windows does not support Posix style permissions directly, so this API will try to map
    ///              the Posix permissions to Windows DACL with best effort. If more fine-grained control is 
    ///              required, use the overloads that accept Windows security descriptors.
    @concurrent
    public func createFile(
        at path: FilePath,
        replaceExisting: Bool = false,
        permissions: FilePermissions? = nil,
        contents: ByteBuffer
    ) async throws(PlatformError) {
        try await createFile(at: path, replaceExisting: replaceExisting, permissions: permissions, contents: contents.bytes)
    }


    /// Sets the value of an extended attribute of the item at the specified path, creating or replacing it.
    /// - Parameters:
    ///   - path: The path to the item to update.
    ///   - name: The name of the extended attribute.
    ///   - value: The bytes to store for the attribute.
    ///   - followSymlink: Whether to follow symbolic links. If `false`, updates the extended attribute on the
    ///                    symbolic link itself instead of the target. The default is `true`.
    @concurrent
    public func setExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        value: ByteBuffer,
        followSymlink: Bool = true
    ) async throws(PlatformError) {
        try await setExtendedAttribute(forItemAt: path, name: name, value: value.bytes, followSymlink: followSymlink)
    }

}



#if canImport(WinSDK)
extension AsyncFileSystemProtocol {

    /// Creates a new file at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new file.
    ///   - replaceExisting: Whether to replace the existing file if there is one.
    ///   - permissions: The security descriptor specifying the permissions for the new file, ignored if
    ///                  there is an existing file.
    ///   - contents: The content to write to the new file.
    @concurrent
    public func createFile(
        at path: FilePath,
        replaceExisting: Bool = false,
        permissions: WindowsRawSecurityDescriptor.View,
        contents: ByteBuffer
    ) async throws(PlatformError) {
        try await createFile(at: path, replaceExisting: replaceExisting, permissions: permissions, contents: contents.bytes)
    }


    /// Creates a new file at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new file.
    ///   - replaceExisting: Whether to replace the existing file if there is one.
    ///   - permissions: The security descriptor specifying the permissions for the new file, ignored if
    ///                  there is an existing file.
    ///   - contents: The content to write to the new file, or `nil` for an empty file.
    @concurrent
    public func createFile(
        at path: FilePath,
        replaceExisting: Bool = false,
        permissions: borrowing WindowsRawSecurityDescriptor,
        contents: RawSpan? = nil
    ) async throws(PlatformError) {
        try await createFile(at: path, replaceExisting: replaceExisting, permissions: permissions.view, contents: contents)
    }


    /// Creates a new file at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new file.
    ///   - replaceExisting: Whether to replace the existing file if there is one.
    ///   - permissions: The security descriptor specifying the permissions for the new file, ignored if
    ///                  there is an existing file.
    ///   - contents: The content to write to the new file.
    @concurrent
    public func createFile(
        at path: FilePath,
        replaceExisting: Bool = false,
        permissions: borrowing WindowsRawSecurityDescriptor,
        contents: ByteBuffer
    ) async throws(PlatformError) {
        try await createFile(at: path, replaceExisting: replaceExisting, permissions: permissions.view, contents: contents.bytes)
    }


    /// Creates a new directory at the specified path.
    /// - Parameters:
    ///   - path: The path to create the new directory.
    ///   - withIntermediateDirectories: Whether to create intermediate directories if they do not exist.
    ///   - permissions: The security descriptor specifying the permissions for the new directory, ignored 
    ///                  if there is an existing directory.
    /// 
    /// If `withIntermediateDirectories` is `true`, a directory that already exists at `path` is left as it is, and no
    /// error is thrown. This also applies to a directory, at `path` or an intermediate one, that another call creates
    /// at the same time. A link that leads to a directory counts as that directory, both at `path` and in place of an
    /// intermediate directory. The link can be a symbolic link, or on Windows a junction or a mount point.
    /// 
    /// - Attention: the permission will only be applied to the leaf directory, not the intermediate 
    ///              directories
    @concurrent
    public func createDirectory(
        at path: FilePath,
        withIntermediateDirectories: Bool = false,
        permissions: borrowing WindowsRawSecurityDescriptor
    ) async throws(PlatformError) {
        try await createDirectory(at: path, withIntermediateDirectories: withIntermediateDirectories, permissions: permissions.view)
    }

}
#endif
