import FileSystemCore



extension PlatformError.Operation.FieldLabel {

    /// Label for the source path of a two-path operation such as moving or copying.
    public static var sourcePath: Self { "sourcePath" }
    /// Label for the destination path of a move, copy, or symbolic link operation.
    public static var destinationPath: Self { "destinationPath" }
    /// Label for the path of a symbolic link or hard link being created.
    public static var linkPath: Self { "linkPath" }
    /// Label for the existing item path referenced when creating a hard link.
    public static var existingPath: Self { "existingPath" }
    /// Label for the path recorded when a handle was opened.
    public static var openedPath: Self { "openedPath" }
    /// Label for the name of an extended attribute.
    public static var extendedAttributeName: Self { "extendedAttributeName" }
    /// Label for an account name being queried.
    public static var accountName: Self { "accountName" }
    /// Label for the byte offset of a read, write, or seek operation.
    public static var offset: Self { "offset" }
    /// Label for the reference origin of a seek operation.
    public static var seekOrigin: Self { "seekOrigin" }
    /// Label for the target byte size of a resize operation.
    public static var size: Self { "size" }
    /// Label for a platform identity being queried or evaluated.
    public static var identity: Self { "identity" }
    /// Label indicating that an access check targets the current process token.
    public static var forCurrentProcess: Self { "forCurrentProcess" }
    /// Label for the Windows security descriptor members being queried.
    public static var securityInfoMembers: Self { "securityInfoMembers" }
    /// Label for the extended attribute scope being queried.
    public static var extendedAttributeScope: Self { "extendedAttributeScope" }
    /// Label for the access mode being checked.
    public static var accessCheckMode: Self { "accessCheckMode" }
    /// Label indicating whether symbolic links are followed.
    public static var followSymlink: Self { "followSymlink" }

}



extension PlatformError.Operation.Name {

    // Path-based file system operations

    /// Opening an item.
    public static var open: Self { "open" }
    /// Creating a file.
    public static var createFile: Self { "createFile" }
    /// Creating a directory.
    public static var createDirectory: Self { "createDirectory" }
    /// Creating a symbolic link.
    public static var createSymlink: Self { "createSymlink" }
    /// Creating a hard link.
    public static var createHardLink: Self { "createHardLink" }
    /// Removing an item.
    public static var remove: Self { "remove" }
    /// Moving or renaming an item.
    public static var move: Self { "move" }
    /// Copying a single item.
    public static var copy: Self { "copy" }
    /// Recursively copying a directory tree.
    public static var recursiveCopy: Self { "recursiveCopy" }
    /// Reading the direct target of a symbolic link.
    public static var readSymlink: Self { "readSymlink" }
    /// Recursively resolving a symbolic link to its final target.
    public static var recursiveResolveSymlink: Self { "recursiveResolveSymlink" }
    /// Reading entries from a directory.
    public static var readDirectory: Self { "readDirectory" }

    // Metadata operations (shared by path-based and handle-based APIs)

    /// Fetching file information.
    public static var fetchFileInfo: Self { "fetchFileInfo" }
    /// Fetching the kind of a file system item.
    public static var fetchFileKind: Self { "fetchFileKind" }
    /// Fetching timestamps of an item.
    public static var fetchTimes: Self { "fetchTimes" }
    /// Updating timestamps of an item.
    public static var setTimes: Self { "setTimes" }
    /// Fetching platform file attributes.
    public static var fetchAttributes: Self { "fetchAttributes" }
    /// Updating platform file attributes.
    public static var setAttributes: Self { "setAttributes" }
    /// Fetching Linux inode flags.
    public static var fetchInodeFlags: Self { "fetchInodeFlags" }
    /// Updating Linux inode flags.
    public static var setInodeFlags: Self { "setInodeFlags" }
    /// Checking access permissions for an item.
    public static var checkAccess: Self { "checkAccess" }
    /// Fetching POSIX permissions.
    public static var fetchPosixPermissions: Self { "fetchPosixPermissions" }
    /// Updating POSIX permissions.
    public static var setPosixPermissions: Self { "setPosixPermissions" }
    /// Fetching the owner and group of an item.
    public static var fetchOwner: Self { "fetchOwner" }
    /// Updating the owner and group of an item.
    public static var setOwner: Self { "setOwner" }
    /// Fetching Windows security information.
    public static var fetchSecurityInfo: Self { "fetchSecurityInfo" }
    /// Updating Windows security information.
    public static var setSecurityInfo: Self { "setSecurityInfo" }
    /// Reading a single extended attribute.
    public static var fetchExtendedAttribute: Self { "fetchExtendedAttribute" }
    /// Setting an extended attribute.
    public static var setExtendedAttribute: Self { "setExtendedAttribute" }
    /// Removing an extended attribute.
    public static var removeExtendedAttribute: Self { "removeExtendedAttribute" }
    /// Listing extended attribute names.
    public static var listExtendedAttributeNames: Self { "listExtendedAttributeNames" }
    /// Reading multiple extended attributes.
    public static var fetchExtendedAttributes: Self { "fetchExtendedAttributes" }

    // Handle I/O operations

    /// Reading bytes from a handle.
    public static var readHandle: Self { "readHandle" }
    /// Writing bytes to a handle.
    public static var writeHandle: Self { "writeHandle" }
    /// Closing a handle.
    public static var closeHandle: Self { "closeHandle" }
    /// Seeking the file pointer of a handle.
    public static var seekHandle: Self { "seekHandle" }
    /// Reading the current file pointer offset of a handle.
    public static var readHandleOffset: Self { "readHandleOffset" }
    /// Resizing a file through a handle.
    public static var resizeHandle: Self { "resizeHandle" }
    /// Synchronizing a handle's data with storage.
    public static var syncHandle: Self { "syncHandle" }

    // Common path query operations

    /// Querying the current working directory.
    public static var queryCurrentWorkingDir: Self { "queryCurrentWorkingDirectory" }
    /// Querying the path of the current executable.
    public static var queryExecutablePath: Self { "queryExecutablePath" }
    /// Querying the current user's home directory.
    public static var queryHomeDir: Self { "queryHomeDirectory" }
    /// Querying the cache directory.
    public static var queryCacheDir: Self { "queryCacheDirectory" }
    /// Querying the temporary directory.
    public static var queryTempDir: Self { "queryTemporaryDirectory" }

    // Account and access-check operations

    /// Querying the account name for an identity.
    public static var queryAccountNameFromIdentity: Self { "queryAccountName" }
    /// Querying the identity for an account name.
    public static var queryIdentityFromName: Self { "queryIdentity" }
    /// Querying the identity of the current user or process.
    public static var queryCurrentIdentity: Self { "queryCurrentIdentity" }
    /// Evaluating the effective access mask for a Windows security descriptor.
    public static var queryEffectiveAccessMask: Self { "queryEffectiveAccessMask" }

}



extension PlatformError.Operation {

    private static func pathFields(
        _ path: FilePath,
        followSymlink: Bool = true,
        extra: [Field] = []
    ) -> [Field] {
        var fields = [Field(.path, .path(path))]
        fields.append(contentsOf: extra)
        if !followSymlink {
            fields.append(.init(.followSymlink, .bool(false)))
        }
        return fields
    }

    private static func handleFields(openedPath: FilePath?, extra: [Field] = []) -> [Field] {
        var fields = [Field]()
        if let openedPath {
            fields.append(.init(.openedPath, .path(openedPath)))
        }
        fields.append(contentsOf: extra)
        return fields
    }


    // MARK: - Path-based file system operations

    /// Operation of opening an item.
    public static func open(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .open, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of creating a file.
    public static func createFile(_ path: FilePath) -> Self {
        .init(name: .createFile, fields: [.init(.path, .path(path))])
    }

    /// Operation of creating a directory.
    public static func createDirectory(_ path: FilePath) -> Self {
        .init(name: .createDirectory, fields: [.init(.path, .path(path))])
    }

    /// Operation of creating a symbolic link.
    public static func createSymlink(linkPath: FilePath, dstPath: FilePath) -> Self {
        .init(name: .createSymlink, fields: [
            .init(.linkPath, .path(linkPath)),
            .init(.destinationPath, .path(dstPath)),
        ])
    }

    /// Operation of creating a hard link.
    public static func createHardLink(linkPath: FilePath, existingPath: FilePath) -> Self {
        .init(name: .createHardLink, fields: [
            .init(.linkPath, .path(linkPath)),
            .init(.existingPath, .path(existingPath)),
        ])
    }

    /// Operation of removing an item.
    public static func remove(_ path: FilePath) -> Self {
        .init(name: .remove, fields: [.init(.path, .path(path))])
    }

    /// Operation of moving an item.
    public static func move(srcPath: FilePath, dstPath: FilePath) -> Self {
        .init(name: .move, fields: [
            .init(.sourcePath, .path(srcPath)),
            .init(.destinationPath, .path(dstPath)),
        ])
    }

    /// Operation of copying an item.
    public static func copy(srcPath: FilePath, dstPath: FilePath) -> Self {
        .init(name: .copy, fields: [
            .init(.sourcePath, .path(srcPath)),
            .init(.destinationPath, .path(dstPath)),
        ])
    }

    /// Operation of recursively copying a directory.
    public static func recursiveCopy(srcRootPath: FilePath, dstRootPath: FilePath) -> Self {
        .init(name: .recursiveCopy, fields: [
            .init(.sourcePath, .path(srcRootPath)),
            .init(.destinationPath, .path(dstRootPath)),
        ])
    }

    /// Operation of reading the direct target of a symbolic link.
    public static func readSymlink(_ path: FilePath) -> Self {
        .init(name: .readSymlink, fields: [.init(.path, .path(path))])
    }

    /// Operation of resolving the final target of a symbolic link recursively.
    public static func recursiveResolveSymlink(_ path: FilePath) -> Self {
        .init(name: .recursiveResolveSymlink, fields: [.init(.path, .path(path))])
    }

    /// Operation of reading the contents of a directory.
    public static func readDirectory(_ path: FilePath) -> Self {
        .init(name: .readDirectory, fields: [.init(.path, .path(path))])
    }


    // MARK: - Metadata operations (path-based and handle-based)

    /// Operation of fetching file information by path.
    public static func fetchFileInfo(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .fetchFileInfo, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of fetching file information through a handle.
    public static func fetchFileInfo(openedPath: FilePath?) -> Self {
        .init(name: .fetchFileInfo, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of fetching the file kind through a handle.
    public static func fetchFileKind(openedPath: FilePath?) -> Self {
        .init(name: .fetchFileKind, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of fetching timestamps through a handle.
    public static func fetchTimes(openedPath: FilePath?) -> Self {
        .init(name: .fetchTimes, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of updating timestamps by path.
    public static func setTimes(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .setTimes, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of updating timestamps through a handle.
    public static func setTimes(openedPath: FilePath?) -> Self {
        .init(name: .setTimes, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of fetching platform file attributes through a handle.
    public static func fetchAttributes(openedPath: FilePath?) -> Self {
        .init(name: .fetchAttributes, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of updating platform file attributes by path.
    public static func setAttributes(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .setAttributes, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of updating platform file attributes through a handle.
    public static func setAttributes(openedPath: FilePath?) -> Self {
        .init(name: .setAttributes, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of fetching Linux inode flags by path.
    public static func fetchInodeFlags(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .fetchInodeFlags, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of fetching Linux inode flags through a handle.
    public static func fetchInodeFlags(openedPath: FilePath?) -> Self {
        .init(name: .fetchInodeFlags, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of updating Linux inode flags by path.
    public static func setInodeFlags(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .setInodeFlags, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of updating Linux inode flags through a handle.
    public static func setInodeFlags(openedPath: FilePath?) -> Self {
        .init(name: .setInodeFlags, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of checking access permissions for an item by path.
    public static func checkAccess(
        _ path: FilePath,
        accessMode: AccessCheckMode? = nil,
        followSymlink: Bool = true
    ) -> Self {
        let extra = accessMode.map { [Field(.accessCheckMode, .string($0.description))] } ?? []
        return .init(name: .checkAccess, fields: pathFields(path, followSymlink: followSymlink, extra: extra))
    }

    /// Operation of fetching POSIX permissions by path.
    public static func fetchPosixPermissions(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .fetchPosixPermissions, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of fetching POSIX permissions through a handle.
    public static func fetchPosixPermissions(openedPath: FilePath?) -> Self {
        .init(name: .fetchPosixPermissions, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of updating POSIX permissions by path.
    public static func setPosixPermissions(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .setPosixPermissions, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of updating POSIX permissions through a handle.
    public static func setPosixPermissions(openedPath: FilePath?) -> Self {
        .init(name: .setPosixPermissions, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of fetching the owner and group of an item by path.
    public static func fetchOwner(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .fetchOwner, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of fetching the owner and group of an item through a handle.
    public static func fetchOwner(openedPath: FilePath?) -> Self {
        .init(name: .fetchOwner, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of updating the owner and group of an item by path.
    public static func setOwner(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .setOwner, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of updating the owner and group of an item through a handle.
    public static func setOwner(openedPath: FilePath?) -> Self {
        .init(name: .setOwner, fields: handleFields(openedPath: openedPath))
    }

    #if canImport(WinSDK)
    /// Operation of fetching Windows security information by path.
    public static func fetchSecurityInfo(
        _ path: FilePath,
        members: WindowsSecurityInfoMembers? = nil,
        followSymlink: Bool = true
    ) -> Self {
        let extra = members.map { [Field(.securityInfoMembers, .string($0.description))] } ?? []
        return .init(name: .fetchSecurityInfo, fields: pathFields(path, followSymlink: followSymlink, extra: extra))
    }

    /// Operation of fetching Windows security information through a handle.
    public static func fetchSecurityInfo(
        openedPath: FilePath?,
        members: WindowsSecurityInfoMembers? = nil
    ) -> Self {
        let extra = members.map { [Field(.securityInfoMembers, .string($0.description))] } ?? []
        return .init(name: .fetchSecurityInfo, fields: handleFields(openedPath: openedPath, extra: extra))
    }
    #else
    /// Operation of fetching Windows security information by path.
    public static func fetchSecurityInfo(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .fetchSecurityInfo, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of fetching Windows security information through a handle.
    public static func fetchSecurityInfo(openedPath: FilePath?) -> Self {
        .init(name: .fetchSecurityInfo, fields: handleFields(openedPath: openedPath))
    }
    #endif

    /// Operation of updating Windows security information by path.
    public static func setSecurityInfo(_ path: FilePath, followSymlink: Bool = true) -> Self {
        .init(name: .setSecurityInfo, fields: pathFields(path, followSymlink: followSymlink))
    }

    /// Operation of updating Windows security information through a handle.
    public static func setSecurityInfo(openedPath: FilePath?) -> Self {
        .init(name: .setSecurityInfo, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of reading a single extended attribute by path.
    public static func fetchExtendedAttribute(
        _ path: FilePath,
        attributeName: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) -> Self {
        .init(
            name: .fetchExtendedAttribute,
            fields: pathFields(
                path,
                followSymlink: followSymlink,
                extra: [.init(.extendedAttributeName, .string(attributeName.description))]
            )
        )
    }

    /// Operation of reading a single extended attribute through a handle.
    public static func fetchExtendedAttribute(
        openedPath: FilePath?,
        attributeName: PlatformExtendedAttributeName
    ) -> Self {
        .init(
            name: .fetchExtendedAttribute,
            fields: handleFields(
                openedPath: openedPath,
                extra: [.init(.extendedAttributeName, .string(attributeName.description))]
            )
        )
    }

    /// Operation of setting an extended attribute by path.
    public static func setExtendedAttribute(
        _ path: FilePath,
        attributeName: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) -> Self {
        .init(
            name: .setExtendedAttribute,
            fields: pathFields(
                path,
                followSymlink: followSymlink,
                extra: [.init(.extendedAttributeName, .string(attributeName.description))]
            )
        )
    }

    /// Operation of setting an extended attribute through a handle.
    public static func setExtendedAttribute(
        openedPath: FilePath?,
        attributeName: PlatformExtendedAttributeName
    ) -> Self {
        .init(
            name: .setExtendedAttribute,
            fields: handleFields(
                openedPath: openedPath,
                extra: [.init(.extendedAttributeName, .string(attributeName.description))]
            )
        )
    }

    /// Operation of removing an extended attribute by path.
    public static func removeExtendedAttribute(
        _ path: FilePath,
        attributeName: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) -> Self {
        .init(
            name: .removeExtendedAttribute,
            fields: pathFields(
                path,
                followSymlink: followSymlink,
                extra: [.init(.extendedAttributeName, .string(attributeName.description))]
            )
        )
    }

    /// Operation of removing an extended attribute through a handle.
    public static func removeExtendedAttribute(
        openedPath: FilePath?,
        attributeName: PlatformExtendedAttributeName
    ) -> Self {
        .init(
            name: .removeExtendedAttribute,
            fields: handleFields(
                openedPath: openedPath,
                extra: [.init(.extendedAttributeName, .string(attributeName.description))]
            )
        )
    }

    /// Operation of listing extended attribute names by path.
    public static func listExtendedAttributeNames(
        _ path: FilePath,
        scope: ExtendedAttributeScope? = nil,
        followSymlink: Bool = true
    ) -> Self {
        let extra = scope.map { [Field(.extendedAttributeScope, .string($0.description))] } ?? []
        return .init(
            name: .listExtendedAttributeNames,
            fields: pathFields(path, followSymlink: followSymlink, extra: extra)
        )
    }

    /// Operation of listing extended attribute names through a handle.
    public static func listExtendedAttributeNames(
        openedPath: FilePath?,
        scope: ExtendedAttributeScope? = nil
    ) -> Self {
        let extra = scope.map { [Field(.extendedAttributeScope, .string($0.description))] } ?? []
        return .init(
            name: .listExtendedAttributeNames,
            fields: handleFields(openedPath: openedPath, extra: extra)
        )
    }

    /// Operation of reading multiple extended attributes by path.
    public static func fetchExtendedAttributes(
        _ path: FilePath,
        scope: ExtendedAttributeScope? = nil,
        followSymlink: Bool = true
    ) -> Self {
        let extra = scope.map { [Field(.extendedAttributeScope, .string($0.description))] } ?? []
        return .init(
            name: .fetchExtendedAttributes,
            fields: pathFields(path, followSymlink: followSymlink, extra: extra)
        )
    }

    /// Operation of reading multiple extended attributes through a handle.
    public static func fetchExtendedAttributes(
        openedPath: FilePath?,
        scope: ExtendedAttributeScope? = nil
    ) -> Self {
        let extra = scope.map { [Field(.extendedAttributeScope, .string($0.description))] } ?? []
        return .init(
            name: .fetchExtendedAttributes,
            fields: handleFields(openedPath: openedPath, extra: extra)
        )
    }


    // MARK: - Handle I/O operations

    /// Operation of reading from a file handle.
    public static func readHandle(openedPath: FilePath?, offset: Int64? = nil) -> Self {
        let extra = offset.map { [Field(.offset, .int($0))] } ?? []
        return .init(name: .readHandle, fields: handleFields(openedPath: openedPath, extra: extra))
    }

    /// Operation of writing to a file handle.
    public static func writeHandle(openedPath: FilePath?, offset: Int64? = nil) -> Self {
        let extra = offset.map { [Field(.offset, .int($0))] } ?? []
        return .init(name: .writeHandle, fields: handleFields(openedPath: openedPath, extra: extra))
    }

    /// Operation of closing a file handle.
    public static func closeHandle(openedPath: FilePath?) -> Self {
        .init(name: .closeHandle, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of seeking the pointer of a file handle.
    public static func seekHandle(
        openedPath: FilePath?,
        offset: Int64? = nil,
        origin: SeekOrigin? = nil
    ) -> Self {
        var extra = [Field]()
        if let offset {
            extra.append(.init(.offset, .int(offset)))
        }
        if let origin {
            extra.append(.init(.seekOrigin, .string(origin.description)))
        }
        return .init(name: .seekHandle, fields: handleFields(openedPath: openedPath, extra: extra))
    }

    /// Operation of reading the current offset of the pointer of a file handle.
    public static func readHandleOffset(openedPath: FilePath?) -> Self {
        .init(name: .readHandleOffset, fields: handleFields(openedPath: openedPath))
    }

    /// Operation of resizing a file through a file handle.
    public static func resizeHandle(openedPath: FilePath?, size: Int64? = nil) -> Self {
        let extra = size.map { [Field(.size, .int($0))] } ?? []
        return .init(name: .resizeHandle, fields: handleFields(openedPath: openedPath, extra: extra))
    }

    /// Operation of synchronizing a file with the device through a file handle.
    public static func syncHandle(openedPath: FilePath?) -> Self {
        .init(name: .syncHandle, fields: handleFields(openedPath: openedPath))
    }


    // MARK: - Common path queries

    /// Operation of getting the current working directory.
    public static var queryCurrentWorkingDir: Self { .init(name: .queryCurrentWorkingDir) }

    /// Operation of getting the executable path.
    public static var queryExecutablePath: Self { .init(name: .queryExecutablePath) }

    /// Operation of getting the home directory.
    public static var queryHomeDir: Self { .init(name: .queryHomeDir) }

    /// Operation of getting the cache directory.
    public static var queryCacheDir: Self { .init(name: .queryCacheDir) }

    /// Operation of getting the temporary directory.
    public static var queryTempDir: Self { .init(name: .queryTempDir) }


    // MARK: - Account and access-check operations

    /// Operation of getting the account name for an identity.
    public static func queryAccountNameFromIdentity(_ identity: PlatformIdentity) -> Self {
        .init(name: .queryAccountNameFromIdentity, fields: [.init(.identity, .string(identity.description))])
    }

    /// Operation of getting the identity for an account name.
    public static func queryIdentityFromName(_ accountName: String) -> Self {
        .init(name: .queryIdentityFromName, fields: [.init(.accountName, .string(accountName))])
    }

    /// Operation of getting the current identity.
    public static var queryCurrentIdentity: Self { .init(name: .queryCurrentIdentity) }

    /// Operation of evaluating the effective access mask for a specific identity against a Windows security descriptor.
    public static func queryEffectiveAccessMask(for identity: PlatformIdentity) -> Self {
        .init(name: .queryEffectiveAccessMask, fields: [.init(.identity, .string(identity.description))])
    }

    /// Operation of evaluating the effective access mask for the current process token against a Windows security descriptor.
    public static var queryEffectiveAccessMaskForCurrentProcess: Self {
        .init(name: .queryEffectiveAccessMask, fields: [.init(.forCurrentProcess, .bool(true))])
    }

}
