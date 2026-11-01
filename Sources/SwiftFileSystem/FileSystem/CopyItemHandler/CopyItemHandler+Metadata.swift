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
        let securityDescriptor: WindowsSelfRelativeSecurityDescriptor?
        var sdView: WindowsSecurityDescriptorView? {
            switch securityDescriptor {
                case .some(let sd): return sd.view
                case .none: return nil
            }
        }
        /// The extended attributes of the item. Only read when they are to be copied, and `nil` as well when the
        /// item has none.
        let extendedAttributes: OpaqueExtendedAttributeList?
        #else
        let permission: FilePermissions?
        #endif


        #if os(Linux) || os(Android)
        init(
            stat: PlatformInteropTypes.Stat, 
            attributes: LinuxInodeFlags?, 
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = .init(stat: stat)
            self.attributes = membersToWrite.contains(.attributes) ? attributes : nil
            self.permission = membersToWrite.contains(.permissions) ? .init(rawValue: stat.st_mode & 0o7777) : nil
            self.membersToWrite = membersToWrite
        }
        #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        init(
            stat: PlatformInteropTypes.Stat, 
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = .init(stat: stat)
            self.permission = membersToWrite.contains(.permissions) ? .init(rawValue: stat.st_mode & 0o7777) : nil
            self.membersToWrite = membersToWrite
        }
        #elseif canImport(WinSDK)
        init(
            info: FileInfo,
            securityDescriptor: consuming WindowsSelfRelativeSecurityDescriptor?,
            extendedAttributes: consuming OpaqueExtendedAttributeList?,
            membersToWrite: FileOperationOptions.MetadataCopyOptions
        ) {
            self.basicInfo = info
            self.securityDescriptor = membersToWrite.contains(.permissions) ? securityDescriptor : nil
            self.extendedAttributes = membersToWrite.contains(.extendedAttributes) ? extendedAttributes : nil
            self.membersToWrite = membersToWrite
        }
        #endif

        // MARK: TODO: add platform specific extended attributes if necessary
    }


    #if canImport(WinSDK)
    typealias PlatformPermissions = WindowsAbsoluteSecurityDescriptor
    #else
    typealias PlatformPermissions = FilePermissions
    #endif


    enum ItemFinalPermissions: ~Copyable {
        case finalized(PlatformPermissions?)
        case inheritanceFinalized(PlatformPermissions?)
        case none
        case some(PlatformPermissions)
        case recovery(PlatformPermissions)
        case recoveryWithInheritanceFinalized(PlatformPermissions)
        var isInheritanceFinalized: Bool {
            switch self {
                case .finalized: return true
                case .inheritanceFinalized: return true
                case .recoveryWithInheritanceFinalized: return true
                default: return false
            }
        }
        var hasPermissionsToWrite: Bool {
            switch self {
                case .some: return true
                case .recovery: return true
                case .inheritanceFinalized(.some): return true
                case .recoveryWithInheritanceFinalized: return true
                default: return false
            }
        }
        #if canImport(WinSDK)
        var finalPermissions: WindowsSecurityDescriptorView? {
            @_lifetime(borrow self)
            get {
                switch self {
                    case .finalized(.some(let permissions)): return _overrideLifetime(permissions.view, borrowing: self)
                    case .finalized(.none): return nil
                    case .inheritanceFinalized(.some(let permissions)): return _overrideLifetime(permissions.view, borrowing: self)
                    case .inheritanceFinalized(.none): return nil
                    case .recovery(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .recoveryWithInheritanceFinalized(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .some(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .none: return nil
                }
            }
        }
        #endif
        init(_ permissions: consuming PlatformPermissions?, isFinalized: Bool = false, isInheritanceFinalized: Bool = false, isRecovery: Bool = false) {
            switch consume permissions {
                case .some(let permissions) where isFinalized: self = .finalized(permissions)
                case .some(let permissions) where isRecovery && isInheritanceFinalized: self = .recoveryWithInheritanceFinalized(permissions)
                case .some(let permissions) where isRecovery: self = .recovery(permissions)
                case .some(let permissions) where isInheritanceFinalized: self = .inheritanceFinalized(permissions)
                case .some(let permissions): self = .some(permissions)
                case .none where isFinalized: self = .finalized(nil)
                case .none where isInheritanceFinalized: self = .inheritanceFinalized(nil)
                case .none: self = .none
            }
        }
    }

}



extension CopyItemHandler {

    mutating func cacheItemAttrsForCopy(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> CachedCopySrcItemAttrs? {

        #if canImport(WinSDK)

        let info = try errorCollector.execute(operation: .getSrcMetadata) {
            try handle.info()
        }
        guard let info else { return nil }

        var sdMembers = [] as FileOperationOptions.WindowsSecurityInfoMembers
        if options.metadataCopyOptions.contains(.permissions) {
            sdMembers.insert(.dacl)
        }
        // if options.metadataCopyOptions.contains(.ownership) {
        //     sdMembers.insert([.owner, .group])
        // }
        let sd = if !sdMembers.isEmpty {
            try errorCollector.execute(operation: .copyPermissions) {
                if options.windowsPreserveExactDacl {
                    try handle.kernelObjectSecurity(sdMembers)
                } else {
                    try handle.securityInfo(sdMembers)
                }
            }
        } else {
            nil as WindowsSelfRelativeSecurityDescriptor?
        }

        // A source on a file system without extended attributes has none; any other failure is reported and the
        // copy goes on without them.
        let extendedAttributes: OpaqueExtendedAttributeList?
        if options.metadataCopyOptions.contains(.extendedAttributes) {
            do {
                extendedAttributes = try getWindowsExtendedAttributes(forHandle: handle)
            } catch where error.kind == .unsupported {
                extendedAttributes = nil
            } catch {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                extendedAttributes = nil
            }
        } else {
            extendedAttributes = nil
        }

        return .init(
            info: info,
            securityDescriptor: sd,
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


    mutating func cacheItemAttrsForCopy(forItemAt itemRelativePath: FilePath) throws(RecursiveCopyAbortError) -> CachedCopySrcItemAttrs? {

        let path = srcAbsolutePath(of: itemRelativePath)

        #if canImport(WinSDK)

        let info = try errorCollector.execute(operation: .getSrcMetadata) {
            try InternalFS.getInfo(forItemAt: path, followSymlink: false)
        }
        guard let info else { return nil }

        var sdMembers = [] as FileOperationOptions.WindowsSecurityInfoMembers
        if options.metadataCopyOptions.contains(.permissions) {
            sdMembers.insert(.dacl)
        }
        // if options.metadataCopyOptions.contains(.ownership) {
        //     sdMembers.insert([.owner, .group])
        // }
        let sd = if !sdMembers.isEmpty {
            try errorCollector.execute(operation: .copyPermissions) {
                if options.windowsPreserveExactDacl {
                    try InternalFS.getFileSecurity(forItemAt: path, members: sdMembers, followSymlink: false)
                } else {
                    try InternalFS.getSecurityInfo(forItemAt: path, members: sdMembers, followSymlink: false)
                }
            }
        } else {
            nil as WindowsSelfRelativeSecurityDescriptor?
        }

        // Reading the extended attributes requires opening the item. A source on a file system without them has
        // none; any other failure is reported and the copy goes on without them.
        let extendedAttributes: OpaqueExtendedAttributeList?
        if options.metadataCopyOptions.contains(.extendedAttributes) {
            do {
                let handle = try UnsafeSystemHandle.open(
                    at: path,
                    openOptions: .init(
                        access: .none,
                        followSymlink: false,
                        platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                        windowsExtraAccess: .readExtentedAttrs
                    )
                )
                extendedAttributes = try getWindowsExtendedAttributes(forHandle: handle)
            } catch where error.kind == .unsupported {
                extendedAttributes = nil
            } catch {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                extendedAttributes = nil
            }
        } else {
            extendedAttributes = nil
        }

        return .init(
            info: info,
            securityDescriptor: sd,
            extendedAttributes: extendedAttributes,
            membersToWrite: options.metadataCopyOptions
        )

        #else 

        let stat = try errorCollector.execute(operation: .getSrcMetadata) {
            try InternalFS.ulstat(path)
        }
        guard let stat else { return nil }

        #if os(Linux) || os(Android)

        do {
            // Reading inode flags requires opening the item. Only regular files and directories
            // qualify: symlinks have no flags, and special files (a fifo would block the open)
            // are reported as unsupported before their flags could matter.
            let kind = FileKind(mode: stat.st_mode)
            let flags = if options.metadataCopyOptions.contains(.attributes), kind == .regular || kind == .directory {
                try InternalFS.readInodeFlags(forItemAt: path, followSymlink: false)
            } else {
                nil as LinuxInodeFlags?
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



extension CopyItemHandler {

    mutating func writeCachedFileTimes(
        forHandle handle: borrowing UnsafeSystemHandle, 
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do {
            try handle.setTimes(
                access: cachedAttrs.accessTime, 
                modification: cachedAttrs.modificationTime, 
                creation: cachedAttrs.creationTime
            )
        } catch where ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyTimes)
        }
    }


    #if canImport(WinSDK)
    /// Writes the cached extended attributes, skipped silently when the destination file system has none.
    mutating func writeCachedExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle,
        cachedAttrs: borrowing CachedCopySrcItemAttrs
    ) throws(RecursiveCopyAbortError) {
        switch cachedAttrs.extendedAttributes {
            case .some(let extendedAttributes):
                do {
                    try setWindowsExtendedAttributes(forHandle: handle, with: extendedAttributes)
                } catch where error.kind == .unsupported {
                    // ignored
                } catch {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            case .none:
                break
        }
    }
    #endif


    #if !canImport(WinSDK)
    mutating func writeCachedPermissions(
        forHandle handle: borrowing UnsafeSystemHandle, 
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do {
            if let permissions = cachedAttrs.permission {
                try handle.setPosixPermissions(permissions)
            }
        } catch where ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyPermissions)
        }
    }


    mutating func writeCachedPermissions(
        forItemAt path: FilePath,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do {
            if let permissions = cachedAttrs.permission {
                try InternalFS.setPosixPermissions(forItemAt: path, permissions: permissions, followSymlink: false)
            }
        } catch where ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyPermissions)
        }
    }
    #endif


    #if !os(Linux) && !os(Android)
    fileprivate var writableFlags: PlatformFileAttributes {
        #if canImport(WinSDK)
        // ARCHIVE is left out on purpose: the system manages it on the copy.
        return [.windows.isReadOnly, .windows.isHidden, .windows.isSystem, .windows.isTemporary, .windows.isNotContentIndexed]
        #elseif canImport(Darwin)
        return [
            .darwin.noDump, .darwin.isUserImmutable, .darwin.isUserAppendOnly, .darwin.isOpaque, .darwin.isHidden, 
            .darwin.isArchived, .darwin.isSystemImmutable, .darwin.isSystemAppendOnly, .darwin.systemNoUnlink
        ]
        #elseif os(FreeBSD)
        return [
            .freebsd.noDump, .freebsd.isUserImmutable, .freebsd.isUserAppendOnly, .freebsd.userNoUnlink, 
            .freebsd.isHidden, .freebsd.isReadOnly, .freebsd.isSystem, .freebsd.isArchived, .freebsd.isSystemImmutable,
            .freebsd.isSystemAppendOnly, .freebsd.systemNoUnlink
        ]
        #elseif os(OpenBSD)
        return [
            .openbsd.noDump, .openbsd.isUserImmutable, .openbsd.isUserAppendOnly, .openbsd.isArchived, 
            .openbsd.isSystemImmutable, .openbsd.isSystemAppendOnly
        ]
        #else
        return []
        #endif
    }
    fileprivate var privilegeRequiredWritableFlags: PlatformFileAttributes {
        #if canImport(WinSDK)
        return []
        #elseif canImport(Darwin)
        return [.darwin.isArchived, .darwin.isSystemImmutable, .darwin.isSystemAppendOnly, .darwin.systemNoUnlink]
        #elseif os(FreeBSD)
        return [.freebsd.isArchived, .freebsd.isSystemImmutable, .freebsd.isSystemAppendOnly, .freebsd.systemNoUnlink]
        #elseif os(OpenBSD)
        return [.openbsd.isArchived, .openbsd.isSystemImmutable, .openbsd.isSystemAppendOnly]
        #else
        return []
        #endif
    }
    fileprivate var nonPrivilegedWritableFlags: PlatformFileAttributes {
        return writableFlags.subtracting(privilegeRequiredWritableFlags)
    }
    #else
    fileprivate var writableFlags: LinuxInodeFlags {
        return [.noDump, .noAtime, .synchronousUpdates, .dirSync, .topDirectory, .noTail, .immutable, .appendOnly]
    }
    fileprivate var privilegeRequiredWritableFlags: LinuxInodeFlags {
        return [.immutable, .appendOnly]
    }
    fileprivate var nonPrivilegedWritableFlags: LinuxInodeFlags {
        return writableFlags.subtracting(privilegeRequiredWritableFlags)
    }
    #endif


    mutating func writeCachedItemFlags(
        forHandle handle: borrowing UnsafeSystemHandle, 
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do throws(LowLevelError) {
            #if os(Linux) || os(Android)
            if let flags = cachedAttrs.attributes {
                let originalFlags = try handle.inodeFlags()
                do {
                    let flagsToWrite = [flags.intersection(writableFlags), originalFlags.subtracting(writableFlags)] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { return }
                    try handle.setInodeFlags(flagsToWrite)
                    return
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [flags.intersection(nonPrivilegedWritableFlags), originalFlags.subtracting(nonPrivilegedWritableFlags)] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { throw error }
                    try handle.setInodeFlags(flagsToWrite)
                    throw error
                }
            }
            #else
            if let attributes = cachedAttrs.attributes {
                let originalAttributes = try handle.attributes()
                if originalAttributes == attributes { return }
                do {
                    let flagsToWrite = [attributes.intersection(writableFlags), originalAttributes.subtracting(writableFlags)] as PlatformFileAttributes
                    if flagsToWrite == originalAttributes { return }
                    try handle.setAttributes([attributes.intersection(writableFlags), originalAttributes.subtracting(writableFlags)])
                    return
                } catch {
                    #if !canImport(WinSDK)
                    if error.kind != .unsupported && error.systemCode != .operationNotPermitted {
                        throw error
                    }
                    #endif
                    let flagsToWrite = [
                        attributes.intersection(nonPrivilegedWritableFlags), originalAttributes.subtracting(nonPrivilegedWritableFlags)
                    ] as PlatformFileAttributes
                    if flagsToWrite == originalAttributes { throw error }
                    try handle.setAttributes([
                        attributes.intersection(nonPrivilegedWritableFlags), 
                        originalAttributes.subtracting(nonPrivilegedWritableFlags)
                    ])
                    throw error
                }
            }
            #endif
        } catch where error.kind == .unsupported || ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyFlags)
        }
    }

}




#if canImport(Darwin)
extension CopyItemHandler {

    mutating func copyDarwinExtendedAttrs(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) {
        guard options.metadataCopyOptions.contains(.extendedAttributes) else { return }
        do throws(LowLevelError) {
            try execThrowingCFunction {
                fcopyfile(srcHandle.unsafeRawHandle, dstHandle.unsafeRawHandle, nil, UInt32(COPYFILE_XATTR))
            }
        } catch {
            try errorCollector.handleError(error, operation: .copyExtendedAttributes)
        }
    }

    mutating func copyDarwinACL(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) {
        guard options.metadataCopyOptions.contains([.darwinACL, .permissions]) else { return }
        do throws(LowLevelError) {
            try execThrowingCFunction {
                fcopyfile(srcHandle.unsafeRawHandle, dstHandle.unsafeRawHandle, nil, UInt32(COPYFILE_ACL))
            }
        } catch {
            try errorCollector.handleError(error, operation: .copyDarwinACL)
        }
    }

}
#endif



#if !canImport(WinSDK) && !canImport(Darwin)
// Posix platforms beside Darwin does not have standard support for opening handles for symlinks, these
// path-based helpers are used for such situations.
extension CopyItemHandler {

    mutating func writeCachedFileTimes(
        forItemAt path: FilePath, 
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do {
            try InternalFS.setTimes(
                forItemAt: path, 
                access: cachedAttrs.accessTime, 
                modification: cachedAttrs.modificationTime, 
                creation: cachedAttrs.creationTime, 
                followSymlink: false
            )
        } catch where ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyTimes)
        }
    }


    mutating func writeCachedItemFlags(
        forItemAt path: FilePath, 
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do throws(LowLevelError) {
            #if os(FreeBSD) || os(OpenBSD)
            if let attributes = cachedAttrs.attributes {
                let originalAttributes = try InternalFS.getAttributes(forItemAt: path, followSymlink: false)
                if originalAttributes == attributes { return }
                do {
                    let flagsToWrite = [attributes.intersection(writableFlags), originalAttributes.subtracting(writableFlags)] as PlatformFileAttributes
                    if flagsToWrite == originalAttributes { return }
                    try InternalFS.setAttributes(
                        forItemAt: path, 
                        attributes: flagsToWrite, 
                        followSymlink: false
                    )
                    return
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [
                        attributes.intersection(nonPrivilegedWritableFlags), originalAttributes.subtracting(nonPrivilegedWritableFlags)
                    ] as PlatformFileAttributes
                    if flagsToWrite == originalAttributes { throw error }
                    try InternalFS.setAttributes(
                        forItemAt: path, 
                        attributes: flagsToWrite,
                        followSymlink: false
                    )
                    throw error
                }
            }
            #else
            if let flags = cachedAttrs.attributes {
                let originalFlags = try InternalFS.readInodeFlags(forItemAt: path, followSymlink: false)
                if originalFlags == flags { return }
                do {
                    let flagsToWrite = [flags.intersection(writableFlags), originalFlags.subtracting(writableFlags)] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { return }
                    try InternalFS.setInodeFlags(
                        forItemAt: path, 
                        flags: flagsToWrite,
                        followSymlink: false
                    )
                    return
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [
                        flags.intersection(nonPrivilegedWritableFlags), originalFlags.subtracting(nonPrivilegedWritableFlags)
                    ] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { throw error }
                    try InternalFS.setInodeFlags(
                        forItemAt: path, 
                        flags: flagsToWrite,
                        followSymlink: false
                    )
                    throw error
                }
            }
            #endif
        } catch let error where error.kind == .unsupported || ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyFlags)
        }
    }

}
#endif
