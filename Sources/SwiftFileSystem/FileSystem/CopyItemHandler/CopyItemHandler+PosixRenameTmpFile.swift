#if !canImport(WinSDK)

import FileSystemCore
import SystemPackage
import PlatformCLib


extension CopyItemHandler {


    enum PosixRenameResult {
        case success
        case srcNotDeleted(LowLevelError)
        case failure(LowLevelError)
    }


    static func renameTmpFile(at srcName: ResolvedItemName, to dstName: ResolvedItemName, replace: Bool) -> PosixRenameResult {
        switch (srcName, dstName) {
            case (.fullPath(let srcPath), .fullPath(let dstPath)):
                return renameFile(at: srcPath, to: dstPath, replace: replace)
            case (.dirRelative(let srcName, let srcDirHandle), .dirRelative(let dstName, let dstDirHandle)):
                precondition(srcDirHandle.unsafeRawHandle == dstDirHandle.unsafeRawHandle, "srcName and dstName must be in the same directory")
                return renameFile(
                    at: .init(root: nil, components: srcName), to: .init(root: nil, components: dstName), 
                    inDir: srcDirHandle, 
                    replace: replace
                )
            default:
                preconditionFailure("srcName and dstName does not match in type")
        }
    }
    

    /// Rename a file from `srcPath` to `dstPath`. (Only for non-directory files)
    fileprivate static func renameFile(at srcPath: FilePath, to dstPath: FilePath, replace: Bool) -> PosixRenameResult {

        #if os(FreeBSD) || os(OpenBSD)

        if replace {
            do {
                try execThrowingCFunction {
                    srcPath.withPlatformString { srcPtr in
                        dstPath.withPlatformString { dstPtr in
                            rename(srcPtr, dstPtr)
                        }
                    }
                }
                return .success
            } catch {
                return .failure(error)
            }
        }

        var linked = false
        do {
            try InternalFS.link(existingPath: srcPath, newPath: dstPath)
            linked = true
        } 
        catch where error.kind == .unsupported {}
        catch {
            return .failure(error)
        }

        if linked {
            do {
                try InternalFS.unlink(fileAt: srcPath)
                return .success
            } catch {
                return .srcNotDeleted(error)
            }
        }

        #else

        do {
            try InternalFS.rename(itemAt: srcPath, to: dstPath, replace: replace)
            return .success
        } 
        catch where error.kind == .unsupported || error.systemCode == .invalidArgument {}
        catch {
            return .failure(error)
        }

        var linked = false
        do {
            try InternalFS.link(existingPath: srcPath, newPath: dstPath)
            linked = true
        } 
        catch where error.kind == .alreadyExists && replace {}
        catch where error.kind == .unsupported {}
        catch where error.systemCode == .operationNotPermitted || error.systemCode == .permissionDenied {
            // Linux Security Module may report EACCES on link syscall if not allowed by the security policy (e.g.: Android)
            #if !(os(Linux) || os(Android))
            return .failure(error)
            #endif
        }
        catch {
            return .failure(error)
        }

        if linked {
            do {
                try InternalFS.unlink(fileAt: srcPath)
                return .success
            } catch {
                return .srcNotDeleted(error)
            }
        }

        #endif

        if !replace {
            do {
                let _ = try UnsafeSystemHandle.posixOpen(
                    at: dstPath,
                    access: .readOnly,
                    flags: [.create, .exclusiveCreate, symlinkItselfFlags]
                )
            } catch {
                return .failure(error)
            }
        }

        do {
            try execThrowingCFunction {
                srcPath.withPlatformString { srcPtr in
                    dstPath.withPlatformString { dstPtr in
                        rename(srcPtr, dstPtr)
                    }
                }
            }
            return .success
        } catch {
            return .failure(error)
        }

    }


    fileprivate static func renameFile(at srcName: FilePath, to dstName: FilePath, inDir dirHandle: UnsafeUnownedSystemHandle, replace: Bool) -> PosixRenameResult {

        if replace {
            do {
                try InternalFS.renameat(
                    existingDirHandle: dirHandle, existingRelativePath: srcName, 
                    newDirHandle: dirHandle, newRelativePath: dstName
                )
                return .success
            } catch {
                return .failure(error)
            }
        }

        #if os(FreeBSD) || os(OpenBSD)

        var linked = false
        do {
            try InternalFS.linkat(
                existingDirHandle: dirHandle, existingRelativePath: srcName, 
                newDirHandle: dirHandle, newRelativePath: dstName
            )
            linked = true
        }
        catch where error.kind == .unsupported {}
        catch {
            return .failure(error)
        }

        if linked {
            do {
                try InternalFS.unlinkat(dir: dirHandle, relativePath: srcName)
                return .success
            } catch {
                return .srcNotDeleted(error)
            }
        }

        #else

        do {
            try execThrowingCFunction {
                srcName.withPlatformString { srcPtr in
                    dstName.withPlatformString { dstPtr in
                        #if canImport(Darwin)
                        renameatx_np(dirHandle.unsafeRawHandle, srcPtr, dirHandle.unsafeRawHandle, dstPtr, UInt32(RENAME_EXCL))
                        #else
                        renameat2(dirHandle.unsafeRawHandle, srcPtr, dirHandle.unsafeRawHandle, dstPtr, UInt32(RENAME_NOREPLACE))
                        #endif
                    }
                }
            }
            return .success
        } 
        catch where error.kind == .unsupported || error.systemCode == .invalidArgument {}
        catch {
            return .failure(error)
        }

        var linked = false
        do {
            try InternalFS.linkat(
                existingDirHandle: dirHandle, existingRelativePath: srcName, 
                newDirHandle: dirHandle, newRelativePath: dstName
            )
            linked = true
        }
        catch where error.kind == .unsupported {}
        catch where error.systemCode == .operationNotPermitted || error.systemCode == .permissionDenied {
            // Linux Security Module may report EACCES on link syscall if not allowed by the security policy (e.g.: Android)
            #if !(os(Linux) || os(Android))
            return .failure(error)
            #endif
        }
        catch {
            return .failure(error)
        }

        if linked {
            do {
                try InternalFS.unlinkat(dir: dirHandle, relativePath: srcName)
                return .success
            } catch {
                return .srcNotDeleted(error)
            }
        }

        #endif

        do {
            let _ = try UnsafeSystemHandle.posixOpen(
                at: dstName,
                relativeTo: dirHandle,
                access: .readOnly,
                flags: [.create, .exclusiveCreate, symlinkItselfFlags]
            )
        } catch {
            return .failure(error)
        }

        do {
            try InternalFS.renameat(
                existingDirHandle: dirHandle, existingRelativePath: srcName, 
                newDirHandle: dirHandle, newRelativePath: dstName
            )
            return .success
        } catch {
            return .failure(error)
        }

    }

}
#endif
