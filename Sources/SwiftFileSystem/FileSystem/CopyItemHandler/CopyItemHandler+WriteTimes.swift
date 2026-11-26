import FileSystemCore
import SystemPackage
import PlatformCLib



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


    #if !canImport(WinSDK) && !canImport(Darwin)
    mutating func writeCachedFileTimes(
        forItemAt resolvedItemName: ResolvedItemName,
        cachedAttrs: borrowing CachedCopySrcItemAttrs,
        ignoringErrorIf ignorePredicate: (LowLevelError) -> Bool = { _ in false }
    ) throws(RecursiveCopyAbortError) {
        do {
            if let dirHandle = resolvedItemName.dirHandle {
                try InternalFS.setTimes(
                    forDescendantAt: resolvedItemName.path, inDir: dirHandle,
                    access: cachedAttrs.accessTime, 
                    modification: cachedAttrs.modificationTime, 
                    creation: cachedAttrs.creationTime, 
                    followSymlink: false
                )
            } else {
                try InternalFS.setTimes(
                    forItemAt: resolvedItemName.path, 
                    access: cachedAttrs.accessTime, 
                    modification: cachedAttrs.modificationTime, 
                    creation: cachedAttrs.creationTime, 
                    followSymlink: false
                )
            }
        } catch where ignorePredicate(error) {
            // ignored
        } catch {
            try errorCollector.handleError(error, operation: .copyTimes)
        }
    }
    #endif


    /// Writes the access time cached for a source in `srcBasicInfo` back through `handle`, ignoring errors. The source
    /// is read again first: the time goes back only to the item it was cached from, and only when its access time has
    /// moved since, as each write pushes the change time on Linux and on Windows, where an indexed file is then read
    /// again by Windows Search, which pushes its access time. A source whose identifier or access time cannot be read
    /// back is written to regardless.
    static func restoreSrcAccessTime(forHandle handle: borrowing UnsafeSystemHandle, srcBasicInfo: FileInfo) {
        #if canImport(WinSDK)
        let identifier = try? handle.identifier()
        let accessTime = try? handle.times().lastAccess
        #else
        let currentInfo = try? handle.info()
        let identifier = currentInfo?.fileIdentifier
        let accessTime = currentInfo?.times.lastAccess
        #endif
        guard srcAccessTimeNeedsRestore(srcBasicInfo: srcBasicInfo, identifier: identifier, accessTime: accessTime) else {
            return
        }
        try? handle.setTimes(access: srcBasicInfo.times.lastAccess, modification: nil)
    }


    #if !canImport(WinSDK)
    /// Writes the access time cached for a source in `srcBasicInfo` back to the item at `resolvedItemName` without
    /// following it, ignoring errors, as ``restoreSrcAccessTime(forHandle:srcBasicInfo:)`` does through a handle: for a
    /// symbolic link, which the copy reads without opening it. The item is looked up by name to be read again and
    /// again to be written, so an item put there in between can get the time.
    static func restoreSrcAccessTime(forItemAt resolvedItemName: ResolvedItemName, srcBasicInfo: FileInfo) {
        let currentInfo = (try? posixStat(forItemAt: resolvedItemName)).map(FileInfo.init(stat:))
        let needsRestore = srcAccessTimeNeedsRestore(
            srcBasicInfo: srcBasicInfo,
            identifier: currentInfo?.fileIdentifier,
            accessTime: currentInfo?.times.lastAccess
        )
        guard needsRestore else { return }
        try? setTimes(for: resolvedItemName, access: srcBasicInfo.times.lastAccess, modification: nil, creation: nil)
    }
    #endif


    /// Whether the source read back as `identifier` and `accessTime`, `nil` where they cannot be read, is to get the
    /// access time cached in `srcBasicInfo` back: unless it is another item or its access time has not moved.
    fileprivate static func srcAccessTimeNeedsRestore(
        srcBasicInfo: FileInfo,
        identifier: FileIdentifier?,
        accessTime: FileTimeSpec?
    ) -> Bool {
        if let identifier, identifier != srcBasicInfo.fileIdentifier { return false }
        if let accessTime, accessTime == srcBasicInfo.times.lastAccess { return false }
        return true
    }


    static func setTimes(
        for itemName: ResolvedItemName, 
        access: FileTimeSpec?, 
        modification: FileTimeSpec?, 
        creation: FileTimeSpec?
    ) throws(LowLevelError) {
        if let parentHandle = itemName.dirHandle {
            #if canImport(WinSDK)
            try parentHandle
                .reOpen(at: itemName.path, withAccess: .writeAttributes, openOptions: .openReparsePoint)
                .setTimes(access: access, modification: modification, creation: creation)
            #else
            try InternalFS.setTimes(
                forDescendantAt: itemName.path, inDir: parentHandle,
                access: access, modification: modification, creation: creation, followSymlink: false
            )
            #endif
        } else {
            try InternalFS.setTimes(forItemAt: itemName.path, access: access, modification: modification, creation: creation, followSymlink: false)
        }
    }

}
