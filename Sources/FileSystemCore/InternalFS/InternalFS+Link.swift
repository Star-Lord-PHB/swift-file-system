import PlatformCLib
import SystemPackage



extension InternalFS {

    package static func link(existingPath: FilePath, newPath: FilePath) throws(LowLevelError) {

        #if canImport(WinSDK)

        try execThrowingCFunction {
            existingPath.withPlatformString { existingPtr in 
                newPath.withPlatformString { newPtr in 
                    CreateHardLinkW(newPtr, existingPtr, nil)
                }
            }
        }

        #else 

        try execThrowingCFunction {
            existingPath.withPlatformString { existingPtr in 
                newPath.withPlatformString { newPtr in 
                    PlatformCLib.linkat(AT_FDCWD, existingPtr, AT_FDCWD, newPtr, 0)
                }
            }
        }

        #endif

    }


    #if !canImport(WinSDK)
    package static func linkat(
        existingDirHandle: UnsafeUnownedSystemHandle,
        existingRelativePath: FilePath,
        newDirHandle: UnsafeUnownedSystemHandle,
        newRelativePath: FilePath
    ) throws(LowLevelError) {

        precondition(existingRelativePath.isRelative, "The path must be relative.")
        precondition(newRelativePath.isRelative, "The path must be relative.")

        var flags = 0 as Int32
        #if os(Linux) || os(Android)
        if existingRelativePath.isEmpty { flags |= AT_EMPTY_PATH }
        #endif

        try execThrowingCFunction {
            existingRelativePath.withPlatformString { existingPtr in 
                newRelativePath.withPlatformString { newPtr in 
                    PlatformCLib.linkat(
                        existingDirHandle.unsafeRawHandle, existingPtr, 
                        newDirHandle.unsafeRawHandle, newPtr, flags
                    )
                }
            }
        }

    }
    #endif
    

    package static func unlink(fileAt path: FilePath) throws(LowLevelError) {

        #if canImport(WinSDK)

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                DeleteFileW(pathPtr)
            }
        }

        #else 

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                PlatformCLib.unlink(pathPtr)
            }
        }

        #endif

    }


    #if !canImport(WinSDK)
    /// `unlinkat(2)`: removes a non-directory, or with `removeDir` an empty directory (`AT_REMOVEDIR`), at
    /// `relativePath` under the directory of `dirHandle`.
    package static func unlinkat(
        dir dirHandle: UnsafeUnownedSystemHandle, 
        relativePath: FilePath,
        removeDir: Bool = false
    ) throws(LowLevelError) {

        precondition(relativePath.isRelative, "The path must be relative.")

        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in 
                PlatformCLib.unlinkat(dirHandle.unsafeRawHandle, pathPtr, removeDir ? AT_REMOVEDIR : 0)
            }
        }

    }
    #endif


    package static func rmdir(at path: FilePath) throws(LowLevelError) {

        #if canImport(WinSDK)

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                RemoveDirectoryW(pathPtr)
            }
        }

        #else 

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                PlatformCLib.rmdir(pathPtr)
            }
        }

        #endif

    }


    /// Removes a file, a symlink or an empty directory without probing its type first.
    ///
    /// Windows has no `remove(3)`: `DeleteFileW` is tried first and, since it answers
    /// `ERROR_ACCESS_DENIED` for any directory (directory symlinks and junctions included),
    /// `RemoveDirectoryW` is tried on that failure. When the second call answers
    /// `ERROR_DIRECTORY` the item is not a directory after all, so the original `DeleteFileW`
    /// failure (a read-only file, a missing delete permission) is the one reported.
    package static func remove(itemAt path: FilePath) throws(LowLevelError) {

        #if canImport(WinSDK)

        do {
            try unlink(fileAt: path)
        } catch let unlinkError where unlinkError.kind == .permissionDenied {
            do {
                try rmdir(at: path)
            } catch let rmdirError where rmdirError.systemCode == .invalidDirectoryName {
                throw unlinkError
            }
        }

        #else 

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                PlatformCLib.remove(pathPtr)
            }
        }

        #endif

    }

}
