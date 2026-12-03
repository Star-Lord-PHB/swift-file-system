import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    #if !os(Linux) && !os(Android)
    fileprivate var writableAttributes: PlatformFileAttributes {
        #if canImport(WinSDK)
        // ARCHIVE is left out on purpose: the system manages it on the copy.
        return [.windows.isReadOnly, .windows.isHidden, .windows.isSystem, .windows.isTemporary, .windows.isNotContentIndexed]
        #elseif canImport(Darwin)
        // SF_ARCHIVED is left out on purpose: the copy has not been archived.
        // SF_NOUNLINK is left out as copyfile does: the kernel may set it on the copy.
        return [
            .darwin.noDump, .darwin.isUserImmutable, .darwin.isUserAppendOnly, .darwin.isOpaque, .darwin.isHidden, 
            .darwin.isSystemImmutable, .darwin.isSystemAppendOnly
        ]
        #elseif os(FreeBSD)
        // SF_ARCHIVED is left out on purpose: the copy has not been archived.
        return [
            .freebsd.noDump, .freebsd.isUserImmutable, .freebsd.isUserAppendOnly, .freebsd.userNoUnlink, 
            .freebsd.isHidden, .freebsd.isReadOnly, .freebsd.isSystem, .freebsd.isSystemImmutable,
            .freebsd.isSystemAppendOnly, .freebsd.systemNoUnlink
        ]
        #elseif os(OpenBSD)
        // SF_ARCHIVED is left out on purpose: the copy has not been archived.
        return [
            .openbsd.noDump, .openbsd.isUserImmutable, .openbsd.isUserAppendOnly,
            .openbsd.isSystemImmutable, .openbsd.isSystemAppendOnly
        ]
        #else
        return []
        #endif
    }
    fileprivate var privilegeRequiredWritableAttributes: PlatformFileAttributes {
        #if canImport(WinSDK)
        return []
        #elseif canImport(Darwin)
        return [.darwin.isSystemImmutable, .darwin.isSystemAppendOnly]
        #elseif os(FreeBSD)
        return [.freebsd.isSystemImmutable, .freebsd.isSystemAppendOnly, .freebsd.systemNoUnlink]
        #elseif os(OpenBSD)
        return [.openbsd.isSystemImmutable, .openbsd.isSystemAppendOnly]
        #else
        return []
        #endif
    }
    fileprivate var nonPrivilegedWritableAttributes: PlatformFileAttributes {
        return writableAttributes.subtracting(privilegeRequiredWritableAttributes)
    }
    #else
    fileprivate var writableAttributes: LinuxInodeFlags {
        return [.noDump, .noAtime, .synchronousUpdates, .dirSync, .topDirectory, .noTail, .immutable, .appendOnly]
    }
    fileprivate var privilegeRequiredWritableAttributes: LinuxInodeFlags {
        return [.immutable, .appendOnly]
    }
    fileprivate var nonPrivilegedWritableAttributes: LinuxInodeFlags {
        return writableAttributes.subtracting(privilegeRequiredWritableAttributes)
    }
    #endif


    mutating func writeFileAttributes(
        forHandle handle: borrowing UnsafeSystemHandle, 
        srcMetadata: borrowing SrcMetadata,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do throws(LowLevelError) {
            #if os(Linux) || os(Android)
            if let flags = srcMetadata.attributes {
                let originalFlags = try handle.inodeFlags()
                do {
                    let flagsToWrite = [flags.intersection(writableAttributes), originalFlags.subtracting(writableAttributes)] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { return }
                    try handle.setInodeFlags(flagsToWrite)
                    return
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [
                        flags.intersection(nonPrivilegedWritableAttributes), originalFlags.subtracting(nonPrivilegedWritableAttributes)
                    ] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { throw error }
                    try handle.setInodeFlags(flagsToWrite)
                    throw error
                }
            }
            #else
            if let attributes = srcMetadata.attributes {
                let originalAttributes = try handle.attributes()
                if originalAttributes == attributes { return }
                do {
                    let attributesToWrite = [
                        attributes.intersection(writableAttributes), originalAttributes.subtracting(writableAttributes)
                    ] as PlatformFileAttributes
                    if attributesToWrite == originalAttributes { return }
                    try handle.setAttributes(attributesToWrite)
                    return
                } catch {
                    #if !canImport(WinSDK)
                    if error.kind != .unsupported && error.systemCode != .operationNotPermitted {
                        throw error
                    }
                    #endif
                    let attributesToWrite = [
                        attributes.intersection(nonPrivilegedWritableAttributes), originalAttributes.subtracting(nonPrivilegedWritableAttributes)
                    ] as PlatformFileAttributes
                    if attributesToWrite == originalAttributes { throw error }
                    try handle.setAttributes(attributesToWrite)
                    throw error
                }
            }
            #endif
        } catch where error.kind == .unsupported || ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyAttributes)
        }
    }


    #if !canImport(WinSDK) && !canImport(Darwin)
    mutating func writeFileAttributes(
        forItemAt resolvedItemName: ResolvedItemName,
        srcMetadata: borrowing SrcMetadata,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {

        #if os(FreeBSD) || os(OpenBSD)
        func setAttributes(_ attributes: PlatformFileAttributes) throws(LowLevelError) {
            if let dirHandle = resolvedItemName.dirHandle {
                try InternalFS.setAttributes(forDescendantAt: resolvedItemName.path, inDir: dirHandle, attributes: attributes, followSymlink: false)
            } else {
                try InternalFS.setAttributes(forItemAt: resolvedItemName.path, attributes: attributes, followSymlink: false)
            }
        }
        #endif

        do throws(LowLevelError) {
            #if os(FreeBSD) || os(OpenBSD)
            if let attributes = srcMetadata.attributes {
                let originalAttributes = if let dirHandle = resolvedItemName.dirHandle {
                    .init(rawValue: try InternalFS.fstatat(dir: dirHandle, relativePath: resolvedItemName.path, followSymlink: false).st_attributes)
                } else {
                    try InternalFS.getAttributes(forItemAt: resolvedItemName.path, followSymlink: false)
                } as PlatformFileAttributes
                if originalAttributes == attributes { return }
                do {
                    let attributesToWrite = [
                        attributes.intersection(writableAttributes), originalAttributes.subtracting(writableAttributes)
                    ] as PlatformFileAttributes
                    if attributesToWrite == originalAttributes { return }
                    try setAttributes(attributesToWrite)
                    return
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let attributesToWrite = [
                        attributes.intersection(nonPrivilegedWritableAttributes), originalAttributes.subtracting(nonPrivilegedWritableAttributes)
                    ] as PlatformFileAttributes
                    if attributesToWrite == originalAttributes { throw error }
                    try setAttributes(attributesToWrite)
                    throw error
                }
            }
            #else
            if let flags = srcMetadata.attributes {
                let handle = try Self.openHandle(forItemAt: resolvedItemName, access: .readOnly, followSymlink: false)
                let originalFlags = try handle.inodeFlags()
                if originalFlags == flags { return }
                do {
                    let flagsToWrite = [flags.intersection(writableAttributes), originalFlags.subtracting(writableAttributes)] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { return }
                    try handle.setInodeFlags(flagsToWrite)
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [
                        flags.intersection(nonPrivilegedWritableAttributes), originalFlags.subtracting(nonPrivilegedWritableAttributes)
                    ] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { throw error }
                    try handle.setInodeFlags(flagsToWrite)
                    throw error
                }
                try handle.close()
            }
            #endif
        } catch let error where error.kind == .unsupported || ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyAttributes)
        }

    }
    #endif

}
