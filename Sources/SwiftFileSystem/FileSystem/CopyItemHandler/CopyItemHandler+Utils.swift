import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    #if !canImport(WinSDK)
    enum RenameResult {
        case success
        case srcNotDeleted(LowLevelError)
        case failure(LowLevelError)
    }

    /// Rename a file from `srcPath` to `dstPath`. (Only for non-directory files)
    func renameFile(at srcPath: FilePath, to dstPath: FilePath, replace: Bool) -> RenameResult {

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
        catch where error.kind == .alreadyExists && replace {}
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
                let _ = try UnsafeSystemHandle.open(
                    at: dstPath, 
                    openOptions: .init(access: .readOnly, creation: .assertMissing, followSymlink: false)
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
    #endif


    #if !canImport(WinSDK)
    func getGroups() throws(LowLevelError) -> [gid_t] {
        let count = getgroups(0, nil)
        guard count >= 0 else {
            try LowLevelError.assertError()
        }
        var groups = [gid_t](repeating: 0, count: Int(count))
        guard getgroups(count, &groups) >= 0 else {
            try LowLevelError.assertError()
        }
        return groups
    }
    #endif


    #if canImport(WinSDK)
    /// The rights the source of a regular file or a symbolic link is opened with best effort, beside
    /// `FILE_READ_ATTRIBUTES`: those reading the metadata to copy through the handle. A source denying one is still
    /// copied, and only the read needing it is reported.
    var windowsSrcBestEffortAccessForCopy: [WindowsAccessMask] {
        var access = [WindowsAccessMask]()
        // The DACL, owner and group come from one read of the security descriptor
        if !options.metadataCopyOptions.isDisjoint(with: [.permissions, .ownership]) { access.append(.readControl) }
        if options.metadataCopyOptions.contains(.extendedAttributes) { access.append(.readExtentedAttrs) }
        return access
    }


    /// Opens the item at `path` with `requiredAccess` and as much of `bestEffortAccess` as is granted: only
    /// `requiredAccess` can fail the open, and a right left out only fails the operation that needs it. The handle
    /// is opened for synchronous I/O.
    ///
    /// The item is first opened with every right at once. When that is denied, it is opened with `requiredAccess`
    /// alone, whose failure is the one reported, and each mask of `bestEffortAccess` is then added in turn through
    /// a reopen, leaving out the ones that are denied.
    func openHandleBestEffort(
        forItemAt path: FilePath,
        requiredAccess: WindowsAccessMask,
        bestEffortAccess: [WindowsAccessMask],
        followSymlink: Bool = false,
        platformOpenFlagsDiff: UnsafeSystemHandle.OpenOptions.NativeFlagDiff<UnsafeSystemHandle.OpenOptions.NativeOpenFlag> = .init()
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        var openOptions = UnsafeSystemHandle.OpenOptions(
            access: .none,
            followSymlink: followSymlink,
            platformOpenFlagsDiff: platformOpenFlagsDiff,
            windowsExtraAccess: bestEffortAccess.reduce([requiredAccess, .synchronize]) { $0.union($1) }
        )

        // Only a denial can come from the rights the callers ask for best effort: share modes do not apply to them,
        // and none needs a privilege. Any other failure would be the one of the required rights as well.
        if !bestEffortAccess.isEmpty {
            do throws(LowLevelError) {
                return try UnsafeSystemHandle.open(at: path, openOptions: openOptions)
            } catch where error.systemCode == .accessDenied {}
        }

        openOptions.windowsExtraAccess = [requiredAccess, .synchronize]
        var handle = try UnsafeSystemHandle.open(at: path, openOptions: openOptions)
        var access = openOptions.windowsExtraAccess

        // The reopens resolve the item the way the open did.
        var flags = WindowsNtOpenFlags.synchronousIONonAlert
        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0 {
            flags.insert(.openReparsePoint)
        }
        if openOptions.openFlags & DWORD(FILE_FLAG_BACKUP_SEMANTICS) != 0 {
            flags.insert(.openForBackupIntent)
        }

        for extraAccess in bestEffortAccess {
            do {
                handle = try handle.reOpen(withAccess: [access, extraAccess], openOptions: flags)
                access.insert(extraAccess)
            } catch {}
        }

        return handle

    }


    func makeTmpFileBestEffort(
        baseOn path: FilePath,
        access: UnsafeSystemHandle.OpenOptions.AccessMode,
        extraAccess: WindowsAccessMask,
        permissions: WindowsRawSecurityDescriptor.View?,
        platformOpenFlagsDiff: UnsafeSystemHandle.OpenOptions.NativeFlagDiff<UnsafeSystemHandle.OpenOptions.NativeOpenFlag> = .init()
    ) throws(LowLevelError) -> InternalFS.TmpFileResult {

        var openOptions = UnsafeSystemHandle.OpenOptions(
            access: access,
            creation: .assertMissing,
            followSymlink: false,
            platformOpenFlagsDiff: platformOpenFlagsDiff,
            windowsExtraAccess: extraAccess,
            windowsShareMode: [.read, .write, .delete]
        )

        do throws(LowLevelError) {
            return if let permissions {
                try InternalFS.makeTmpFileWithRandomName(
                    baseOn: path, openOptions: openOptions, permissions: permissions
                )
            } else {
                try InternalFS.makeTmpFileWithRandomName(
                    baseOn: path, openOptions: openOptions, permissions: nil
                )
            }
        } catch where error.kind == .permissionDenied {}

        openOptions.windowsExtraAccess.remove([.writeDAC, .writeOwner])

        let result = if let permissions {
            try InternalFS.makeTmpFileWithRandomName(
                baseOn: path, openOptions: openOptions, permissions: permissions
            )
        } else {
            try InternalFS.makeTmpFileWithRandomName(
                baseOn: path, openOptions: openOptions, permissions: nil
            )
        }

        let finalPath = result.path
        var handle = result.takeHandle()

        openOptions.windowsExtraAccess.insert(.synchronize)
        
        var flags = WindowsNtOpenFlags.synchronousIONonAlert
        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0 {
            flags.insert(.openReparsePoint)
        }

        if extraAccess.contains(.writeDAC) {
            openOptions.windowsExtraAccess.insert(.writeDAC)
            do {
                handle = try handle.reOpen(withAccess: openOptions.windowsExtraAccess, openOptions: flags)
            } catch {
                openOptions.windowsExtraAccess.remove(.writeDAC)
            }
        }

        if extraAccess.contains(.writeOwner) {
            openOptions.windowsExtraAccess.insert(.writeOwner)
            do {
                handle = try handle.reOpen(withAccess: openOptions.windowsExtraAccess, openOptions: flags)
            } catch {
                openOptions.windowsExtraAccess.remove(.writeOwner)
            }
        }

        return .init(path: finalPath, handle: handle)

    }


    @_lifetime(borrow sd)
    func makeOptionalSDView(_ sd: borrowing WindowsRawSecurityDescriptor?) -> WindowsRawSecurityDescriptor.View? {
        return switch sd {
            case .some(let sd): sd.view
            case .none: nil
        }
    }
    #endif

}
