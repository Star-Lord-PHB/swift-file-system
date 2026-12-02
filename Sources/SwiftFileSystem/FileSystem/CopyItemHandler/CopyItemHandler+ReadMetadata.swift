import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// The identifier of a directory as the copy compares it with a copy root, to tell when the source and the
    /// destination meet: the enumeration of the source reaching the destination root, or the source root among the
    /// existing directories the copy merges or skips into.
    ///
    /// A file id of 0 is unknown, as a file system that cannot number its files may report it for all of them. On
    /// Windows FAT gives it to the root of a volume, which has no directory entry to be numbered from: there, a copy
    /// root that is the root of its volume, or of a share on a remote file system (`IsRootDirectory`), keeps it
    /// (`treatZeroFileIdAsValid`). No directory below a copy root is such a root.
    struct CheckedFileIdentifier {
        /// `nil` when unknown.
        let fileId: PlatformInteropTypes.FileId?
        let deviceId: PlatformInteropTypes.DeviceId
        /// `treatZeroFileIdAsValid` is only evaluated for a file id of 0.
        init(_ identifier: FileIdentifier, treatZeroFileIdAsValid: @autoclosure () -> Bool = false) {
            // Without treatZeroFileIdAsValid, a 0 fileId is treated as unknown.
            self.fileId = (identifier.fileId != 0 || treatZeroFileIdAsValid()) ? identifier.fileId : nil
            self.deviceId = identifier.deviceId
        }
        /// Whether `self` and `other` are known to identify the same directory: never when either file id is
        /// unknown, not even for `self` compared with itself.
        func isKnownSame(as other: CheckedFileIdentifier) -> Bool {
            // nil fileIds are not compared and always treated as different from any other fileId.
            guard let fileId, let otherFileId = other.fileId else { return false }
            return fileId == otherFileId && deviceId == other.deviceId
        }
    }

    /// What the copy reads of an item first: its kind, identifier, times and attributes, and on POSIX its mode and its
    /// owner and group, which come with the same `stat`. The copy decides from it what to do with the
    /// item, and writes back the access time of a source from it. For a source, ``CachedCopySrcItemAttrs`` completes it
    /// with what the platform reads apart.
    struct BasicInfo {

        let info: FileInfo
        #if !canImport(WinSDK)
        /// The mode, with its special bits.
        let permissions: FilePermissions
        let ownership: PosixOwnership
        #endif

        var type: FileKind { info.type }
        var identifier: FileIdentifier { info.fileIdentifier }
        var times: FileTimes { info.times }
        var attributes: PlatformFileAttributes { info.attributes }

        #if canImport(WinSDK)
        init(info: FileInfo) {
            self.info = info
        }
        #else
        init(stat: PlatformInteropTypes.Stat) {
            self.info = .init(stat: stat)
            self.permissions = .init(rawValue: stat.st_mode & 0o7777)
            self.ownership = .init(stat: stat)
        }
        #endif

    }

    /// The attributes of a source item as the copy is to write them: its ``BasicInfo``, completed with what the
    /// platform reads apart (``completeSrcAttrsForCopy(_:forHandle:)``). A member not selected in `membersToWrite` is
    /// left out.
    struct CachedCopySrcItemAttrs: ~Copyable {

        let basicInfo: BasicInfo
        let membersToWrite: FileOperationOptions.MetadataCopyOptions

        var type: FileKind { basicInfo.type }

        var accessTime: FileTimeSpec? {
            membersToWrite.contains(.timestamps) ? basicInfo.times.lastAccess : nil
        }
        var modificationTime: FileTimeSpec? {
            membersToWrite.contains(.timestamps) ? basicInfo.times.lastModification : nil
        }
        var creationTime: FileTimeSpec? {
            membersToWrite.contains(.timestamps) ? basicInfo.times.creation : nil
        }

        #if os(Linux) || os(Android)
        // on Linux, inode flags are read apart, and are not available for symlinks
        let attributes: LinuxInodeFlags?
        #else
        // on other platforms, file flags come with the basic info
        var attributes: PlatformFileAttributes? {
            membersToWrite.contains(.attributes) ? basicInfo.attributes : nil
        }
        #endif

        #if canImport(WinSDK)
        /// The security descriptor of the source, when ``FileOperationOptions/MetadataCopyOptions/permissions`` is
        /// selected: what the DACL rules work from. It may hold the owner and group as well, which are never written
        /// from it.
        let securityDescriptor: WindowsRawSecurityDescriptor?
        /// The owner and group of the source, when ``FileOperationOptions/MetadataCopyOptions/ownership`` is selected,
        /// they could be read and the volume of the source stores them. Kept apart from ``securityDescriptor``, whose
        /// presence tells whether the permissions are copied.
        let ownership: WindowsOwnership
        var sdView: WindowsRawSecurityDescriptor.View? {
            switch securityDescriptor {
                case .some(let sd): return sd.view
                case .none: return nil
            }
        }
        /// The extended attributes of the item. Only read when they are to be copied, and `nil` as well when the
        /// item has none.
        let extendedAttributes: OpaqueExtendedAttributeList?
        #else
        /// The mode of the source with its special bits, when ``FileOperationOptions/MetadataCopyOptions/permissions``
        /// is selected.
        var permission: FilePermissions? {
            membersToWrite.contains(.permissions) ? basicInfo.permissions : nil
        }
        /// The owner and group of the source, when ``FileOperationOptions/MetadataCopyOptions/ownership`` is
        /// selected.
        var ownership: PosixOwnership? {
            membersToWrite.contains(.ownership) ? basicInfo.ownership : nil
        }
        #endif


        /// Nothing beyond `basicInfo`. On Darwin and the BSDs that is all there is to read. On Linux and Android, an
        /// item without its inode flags: not selected, not read, or a link, which has none. Everywhere, what a skipped
        /// directory keeps (`membersToWrite` empty).
        init(basicInfo: BasicInfo, membersToWrite: FileOperationOptions.MetadataCopyOptions) {
            self.basicInfo = basicInfo
            self.membersToWrite = membersToWrite
            #if canImport(WinSDK)
            self.securityDescriptor = nil
            self.ownership = .init()
            self.extendedAttributes = nil
            #elseif os(Linux) || os(Android)
            self.attributes = nil
            #endif
        }


        #if os(Linux) || os(Android)
        init(
            basicInfo: BasicInfo,
            attributes: LinuxInodeFlags?,
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = basicInfo
            self.attributes = membersToWrite.contains(.attributes) ? attributes : nil
            self.membersToWrite = membersToWrite
        }
        #elseif canImport(WinSDK)
        init(
            basicInfo: BasicInfo,
            securityDescriptor: consuming WindowsRawSecurityDescriptor?,
            ownership: WindowsOwnership,
            extendedAttributes: consuming OpaqueExtendedAttributeList?,
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = basicInfo
            self.securityDescriptor = membersToWrite.contains(.permissions) ? securityDescriptor : nil
            self.ownership = membersToWrite.contains(.ownership) ? ownership : .init()
            self.extendedAttributes = membersToWrite.contains(.extendedAttributes) ? extendedAttributes : nil
            self.membersToWrite = membersToWrite
        }
        #endif

        // MARK: TODO: add platform specific extended attributes if necessary
    }

}



extension CopyItemHandler {

    static func type(of itemName: ResolvedItemName) throws(LowLevelError) -> FileKind {
        if let parentDirHandle = itemName.dirHandle {
            #if canImport(WinSDK)
            return try parentDirHandle
                .reOpen(at: itemName.path, withAccess: .readAttributes, openOptions: .openReparsePoint)
                .type()
            #else
            return try InternalFS.getInfo(forDescendantAt: itemName.path, inDir: parentDirHandle, followSymlink: false).type
            #endif
        } else {
            return try InternalFS.type(ofItemAt: itemName.path)
        }
    }


    /// The ``BasicInfo`` of the item `handle` refers to.
    static func basicInfo(forHandle handle: borrowing UnsafeSystemHandle) throws(LowLevelError) -> BasicInfo {
        #if canImport(WinSDK)
        return .init(info: try handle.info())
        #else
        return .init(stat: try handle.fstat())
        #endif
    }


    /// The ``BasicInfo`` of the item at `itemName`, without following it: on POSIX from a `stat` by name, on Windows
    /// through a handle opened for it with `FILE_READ_ATTRIBUTES` and no right asked for best effort: relative to its
    /// parent, or by path with `SYNCHRONIZE` as well and backup semantics, so that a directory opens too.
    static func basicInfo(forItemAt itemName: ResolvedItemName) throws(LowLevelError) -> BasicInfo {
        #if canImport(WinSDK)
        let handle = try openHandleBestEffort(forItemAt: itemName, requiredAccess: .readAttributes, followSymlink: false, isDir: true)
        return try basicInfo(forHandle: handle)
        #else
        if let parentHandle = itemName.dirHandle {
            return .init(stat: try InternalFS.fstatat(dir: parentHandle, relativePath: itemName.path, followSymlink: false))
        } else {
            return .init(stat: try InternalFS.ulstat(itemName.path))
        }
        #endif
    }


    /// Reads the ``BasicInfo`` of the source item `handle` refers to. Returns `nil`, once the error is reported
    /// (``RecursiveCopyResult/ItemOperation/getSrcMetadata``), when it cannot be read: the item is then left out.
    mutating func getSrcBasicInfo(forHandle handle: borrowing UnsafeSystemHandle) throws(RecursiveCopyAbortError) -> BasicInfo? {
        return try errorCollector.execute(operation: .getSrcMetadata) {
            try Self.basicInfo(forHandle: handle)
        }
    }


    /// Reads the ``BasicInfo`` of the source item at `resolvedItemName`, without following it, as
    /// ``getSrcBasicInfo(forHandle:)`` does through a handle.
    mutating func getSrcBasicInfo(forItemAt resolvedItemName: ResolvedItemName) throws(RecursiveCopyAbortError) -> BasicInfo? {
        return try errorCollector.execute(operation: .getSrcMetadata) {
            try Self.basicInfo(forItemAt: resolvedItemName)
        }
    }


    /// Completes `basicInfo`, read through `handle`, into the attributes of the source item as the copy is to write
    /// them, reading through the same handle what the selected metadata needs besides: on Windows the security
    /// descriptor (the permissions, the owner and group) and the extended attributes, on Linux and Android the inode
    /// flags. A member that cannot be read is reported with its own operation and left out: the item is still copied.
    ///
    /// A regular file or a link is completed once the check of its destination has passed, so an item left as it is,
    /// or that fails before, has only its basic info read. A directory is completed before it is created or entered,
    /// which needs it.
    mutating func completeSrcAttrsForCopy(
        _ basicInfo: BasicInfo,
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> CachedCopySrcItemAttrs {

        #if canImport(WinSDK)

        let securityResult = try readWindowsSrcSecurityForCopy(forHandle: handle)
        let extendedAttributes = try getWindowsExtendedAttributes(forHandle: handle)

        return .init(
            basicInfo: basicInfo,
            securityDescriptor: securityResult.sd,
            ownership: securityResult.ownership,
            extendedAttributes: extendedAttributes,
            membersToWrite: options.metadataCopyOptions
        )

        #elseif os(Linux) || os(Android)

        if options.metadataCopyOptions.contains(.attributes) {
            do {
                return .init(basicInfo: basicInfo, attributes: try handle.inodeFlags(), membersToWrite: options.metadataCopyOptions)
            } catch let error where error.kind == .unsupported {
                // ignored
            } catch {
                try errorCollector.handleError(error, operation: .copyFlags)
            }
        }
        return .init(basicInfo: basicInfo, membersToWrite: options.metadataCopyOptions)

        #else

        return .init(basicInfo: basicInfo, membersToWrite: options.metadataCopyOptions)

        #endif

    }


    #if !canImport(WinSDK)
    /// Completes `basicInfo`, read by name from the item at `resolvedItemName`, as
    /// ``completeSrcAttrsForCopy(_:forHandle:)`` does through a handle. On Linux and Android, the inode flags of a
    /// directory or a regular file are read through an open of their own: a link has none, and a special file is not
    /// opened, as a fifo would block the open.
    mutating func completeSrcAttrsForCopy(
        _ basicInfo: BasicInfo,
        forItemAt resolvedItemName: ResolvedItemName
    ) throws(RecursiveCopyAbortError) -> CachedCopySrcItemAttrs {

        #if os(Linux) || os(Android)

        if options.metadataCopyOptions.contains(.attributes), basicInfo.type == .regular || basicInfo.type == .directory {
            do {
                let flags: LinuxInodeFlags
                if let dirHandle = resolvedItemName.dirHandle {
                    let handle = try dirHandle.openDescendant(at: resolvedItemName.path, options: .init(access: .readOnly, followSymlink: false))
                    flags = try handle.inodeFlags()
                    try handle.close()
                } else {
                    flags = try InternalFS.readInodeFlags(forItemAt: resolvedItemName.path, followSymlink: false)
                }
                return .init(basicInfo: basicInfo, attributes: flags, membersToWrite: options.metadataCopyOptions)
            } catch let error where error.kind == .unsupported {
                // ignored
            } catch {
                try errorCollector.handleError(error, operation: .copyFlags)
            }
        }
        return .init(basicInfo: basicInfo, membersToWrite: options.metadataCopyOptions)

        #else

        return .init(basicInfo: basicInfo, membersToWrite: options.metadataCopyOptions)

        #endif

    }
    #endif

}
