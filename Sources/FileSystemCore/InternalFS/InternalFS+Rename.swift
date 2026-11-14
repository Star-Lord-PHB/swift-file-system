import PlatformCLib
import SystemPackage


extension InternalFS {

    package static func rename(
        itemAt srcPath: FilePath,
        to dstPath: FilePath,
        replace: Bool = true
    ) throws(LowLevelError) {

        #if canImport(WinSDK)
        try windowsRename(itemAt: srcPath, to: dstPath, replace: replace)
        #elseif canImport(Darwin)
        try darwinRename(itemAt: srcPath, to: dstPath, replace: replace)
        #elseif os(FreeBSD) || os(OpenBSD)
        try bsdRename(itemAt: srcPath, to: dstPath, replace: replace)
        #else
        try linuxRename(itemAt: srcPath, to: dstPath, replace: replace)
        #endif

    }


    #if !canImport(WinSDK)
    package static func renameat(
        existingDirHandle: UnsafeUnownedSystemHandle,
        existingRelativePath: FilePath,
        newDirHandle: UnsafeUnownedSystemHandle,
        newRelativePath: FilePath
    ) throws(LowLevelError) {
        try execThrowingCFunction {
            existingRelativePath.withPlatformString { existingPtr in 
                newRelativePath.withPlatformString { newPtr in 
                    PlatformCLib.renameat(
                        existingDirHandle.unsafeRawHandle, existingPtr, newDirHandle.unsafeRawHandle, newPtr
                    )
                }
            }
        }
    }
    #endif

}



#if canImport(WinSDK)

extension InternalFS {

    private static func windowsRename(
        itemAt srcPath: FilePath,
        to dstPath: FilePath,
        replace: Bool
    ) throws(LowLevelError) {

        let srcHandle = try UnsafeSystemHandle.open(
            at: srcPath, 
            openOptions: .init(
                access: .none, 
                creation: .never, 
                followSymlink: false, 
                platformOpenFlagsDiff: .inserted(.windows.backupSemantics), 
                windowsExtraAccess: [.delete, .readAttributes], 
                windowsShareMode: [.read, .write, .delete]
            )
        )

        if srcHandle.volumeSupportPosixUnlinkRename() {
            try srcHandle.posixSemanticRename(to: dstPath, replace: replace)
        } else {
            try srcHandle.rename(to: dstPath, replace: replace)
        }

    }

}

#else

extension InternalFS {

    #if canImport(Darwin)

    private static func darwinRename(
        itemAt srcPath: FilePath,
        to dstPath: FilePath,
        replace: Bool
    ) throws(LowLevelError) {

        let flags = replace ? UInt32(0) : UInt32(RENAME_EXCL)

        try execThrowingCFunction {
            srcPath.withPlatformString { srcPtr in
                dstPath.withPlatformString { dstPtr in
                    renamex_np(srcPtr, dstPtr, flags)
                }
            }
        }

    }

    #elseif os(FreeBSD) || os(OpenBSD)

    private static func bsdRename(
        itemAt srcPath: FilePath,
        to dstPath: FilePath,
        replace: Bool
    ) throws(LowLevelError) {

        // use manual check and rename to simulate no-replace behaviour

        var itemExists: Bool {
            var stat = stat()
            return dstPath.withPlatformString { pathPtr in
                lstat(pathPtr, &stat) == 0
            }
        }

        if !replace && itemExists {
            throw .init(kind: .alreadyExists)
        }

        try execThrowingCFunction {
            srcPath.withPlatformString { srcPtr in
                dstPath.withPlatformString { dstPtr in
                    rename(srcPtr, dstPtr)
                }
            }
        }

    }

    #else

    private static func linuxRename(
        itemAt srcPath: FilePath,
        to dstPath: FilePath,
        replace: Bool
    ) throws(LowLevelError) {

        try execThrowingCFunction {
            srcPath.withPlatformString { srcPtr in
                dstPath.withPlatformString { dstPtr in
                    if replace {
                        PlatformCLib.renameat(AT_FDCWD, srcPtr, AT_FDCWD, dstPtr)
                    } else {
                        renameat2(AT_FDCWD, srcPtr, AT_FDCWD, dstPtr, UInt32(RENAME_NOREPLACE))
                    }
                }
            }
        }

    }

    #endif

}

#endif
