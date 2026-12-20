#if !canImport(WinSDK)
import SystemPackage
import FileSystemCore



extension CopyItemHandler {

    static func makeTmpFile(
        baseOn resolvedItemName: ResolvedItemName,
        permissions: FilePermissions?
    ) throws(LowLevelError) -> TmpItemResult<UnsafeSystemHandle> {

        return try withTmpItemName(baseOn: resolvedItemName) { tmpPath, parentDirHandle throws(LowLevelError) in
            try UnsafeSystemHandle.posixOpen(
                at: tmpPath,
                relativeTo: parentDirHandle,
                access: .writeOnly,
                flags: [.create, .exclusiveCreate, symlinkItselfFlags],
                creationPermissions: permissions ?? [.ownerReadWrite, .groupRead, .otherRead]
            )
        }

    }


    static func makeTmpSymlink(baseOn resolvedItemName: ResolvedItemName, target: FilePath) throws(LowLevelError) -> TmpItemResult<Void> {
        return try withTmpItemName(baseOn: resolvedItemName) { tmpPath, parentDirHandle throws(LowLevelError) in
            if let parentDirHandle {
                try InternalFS.symlinkat(dstPath: target, linkDirHandle: parentDirHandle, linkRelativePath: tmpPath)
            } else {
                try InternalFS.symlink(dstPath: target, linkPath: tmpPath)
            }
        }
    }


    static func makeDir(at resolvedItemName: ResolvedItemName, permissions: FilePermissions?) throws(LowLevelError) {
        if let dirHandle = resolvedItemName.dirHandle {
            try InternalFS.mkdirat(dir: dirHandle, relativePath: resolvedItemName.path, permissions: permissions)
        } else {
            try InternalFS.mkdir(at: resolvedItemName.path, permissions: permissions)
        }
    }


    static func unlinkItem(at resolvedItemName: ResolvedItemName) throws(LowLevelError) {
        switch resolvedItemName {
            case .fullPath(let path):
                try InternalFS.unlink(fileAt: path)
            case .dirRelative(let name, let parentHandle):
                try InternalFS.unlinkat(dir: parentHandle, relativePath: .init(root: nil, components: name))
        }
    }

}

#endif
