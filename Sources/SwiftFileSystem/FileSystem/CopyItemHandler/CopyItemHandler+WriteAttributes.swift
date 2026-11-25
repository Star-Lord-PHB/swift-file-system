import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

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


    #if !canImport(WinSDK) && !canImport(Darwin)
    mutating func writeCachedItemFlags(
        forItemAt resolvedItemName: ResolvedItemName,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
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
            if let attributes = cachedAttrs.attributes {
                let originalAttributes = if let dirHandle = resolvedItemName.dirHandle {
                    .init(rawValue: try InternalFS.fstatat(dir: dirHandle, relativePath: resolvedItemName.path, followSymlink: false).st_flags)
                } else {
                    try InternalFS.getAttributes(forItemAt: resolvedItemName.path, followSymlink: false)
                } as PlatformFileAttributes
                if originalAttributes == attributes { return }
                do {
                    let flagsToWrite = [attributes.intersection(writableFlags), originalAttributes.subtracting(writableFlags)] as PlatformFileAttributes
                    if flagsToWrite == originalAttributes { return }
                    try setAttributes(flagsToWrite)
                    return
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [
                        attributes.intersection(nonPrivilegedWritableFlags), originalAttributes.subtracting(nonPrivilegedWritableFlags)
                    ] as PlatformFileAttributes
                    if flagsToWrite == originalAttributes { throw error }
                    try setAttributes(flagsToWrite)
                    throw error
                }
            }
            #else
            if let flags = cachedAttrs.attributes {
                let handle = try Self.openHandle(for: resolvedItemName, access: .readOnly, followSymlink: false)
                let originalFlags = try handle.inodeFlags()
                if originalFlags == flags { return }
                do {
                    let flagsToWrite = [flags.intersection(writableFlags), originalFlags.subtracting(writableFlags)] as LinuxInodeFlags
                    if flagsToWrite == originalFlags { return }
                    try handle.setInodeFlags(flagsToWrite)
                } catch where error.kind == .unsupported || error.systemCode == .operationNotPermitted {
                    let flagsToWrite = [
                        flags.intersection(nonPrivilegedWritableFlags), originalFlags.subtracting(nonPrivilegedWritableFlags)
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
            try errorCollector.handleError(error, operation: .copyFlags)
        }

    }
    #endif

}
