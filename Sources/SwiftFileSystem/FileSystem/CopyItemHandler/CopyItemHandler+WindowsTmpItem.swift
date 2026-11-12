#if canImport(WinSDK)

import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    enum TmpItemCreationResult<CreationResult: ~Copyable>: ~Copyable {
        case success(creationResult: CreationResult, finalPermissions: ItemFinalPermissions, permissionCopyError: LowLevelError? = nil)
        case failure(error: LowLevelError, operation: RecursiveCopyResult.ItemOperation)
    }


    /// Creates an item through `creationOperation`, choosing its DACL. `requiredAccessForNonExclusiveCreate` is what
    /// later fresh opens of the item need its DACL to grant.
    ///
    /// An item made `forNamedStreamCopy` also needs its DACL to grant what creating a named stream takes, as each
    /// creation is a fresh access check against its current DACL. Requiring it can rule out the only way the item can
    /// be created: under an inheritable OWNER RIGHTS entry every creation-time SD is refused. The item is then created
    /// without that requirement, and the streams that cannot be created are reported one by one.
    mutating func makeWindowsTmpItem<CreationResult: ~Copyable>(
        parentPath: FilePath,
        srcSD: WindowsRawSecurityDescriptor.View?,
        context: borrowing CopyContext,
        requiredAccessForNonExclusiveCreate: WindowsAccessMask,
        forNamedStreamCopy: Bool = false,
        isDir: Bool,
        creationOperation: (borrowing Self, WindowsRawSecurityDescriptor.View?) throws(LowLevelError) -> CreationResult
    ) -> TmpItemCreationResult<CreationResult> {

        // Creating a named stream checks FILE_WRITE_DATA against the DACL of the item, a directory as well (MS-FSA
        // 2.1.5.1.2), and the stream is opened for synchronous I/O.
        let streamAccess = forNamedStreamCopy ? [.writeData, .synchronize] : [] as WindowsAccessMask

        let creationResult = makeWindowsTmpItemOnce(
            parentPath: parentPath,
            srcSD: srcSD,
            context: context,
            requiredAccessForNonExclusiveCreate: requiredAccessForNonExclusiveCreate.union(streamAccess),
            isDir: isDir,
            creationOperation: creationOperation
        )
        let retryWithoutStreamAccess = switch creationResult {
            case .failure(let error, _): forNamedStreamCopy && error.kind == .permissionDenied
            default: false
        }
        guard retryWithoutStreamAccess else { return creationResult }
        return makeWindowsTmpItemOnce(
            parentPath: parentPath,
            srcSD: srcSD,
            context: context,
            requiredAccessForNonExclusiveCreate: requiredAccessForNonExclusiveCreate,
            isDir: isDir,
            creationOperation: creationOperation
        )

    }


    fileprivate mutating func makeWindowsTmpItemOnce<CreationResult: ~Copyable>(
        parentPath: FilePath,
        srcSD: WindowsRawSecurityDescriptor.View?,
        context: borrowing CopyContext,
        requiredAccessForNonExclusiveCreate: WindowsAccessMask,
        isDir: Bool,
        creationOperation: (borrowing Self, WindowsRawSecurityDescriptor.View?) throws(LowLevelError) -> CreationResult
    ) -> TmpItemCreationResult<CreationResult> {

        let parentPath = parentPath.isEmpty ? FilePath(".") : parentPath

        var parentDirCurrentSD: WindowsRawSecurityDescriptor? = nil

        if context.dirStackTopHasPermissionsInheritanceFinalized,
           !options.metadataCopyOptions.contains(.permissions)
           || (srcSD != nil && !srcSD!.control.contains(.daclProtected) && !options.windowsPreserveExactDacl && !daclHasExplicitAcesOrIsEmpty(srcSD!))
        {
            var finalPermissions: WindowsRawSecurityDescriptor? = nil

            if let parentDirFinalPermissions = context.dirStackTopFinalPermissions {

                do {
                    finalPermissions = try getCreationSecurityDescriptor(withDescriptor: nil, inheritingFrom: parentDirFinalPermissions, isDir: isDir)
                } catch {
                    return .failure(error: error, operation: .copyContents)
                }

            } else {

                parentDirCurrentSD = try? InternalFS.getFileSecurity(
                    forItemAt: InternalFS.realpath(of: parentPath), 
                    flags: .dacl, 
                    followSymlink: false
                )
                if let parentDirPermissionsView = parentDirCurrentSD?.view {
                    do {
                        finalPermissions = try getCreationSecurityDescriptor(withDescriptor: nil, inheritingFrom: parentDirPermissionsView, isDir: isDir)
                    } catch {
                        return .failure(error: error, operation: .copyContents)
                    }
                }

            }

            if let finalPermissions {

                var canCreateDirectly = false
                let effectiveAccessMask = try? effectiveAccessMaskForCurrentProcess(whenAccessing: finalPermissions)

                if effectiveAccessMask?.contains(requiredAccessForNonExclusiveCreate) == true {
                    canCreateDirectly = true
                } else if effectiveAccessMask?.union(.delete).contains(requiredAccessForNonExclusiveCreate) == true {
                    do {
                        _ = try UnsafeSystemHandle.open(
                            at: parentPath, 
                            openOptions: .init(
                                access: .none, 
                                creation: .never, 
                                followSymlink: true, 
                                platformOpenFlagsDiff: .inserted(.windows.backupSemantics), 
                                windowsExtraAccess: .deleteChild, windowsShareMode: [.read, .write, .delete]
                            )
                        )
                        canCreateDirectly = true
                    } catch {}
                }

                if canCreateDirectly {
                    do throws(LowLevelError) {
                        let creationResult = try creationOperation(self, nil)
                        return .success(creationResult: creationResult, finalPermissions: .finalized(finalPermissions))
                    } catch {
                        return .failure(error: error, operation: .copyContents)
                    }
                }

            }
        }

        if let srcSD, srcSD.control.contains(.daclProtected) || options.windowsPreserveExactDacl {

            do {
                let tmpSD = makeWindowsOwnerRightSecurityDescriptor()
                let creationResult = try creationOperation(self, tmpSD.view)
                return .success(creationResult: creationResult, finalPermissions: .some(srcSD.detachAsAbsolute()))
            } catch {
                return .failure(error: error, operation: .copyContents)
            }

        } else if options.metadataCopyOptions.contains(.permissions), srcSD == nil {

            do {
                let tmpSD = makeWindowsOwnerRightSecurityDescriptor()
                let creationResult = try creationOperation(self, tmpSD.view)
                return .success(creationResult: creationResult, finalPermissions: .finalized(tmpSD.copy()))
            } catch {
                return .failure(error: error, operation: .copyContents)
            }

        } else {

            let finalPermissions: WindowsRawSecurityDescriptor?
            var permissionCopyError: LowLevelError? = nil
            do {
                if let parentDirFinalPermissions = context.dirStackTopFinalPermissions {
                    finalPermissions = try getCreationSecurityDescriptor(withDescriptor: srcSD, inheritingFrom: parentDirFinalPermissions, isDir: isDir)    
                } else {
                    if parentDirCurrentSD == nil {
                        parentDirCurrentSD = try InternalFS.getFileSecurity(
                            forItemAt: InternalFS.realpath(of: parentPath), 
                            flags: .dacl, 
                            followSymlink: false
                        )
                    }
                    let parentDirCurrentSDView = makeOptionalSDView(parentDirCurrentSD)!
                    finalPermissions = try getCreationSecurityDescriptor(withDescriptor: srcSD, inheritingFrom: parentDirCurrentSDView, isDir: isDir)
                }
            } catch {
                finalPermissions = nil
                if srcSD != nil {
                    permissionCopyError = error
                }
            }

            if finalPermissions != nil || options.metadataCopyOptions.contains(.permissions) {
                do {
                    let tmpSD = makeWindowsOwnerRightSecurityDescriptor()
                    let creationResult = try creationOperation(self, tmpSD.view)
                    return .success(
                        creationResult: creationResult, 
                        finalPermissions: .init(finalPermissions, isRecovery: srcSD == nil), 
                        permissionCopyError: permissionCopyError
                    )
                } catch {
                    if error.kind != .permissionDenied || options.metadataCopyOptions.contains(.permissions) {
                        return .failure(error: error, operation: .copyContents)
                    }
                }
            }

            if requiredAccessForNonExclusiveCreate.contains(.delete) {

                var canCreateDirectly = false

                if finalPermissions != nil, let effectiveAccessMask = try? effectiveAccessMaskForCurrentProcess(whenAccessing: finalPermissions!) {
                    canCreateDirectly = effectiveAccessMask.contains(.delete)
                }

                if !canCreateDirectly {
                    do {
                        _ = try UnsafeSystemHandle.open(
                            at: parentPath, 
                            openOptions: .init(
                                access: .none, 
                                creation: .never, 
                                followSymlink: true, 
                                platformOpenFlagsDiff: .inserted(.windows.backupSemantics), 
                                windowsExtraAccess: .deleteChild, 
                                windowsShareMode: [.read, .write, .delete]
                            )
                        )
                    } catch {
                        return .failure(error: error, operation: .copyContents)
                    }
                }

            }

            do {
                let creationResult = try creationOperation(self, nil)
                return .success(creationResult: creationResult, finalPermissions: .finalized(finalPermissions), permissionCopyError: permissionCopyError)
            } catch {
                return .failure(error: error, operation: .copyContents)
            }

        }

    }


    /// Creates the temp file of a regular file or a file symbolic link beside `dstPath`, choosing its DACL through
    /// `makeWindowsTmpItem`, which also requires the access its named streams need when it is `forNamedStreamCopy`.
    ///
    /// Everything else after the creation goes through the creation handle: content (or reparse point), extended
    /// attributes, times, owner, group and DACL, attributes, cleanup and the final rename. Rights requested at creation
    /// are granted whatever DACL the new file gets, so the temp file needs no further access through it, except
    /// `WRITE_DAC` and `WRITE_OWNER`: an effective OWNER RIGHTS entry of the new DACL that does not grant them drops
    /// them silently, and a file created again without them after a refused creation only gets them through reopens
    /// its DACL allows. It is opened with `WRITE_OWNER` as well when `forOwnershipCopy`. An `encrypted` temp file is
    /// encrypted for the copier alone.
    mutating func makeWindowsTmpFileForCopy(
        baseOn dstPath: FilePath,
        srcSD: WindowsRawSecurityDescriptor.View?,
        context: borrowing CopyContext,
        forNamedStreamCopy: Bool,
        forOwnershipCopy: Bool,
        encrypted: Bool
    ) -> TmpItemCreationResult<InternalFS.TmpFileResult> {

        let tmpFileAccess = ([.mappedGenericWrite, .readAttributes, .writeDAC, .delete] as WindowsAccessMask)
            .union(forOwnershipCopy ? .writeOwner : [])
        let tmpFileOpenFlagsDiff = if encrypted {
            .init(rawInserted: DWORD(FILE_ATTRIBUTE_ENCRYPTED), rawRemoved: DWORD(FILE_ATTRIBUTE_NORMAL))
        } else {
            .init()
        } as UnsafeSystemHandle.OpenOptions.NativeFlagDiff<UnsafeSystemHandle.OpenOptions.NativeOpenFlag>

        return makeWindowsTmpItem(
            parentPath: dstPath.removingLastComponent(),
            srcSD: srcSD,
            context: context,
            requiredAccessForNonExclusiveCreate: [],
            forNamedStreamCopy: forNamedStreamCopy,
            isDir: false,
            creationOperation: { handler, permissions throws(LowLevelError) in
                if let permissions {
                    return try handler.makeTmpFileBestEffort(
                        baseOn: dstPath, access: .none, extraAccess: tmpFileAccess, permissions: permissions,
                        platformOpenFlagsDiff: tmpFileOpenFlagsDiff
                    )
                } else {
                    return try handler.makeTmpFileBestEffort(
                        baseOn: dstPath, access: .none, extraAccess: tmpFileAccess, permissions: nil,
                        platformOpenFlagsDiff: tmpFileOpenFlagsDiff
                    )
                }
            }
        )

    }


    /// Removes a temp item through its handle, which holds `DELETE`: the creation handle of a temp file, or the handle
    /// of the temp directory of a directory link.
    func cleanTmpItem(handle: borrowing UnsafeSystemHandle) {
        if handle.volumeSupportPosixUnlinkRename() {
            try? handle.posixSemanticUnlink()
        } else {
            try? handle.setAttributes(.windows.isNormal)
            try? handle.unlink()
        }
    }

}

#endif
