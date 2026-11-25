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
