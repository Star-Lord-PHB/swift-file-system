import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {    

    struct CachedCopySrcItemAttrs: ~Copyable {

        let basicInfo: FileInfo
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
        // on Linux, inode flags are not available for symlinks
        let attributes: LinuxInodeFlags?
        #else
        // on other platforms, file flags should always be available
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
        let permission: FilePermissions?
        /// The owner and group of the source, when ``FileOperationOptions/MetadataCopyOptions/ownership`` is
        /// selected.
        let ownership: PosixOwnership?
        #endif


        init(basicInfo: FileInfo, membersToWrite: FileOperationOptions.MetadataCopyOptions) {
            self.basicInfo = basicInfo
            self.membersToWrite = membersToWrite
            #if canImport(WinSDK)
            self.securityDescriptor = nil
            self.ownership = .init()
            self.extendedAttributes = nil
            #else
            self.permission = nil
            self.ownership = nil
            #endif
            #if os(Linux) || os(Android)
            self.attributes = nil
            #endif
        }


        #if os(Linux) || os(Android)
        init(
            stat: PlatformInteropTypes.Stat, 
            attributes: LinuxInodeFlags?, 
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = .init(stat: stat)
            self.attributes = membersToWrite.contains(.attributes) ? attributes : nil
            self.permission = membersToWrite.contains(.permissions) ? .init(rawValue: stat.st_mode & 0o7777) : nil
            self.ownership = membersToWrite.contains(.ownership) ? .init(stat: stat) : nil
            self.membersToWrite = membersToWrite
        }
        #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        init(
            stat: PlatformInteropTypes.Stat, 
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = .init(stat: stat)
            self.permission = membersToWrite.contains(.permissions) ? .init(rawValue: stat.st_mode & 0o7777) : nil
            self.ownership = membersToWrite.contains(.ownership) ? .init(stat: stat) : nil
            self.membersToWrite = membersToWrite
        }
        #elseif canImport(WinSDK)
        init(
            info: FileInfo,
            securityDescriptor: consuming WindowsRawSecurityDescriptor?,
            ownership: WindowsOwnership,
            extendedAttributes: consuming OpaqueExtendedAttributeList?,
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = info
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

    #if !canImport(WinSDK)
    static func posixStat(forItemAt itemName: ResolvedItemName) throws(LowLevelError) -> PlatformInteropTypes.Stat {
        if let parentHandle = itemName.dirHandle {
            return try InternalFS.fstatat(dir: parentHandle, relativePath: itemName.path, followSymlink: false)
        } else {
            return try InternalFS.ulstat(itemName.path)
        }
    }
    #endif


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


    mutating func cacheItemAttrsForCopy(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> CachedCopySrcItemAttrs? {

        #if canImport(WinSDK)

        let info = try errorCollector.execute(operation: .getSrcMetadata) {
            try handle.info()
        }
        guard let info else { return nil }

        let securityResult = try readWindowsSrcSecurityForCopy(forHandle: handle)
        let extendedAttributes = try getWindowsExtendedAttributes(forHandle: handle)

        return .init(
            info: info,
            securityDescriptor: securityResult.sd,
            ownership: securityResult.ownership,
            extendedAttributes: extendedAttributes,
            membersToWrite: options.metadataCopyOptions
        )

        #else 

        let stat = try errorCollector.execute(operation: .getSrcMetadata) {
            try handle.fstat()
        }
        guard let stat else { return nil }

        #if os(Linux) || os(Android)

        do {
            if options.metadataCopyOptions.contains(.attributes) {
                let flags = try handle.inodeFlags()
                return .init(stat: stat, attributes: flags, membersToWrite: options.metadataCopyOptions)
            } else {
                return .init(stat: stat, attributes: nil, membersToWrite: options.metadataCopyOptions)
            }
        } catch let error where error.kind == .unsupported {
            return .init(stat: stat, attributes: nil, membersToWrite: options.metadataCopyOptions)
        } catch {
            try errorCollector.handleError(error, operation: .copyFlags)
            return .init(stat: stat, attributes: nil, membersToWrite: options.metadataCopyOptions)
        }

        #else

        return .init(stat: stat, membersToWrite: options.metadataCopyOptions)

        #endif

        #endif 

    }


    mutating func cacheItemAttrsForCopy(forItemAt resolvedItemName: ResolvedItemName) throws(RecursiveCopyAbortError) -> CachedCopySrcItemAttrs? {

        #if canImport(WinSDK)

        let handle: UnsafeSystemHandle
        do {
            handle = try Self.openHandleBestEffort(
                forItemAt: resolvedItemName,
                requiredAccess: .readAttributes,
                bestEffortAccess: [.readControl, .readExtentedAttrs],
                followSymlink: false,
                isDir: true
            )
        } catch {
            try errorCollector.handleError(error, operation: .getSrcMetadata)
            return nil
        }

        return try cacheItemAttrsForCopy(forHandle: handle)

        #else 

        let stat = try errorCollector.execute(operation: .getSrcMetadata) {
            try Self.posixStat(forItemAt: resolvedItemName)
        }
        guard let stat else { return nil }

        #if os(Linux) || os(Android)

        do {
            // Reading inode flags requires opening the item. Only regular files and directories
            // qualify: symlinks have no flags, and special files (a fifo would block the open)
            // are reported as unsupported before their flags could matter.
            let kind = FileKind(mode: stat.st_mode)
            var flags: LinuxInodeFlags? = nil
            if options.metadataCopyOptions.contains(.attributes), kind == .regular || kind == .directory {
                if let dirHandle = resolvedItemName.dirHandle {
                    let handle = try dirHandle.openDescendant(at: resolvedItemName.path, options: .init(access: .readOnly, followSymlink: false))
                    flags = try handle.inodeFlags()
                    try handle.close()
                } else {
                    flags = try InternalFS.readInodeFlags(forItemAt: resolvedItemName.path, followSymlink: false)
                }
            }
            return .init(stat: stat, attributes: flags, membersToWrite: options.metadataCopyOptions)
        } catch let error where error.kind == .unsupported {
            return .init(stat: stat, attributes: nil, membersToWrite: options.metadataCopyOptions)
        } catch {
            try errorCollector.handleError(error, operation: .copyFlags)
            return .init(stat: stat, attributes: nil, membersToWrite: options.metadataCopyOptions)
        }

        #else

        return .init(stat: stat, membersToWrite: options.metadataCopyOptions)

        #endif

        #endif

    }

}
