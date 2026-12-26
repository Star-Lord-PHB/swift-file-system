#if canImport(WinSDK)

import PlatformCLib
import SystemPackage



extension InternalFS {

    // Queries the size in bytes of the `FILE_FULL_EA_INFORMATION` chain for the item at `path`.
    package static func getExtendedAttributesSize(
        forItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> UInt32 {
        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: [],
            flags: [.backupSemantics, followSymlink ? [] : .openReparsePoint]
        )
        let size = try handle.extendedAttributesSize()
        try handle.close()
        return size
    }

    // Reads every extended attribute of the item at `path` into a `WindowsRawExtendedAttributeList`.
    package static func getExtendedAttributes(
        forItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> WindowsRawExtendedAttributeList {
        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .readExtendedAttrs,
            flags: [.backupSemantics, followSymlink ? [] : .openReparsePoint]
        )
        let list = try handle.extendedAttributes()
        try handle.close()
        return list
    }

    // Reads every extended attribute of the item at `path` into a temporary buffer and passes a view to `body`.
    package static func withExtendedAttributes<R: ~Copyable>(
        forItemAt path: FilePath,
        followSymlink: Bool,
        _ body: (WindowsRawExtendedAttributeList.View) -> R
    ) throws(LowLevelError) -> R {
        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .readExtendedAttrs,
            flags: [.backupSemantics, followSymlink ? [] : .openReparsePoint]
        )
        let result = try handle.withExtendedAttributesList(body)
        try handle.close()
        return result
    }

    // Writes a `FILE_FULL_EA_INFORMATION` chain to the item at `path`. An empty view is a no-op.
    package static func setExtendedAttributes(
        forItemAt path: FilePath,
        with list: WindowsRawExtendedAttributeList.View,
        followSymlink: Bool
    ) throws(LowLevelError) {
        guard !list.isEmpty else { return }
        let handle = try UnsafeSystemHandle.win32CreateFile(
            at: path,
            access: .writeExtendedAttrs,
            flags: [.backupSemantics, followSymlink ? [] : .openReparsePoint]
        )
        try handle.setExtendedAttributes(list)
        try handle.close()
    }

    // Writes a `FILE_FULL_EA_INFORMATION` chain to the item at `path`. An empty list is a no-op.
    package static func setExtendedAttributes(
        forItemAt path: FilePath,
        with list: borrowing WindowsRawExtendedAttributeList,
        followSymlink: Bool
    ) throws(LowLevelError) {
        try setExtendedAttributes(forItemAt: path, with: list.view, followSymlink: followSymlink)
    }

}

#endif
