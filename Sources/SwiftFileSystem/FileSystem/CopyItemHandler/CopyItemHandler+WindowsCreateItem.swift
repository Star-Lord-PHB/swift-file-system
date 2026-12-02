#if canImport(WinSDK)

import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    fileprivate static func ntAbsolutePath(of path: FilePath) throws(LowLevelError) -> UNICODE_STRING_COMPAT {
        var ntPath = UNICODE_STRING_COMPAT()
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                DosPathNameToNtPathNameCompat(pathPtr, &ntPath, nil, nil)
            }
        }
        return ntPath
    }

}



extension CopyItemHandler {

    fileprivate static func makeOwnerRightsSecurityDescriptor() -> WindowsRawSecurityDescriptor {
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .genericAll, 
                inheritance: .noInheritance, 
                trustee: try! .init(sid: .createWellKnownSid(type: WinCreatorOwnerRightsSid), type: .unknown)
            )
        ])
        return .init(control: .daclProtected, dacl: .acl(dacl))
    }


    fileprivate static func hasExplicitAces(in acl: WindowsRawAcl.View) -> Bool {
        return acl.first(where: { $0.flags.contains(.inherited) == false }) != nil
    }


    fileprivate static func hasExplicitAces(in sd: WindowsRawSecurityDescriptor.View) -> Bool {
        guard let dacl = sd.dacl.value else { return false }
        return hasExplicitAces(in: dacl)
    }


    fileprivate static func daclHasExplicitAcesOrIsEmpty(_ sd: WindowsRawSecurityDescriptor.View) -> Bool {
        guard let dacl = sd.dacl.value else { return false }
        return dacl.aceCount == 0 || hasExplicitAces(in: dacl)
    }


    @discardableResult
    fileprivate static func addExplicitAces(from srcAcl: WindowsRawAcl.View, toDefaultAcl dstAclState: inout WindowsRawAclState) -> Bool {

        guard srcAcl.aceCount > 0 else { return false }

        var newAclState = WindowsRawAclState.absent

        srcAcl.forEach { ace in
            guard !ace.flags.contains(.inherited) else { return }
            newAclState.appendAce(ace)
        }

        if let dstAcl = dstAclState.value {
            newAclState.appendAceList(from: dstAcl, range: 0...)
        }

        if !newAclState.isAbsent {
            dstAclState = newAclState
            return true
        }

        return false

    }


    fileprivate static func createPrivateObjectSecurity(
        withDescriptor sd: WindowsRawSecurityDescriptor.View?,
        inDirWithSD parentDirSD: WindowsRawSecurityDescriptor.View,
        isDir: Bool,
        flags: ULONG = ULONG(SEF_AVOID_PRIVILEGE_CHECK) | ULONG(SEF_AVOID_OWNER_CHECK)
    ) throws(LowLevelError) -> WindowsRawSecurityDescriptor {

        let currentProcessToken = try WindowsProcessToken.current()

        var genericMapping = GENERIC_MAPPING()
        genericMapping.GenericRead = DWORD(FILE_GENERIC_READ)
        genericMapping.GenericWrite = DWORD(FILE_GENERIC_WRITE)
        genericMapping.GenericExecute = DWORD(FILE_GENERIC_EXECUTE)
        genericMapping.GenericAll = DWORD(FILE_ALL_ACCESS)

        var flags = flags
        if parentDirSD.control.contains(.daclAutoInherited) {
            flags |= ULONG(SEF_DACL_AUTO_INHERIT)
        }

        var defaultSD = nil as PSECURITY_DESCRIPTOR?

        try execThrowingCFunction {
            CreatePrivateObjectSecurityEx(
                parentDirSD.psd.unsafelyCastedMutableRawPtr,
                sd?.psd.unsafelyCastedMutableRawPtr,
                &defaultSD,
                nil,
                isDir,
                flags,
                currentProcessToken.handle.unsafeResourcePtr,
                &genericMapping
            )
        }

        guard let defaultSD else { try LowLevelError.assertError() }

        return .init(
            unsafeOwningSdPtr: defaultSD, 
            allocator: .custom { ptr in
                // DestroyPrivateObjectSecurity requires a pointer to pointer.
                var tmpPtr = ptr as PSECURITY_DESCRIPTOR?
                DestroyPrivateObjectSecurity(&tmpPtr)
            }
        )

    }


    fileprivate static func getCreationSecurityDescriptor(
        withDescriptor sd: WindowsRawSecurityDescriptor.View?,
        inheritingFrom dirSD: WindowsRawSecurityDescriptor.View,
        isDir: Bool
    ) throws(LowLevelError) -> WindowsRawSecurityDescriptor {
        var result = try createPrivateObjectSecurity(withDescriptor: nil, inDirWithSD: dirSD, isDir: isDir)
        if let sd, let dacl = sd.dacl.value, dacl.aceCount == 0 || hasExplicitAces(in: sd) {
            if let dirDacl = dirSD.dacl.value {
                let firstInheritableAce = dirDacl.first { ace in
                    (!isDir && ace.flags.contains(.objectInherit)) 
                    || (isDir && ace.flags.contains(.containerInherit))
                    || (isDir && ace.flags.contains(.objectInherit) && !ace.flags.contains(.noPropagateInherit))
                }
                if firstInheritableAce == nil {
                    result.dacl = .acl(.emptyAcl)
                }
            } else {
                result.dacl = .acl(.emptyAcl)
            }
        }
        if let sd, let dacl = sd.dacl.value {
            addExplicitAces(from: dacl, toDefaultAcl: &result.dacl)
        }
        return result
    }

}



extension CopyItemHandler {

    enum WindowsItemCreationResult<CreationResult: ~Copyable>: ~Copyable {
        case success(creationResult: CreationResult, finalPermissions: WindowsItemFinalPermissions, permissionCopyError: LowLevelError? = nil)
        case failure(error: LowLevelError, operation: RecursiveCopyResult.ItemOperation)
    }


    /// Creates an item through `creationOperation`, choosing its DACL. `requiredAccessForNonExclusiveCreate` is what
    /// later fresh opens of the item need its DACL to grant.
    ///
    /// An item made `forAlternateDataStreamCopy` also needs its DACL to grant what creating a named stream takes, as
    /// each creation is a fresh access check against its current DACL. An item whose DACL would not grant it is created
    /// with a placeholder DACL; when that is refused (under an inheritable OWNER RIGHTS entry without WRITE_DAC every
    /// creation-time SD is), it is created natively all the same if it copies no permissions or that gives it its final
    /// ones, and the streams that cannot be created are reported one by one.
    fileprivate func makeItemChoosingDacl<CreationResult: ~Copyable>(
        srcSD: WindowsRawSecurityDescriptor.View?,
        context: borrowing CopyContext,
        requiredAccessForNonExclusiveCreate: WindowsAccessMask,
        forAlternateDataStreamCopy: Bool = false,
        isDir: Bool,
        creationOperation: (WindowsRawSecurityDescriptor.View?) throws(LowLevelError) -> CreationResult
    ) -> WindowsItemCreationResult<CreationResult> {

        // Creating a named stream checks FILE_WRITE_DATA against the DACL of the item, a directory as well (MS-FSA
        // 2.1.5.1.2), and the stream is opened for synchronous I/O.
        let streamAccess = forAlternateDataStreamCopy ? [.writeData, .synchronize] : [] as WindowsAccessMask
        let requiredAccessForNonExclusiveCreate = requiredAccessForNonExclusiveCreate.union(streamAccess)

        lazy var rootParentPath: FilePath? = {
            let rootPath = dstAbsolutePath(of: "")
            if rootPath.root != nil, rootPath.components.isEmpty { return nil }
            var parentPath = rootPath.removingLastComponent()
            if parentPath.isEmpty { parentPath = .init(".") }
            return parentPath
        }()

        var parentDirCurrentSD: WindowsRawSecurityDescriptor? = nil

        func checkParentDirHasDeleteChildAccess() throws(LowLevelError) -> Bool {
            if let parentDirHandle = context.dirStackTopDstDirHandle {
                _ = try parentDirHandle.reOpen(withAccess: .deleteChild, openOptions: [.openReparsePoint, .directoryFile])
                return true
            } else if let rootParentPath {
                _ = try UnsafeSystemHandle.open(
                    at: rootParentPath, 
                    openOptions: .init(
                        access: .none, 
                        creation: .never, 
                        followSymlink: true, 
                        platformOpenFlagsDiff: .inserted(.windows.backupSemantics), 
                        windowsExtraAccess: .deleteChild, windowsShareMode: [.read, .write, .delete]
                    )
                )
                return true
            }
            return false
        }

        func getParentDirCurrentSD() throws(LowLevelError) -> WindowsRawSecurityDescriptor? {
            if let parentDirHandle = context.dirStackTopDstDirHandle {
                return try parentDirHandle.withOwnedHandle { ownedHandle throws(LowLevelError) in
                    try ownedHandle.kernelObjectSecurity(.dacl)
                }
            } else if let rootParentPath {
                return try InternalFS.getFileSecurity(forItemAt: rootParentPath, flags: .dacl, followSymlink: true)
            }
            return nil
        }

        // Whether creating the item natively gives it its final permissions
        let nativeCreationGivesFinalPermissions = context.dirStackTopHasPermissionsInheritanceFinalized
            && (!options.metadataCopyOptions.contains(.permissions)
                || (srcSD != nil && !srcSD!.control.contains(.daclProtected) && !options.windowsPreserveExactDacl && !Self.daclHasExplicitAcesOrIsEmpty(srcSD!)))

        if nativeCreationGivesFinalPermissions {
            var finalPermissions: WindowsRawSecurityDescriptor? = nil

            if let parentDirFinalPermissions = context.dirStackTopFinalPermissions {

                do {
                    finalPermissions = try Self.getCreationSecurityDescriptor(withDescriptor: nil, inheritingFrom: parentDirFinalPermissions, isDir: isDir)
                } catch {
                    return .failure(error: error, operation: .copyContents)
                }

            } else {

                parentDirCurrentSD = try? getParentDirCurrentSD()
                
                if let parentDirPermissionsView = parentDirCurrentSD?.view {
                    do {
                        finalPermissions = try Self.getCreationSecurityDescriptor(withDescriptor: nil, inheritingFrom: parentDirPermissionsView, isDir: isDir)
                    } catch {
                        return .failure(error: error, operation: .copyContents)
                    }
                }

            }

            if let finalPermissions {

                var canCreateNatively = false
                let effectiveAccessMask = try? Self.effectiveAccessMaskForCurrentProcess(whenAccessing: finalPermissions)

                if effectiveAccessMask?.contains(requiredAccessForNonExclusiveCreate) == true {
                    canCreateNatively = true
                } else if effectiveAccessMask?.union(.delete).contains(requiredAccessForNonExclusiveCreate) == true {
                    canCreateNatively = (try? checkParentDirHasDeleteChildAccess()) ?? false
                }

                // Authz cannot misjudge an empty mask. Otherwise, with entries it may misjudge, we fall back to 
                // creation with the placeholder SD, as when it finds the access insufficient.
                if canCreateNatively, !requiredAccessForNonExclusiveCreate.isEmpty, Self.daclHasEntriesAuthzMayMisjudge(finalPermissions) {
                    canCreateNatively = false
                }

                if canCreateNatively {
                    do throws(LowLevelError) {
                        let creationResult = try creationOperation(nil)
                        return .success(creationResult: creationResult, finalPermissions: .finalized(finalPermissions))
                    } catch {
                        return .failure(error: error, operation: .copyContents)
                    }
                }

            }
        }

        if let srcSD, srcSD.control.contains(.daclProtected) || options.windowsPreserveExactDacl {

            do {
                let placeholderSD = Self.makeOwnerRightsSecurityDescriptor()
                let creationResult = try creationOperation(placeholderSD.view)
                return .success(creationResult: creationResult, finalPermissions: .some(srcSD.detachAsAbsolute()))
            } catch {
                return .failure(error: error, operation: .copyContents)
            }

        } else if options.metadataCopyOptions.contains(.permissions), srcSD == nil {

            do {
                let placeholderSD = Self.makeOwnerRightsSecurityDescriptor()
                let creationResult = try creationOperation(placeholderSD.view)
                return .success(creationResult: creationResult, finalPermissions: .finalized(placeholderSD.copy()))
            } catch {
                return .failure(error: error, operation: .copyContents)
            }

        } else {

            let finalPermissions: WindowsRawSecurityDescriptor?
            var permissionCopyError: LowLevelError? = nil
            do {
                if let parentDirFinalPermissions = context.dirStackTopFinalPermissions {
                    finalPermissions = try Self.getCreationSecurityDescriptor(withDescriptor: srcSD, inheritingFrom: parentDirFinalPermissions, isDir: isDir)    
                } else {
                    if parentDirCurrentSD == nil {
                        parentDirCurrentSD = try getParentDirCurrentSD()
                    }
                    if let parentDirCurrentSDView = Self.makeOptionalSDView(parentDirCurrentSD) {
                        finalPermissions = try Self.getCreationSecurityDescriptor(withDescriptor: srcSD, inheritingFrom: parentDirCurrentSDView, isDir: isDir)
                    } else {
                        finalPermissions = nil
                    }
                }
            } catch {
                finalPermissions = nil
                if srcSD != nil {
                    permissionCopyError = error
                }
            }

            if finalPermissions != nil || options.metadataCopyOptions.contains(.permissions) {
                do {
                    let placeholderSD = Self.makeOwnerRightsSecurityDescriptor()
                    let creationResult = try creationOperation(placeholderSD.view)
                    return .success(
                        creationResult: creationResult, 
                        finalPermissions: .init(finalPermissions, isRecovery: srcSD == nil), 
                        permissionCopyError: permissionCopyError
                    )
                } catch {
                    if error.kind != .permissionDenied
                       || (options.metadataCopyOptions.contains(.permissions) && !nativeCreationGivesFinalPermissions)
                    {
                        return .failure(error: error, operation: .copyContents)
                    }
                    // Creation with the placeholder SD rejected with access denied, which can be caused by an
                    // inheritable OWNER RIGHTS entry without WRITE_DAC.
                    // Here copying permissions is not required or native creation can provide the final permissions,
                    // so we can try again with native creation.
                }
            }

            if requiredAccessForNonExclusiveCreate.contains(.delete) {

                var canCreateNatively = false

                if finalPermissions != nil, let effectiveAccessMask = try? Self.effectiveAccessMaskForCurrentProcess(whenAccessing: finalPermissions!) {
                    canCreateNatively = effectiveAccessMask.contains(.delete)
                }

                if !canCreateNatively {
                    do {
                        canCreateNatively = try checkParentDirHasDeleteChildAccess()
                    } catch {
                        return .failure(error: error, operation: .copyContents)
                    }
                }

            }

            do {
                let creationResult = try creationOperation(nil)
                // `permissionCopyError` is not reported since reaching here means either permissions copying 
                // is not required or native creation gives the final permissions.
                return .success(creationResult: creationResult, finalPermissions: .finalized(finalPermissions))
            } catch {
                return .failure(error: error, operation: .copyContents)
            }

        }

    }


    /// Creates the temp file of the copy of the regular file or file link whose metadata is `srcMetadata`, choosing
    /// its DACL from the security descriptor of that item, and asking for `WRITE_OWNER` as well when its owner and
    /// group are to be copied.
    func makeTmpFileChoosingDacl(
        baseOn resolvedItemName: ResolvedItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext,
        forAlternateDataStreamCopy: Bool,
        encrypted: Bool
    ) -> WindowsItemCreationResult<UnsafeSystemHandle> {

        let tmpFileAccess = ([.mappedGenericWrite, .readAttributes, .writeDAC, .delete] as WindowsAccessMask)
            .union(srcMetadata.ownership.isNotEmpty ? .writeOwner : [])

        return makeItemChoosingDacl(
            srcSD: srcMetadata.sdView,
            context: context,
            requiredAccessForNonExclusiveCreate: [],
            forAlternateDataStreamCopy: forAlternateDataStreamCopy,
            isDir: false,
            creationOperation: { placeholderSD throws(LowLevelError) in
                try Self.createItemRetryingWithoutWriteDACOrOwner(access: tmpFileAccess) { access throws(LowLevelError) in
                    try Self.withTmpItemName(baseOn: resolvedItemName) { tmpPath, parentHandle throws(LowLevelError) in
                        if let parentHandle {
                            return try parentHandle.reOpen(
                                at: tmpPath, 
                                withAccess: access, 
                                openOptions: [.openReparsePoint, .synchronousIONonAlert], 
                                attributes: encrypted ? .windows.isEncrypted : .windows.isNormal, 
                                creation: .assertMissing,
                                creationPermissions: placeholderSD
                            )
                        } else {
                            let openOptions = UnsafeSystemHandle.OpenOptions(
                                access: .none, 
                                creation: .assertMissing, 
                                followSymlink: false, 
                                platformOpenFlagsDiff: encrypted
                                    ? .init(rawInserted: DWORD(FILE_ATTRIBUTE_ENCRYPTED), rawRemoved: DWORD(FILE_ATTRIBUTE_NORMAL))
                                    : .init(),
                                windowsExtraAccess: access,
                                windowsShareMode: [.read, .write, .delete]
                            )
                            if let placeholderSD {
                                return try UnsafeSystemHandle.open(at: tmpPath, openOptions: openOptions, creationPermissions: placeholderSD)
                            } else {
                                return try UnsafeSystemHandle.open(at: tmpPath, openOptions: openOptions, creationPermissions: nil)
                            }
                        }
                    }.result
                }
            }
        )

    }


    /// Creates the temp directory of the copy of the directory link whose metadata is `srcMetadata`, as
    /// ``makeTmpFileChoosingDacl(baseOn:srcMetadata:context:forAlternateDataStreamCopy:encrypted:)`` does a temp file.
    func makeTmpDirChoosingDacl(
        baseOn resolvedItemName: ResolvedItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext,
        forAlternateDataStreamCopy: Bool
    ) -> WindowsItemCreationResult<UnsafeSystemHandle> {

        let tmpDirAccess = ([.mappedGenericWrite, .readAttributes, .writeDAC, .delete] as WindowsAccessMask)
            .union(srcMetadata.ownership.isNotEmpty ? .writeOwner : [])

        return makeItemChoosingDacl(
            srcSD: srcMetadata.sdView,
            context: context,
            requiredAccessForNonExclusiveCreate: [],
            forAlternateDataStreamCopy: forAlternateDataStreamCopy,
            isDir: true,
            creationOperation: { placeholderSD throws(LowLevelError) in
                try Self.createItemRetryingWithoutWriteDACOrOwner(access: tmpDirAccess) { access throws(LowLevelError) in
                    try Self.withTmpItemName(baseOn: resolvedItemName) { tmpPath, parentHandle throws(LowLevelError) in
                        if let parentHandle {
                            return try UnsafeSystemHandle.ntCreateFileWrapped(
                                handle: parentHandle,
                                path: tmpPath,
                                access: access,
                                openOptions: [.openReparsePoint, .directoryFile, .synchronousIONonAlert],
                                attributes: .windows.isDirectory,
                                creation: .assertMissing,
                                creationPermissions: placeholderSD
                            )
                        } else {
                            var ntPath = try Self.ntAbsolutePath(of: tmpPath)
                            defer { FreeUnicodeString(&ntPath) }
                            return try UnsafeSystemHandle.ntCreateFileWrapped(
                                handle: nil,
                                path: &ntPath,
                                access: access,
                                openOptions: [.openReparsePoint, .directoryFile, .synchronousIONonAlert],
                                attributes: .windows.isDirectory,
                                creation: .assertMissing,
                                creationPermissions: placeholderSD
                            )
                        }    
                    }.result
                }
            }
        )

    }


    /// Creates the directory of the copy of the directory whose metadata is `srcMetadata`, as
    /// ``makeTmpFileChoosingDacl(baseOn:srcMetadata:context:forAlternateDataStreamCopy:encrypted:)`` does a temp file.
    /// Unlike a temp item, its DACL also has to grant what later fresh opens of it need to create its children.
    func makeDirChoosingDacl(
        at resolvedItemName: ResolvedItemName,
        srcMetadata: borrowing SrcMetadata,
        context: borrowing CopyContext
    ) -> WindowsItemCreationResult<UnsafeSystemHandle> {

        let dirAccess = ([.readAttributes, .readControl, .writeAttributes, .writeExtendedAttrs, .writeDAC] as WindowsAccessMask)
            .union(srcMetadata.ownership.isNotEmpty ? .writeOwner : [])

        return makeItemChoosingDacl(
            srcSD: srcMetadata.sdView,
            context: context,
            requiredAccessForNonExclusiveCreate: [.addFile, .addSubdirectory, .readAttributes, .synchronize],
            forAlternateDataStreamCopy: false,
            isDir: true,
            creationOperation: { placeholderSD throws(LowLevelError) in
                try Self.createItemRetryingWithoutWriteDACOrOwner(access: dirAccess) { access throws(LowLevelError) in
                    if let parentHandle = resolvedItemName.dirHandle {
                        return try UnsafeSystemHandle.ntCreateFileWrapped(
                            handle: parentHandle,
                            path: resolvedItemName.path,
                            access: access,
                            openOptions: [.openReparsePoint, .directoryFile],
                            attributes: .windows.isDirectory,
                            creation: .assertMissing,
                            creationPermissions: placeholderSD
                        )
                    } else {
                        var ntPath = try Self.ntAbsolutePath(of: resolvedItemName.path)
                        defer { FreeUnicodeString(&ntPath) }
                        return try UnsafeSystemHandle.ntCreateFileWrapped(
                            handle: nil,
                            path: &ntPath,
                            access: access,
                            openOptions: [.openReparsePoint, .directoryFile],
                            attributes: .windows.isDirectory,
                            creation: .assertMissing,
                            creationPermissions: placeholderSD
                        )
                    }
                }
            }
        )

    }


    /// Creates an item through `creationOperation` with `access`. When that is denied and `access` holds `WRITE_DAC` or
    /// `WRITE_OWNER`, the creation is retried without `WRITE_OWNER`, then without `WRITE_DAC` (when `access` holds
    /// both), and last without either.
    fileprivate static func createItemRetryingWithoutWriteDACOrOwner(
        access: WindowsAccessMask,
        _ creationOperation: (WindowsAccessMask) throws(LowLevelError) -> UnsafeSystemHandle
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        do {
            return try creationOperation(access)
        } catch where error.kind == .permissionDenied && !access.isDisjoint(with: [.writeDAC, .writeOwner]) {}

        if access.contains([.writeDAC, .writeOwner]) {
            do {
                return try creationOperation(access.subtracting(.writeOwner))
            } catch where error.kind == .permissionDenied {}
            do {
                return try creationOperation(access.subtracting(.writeDAC))
            } catch where error.kind == .permissionDenied {}
        }

        return try creationOperation(access.subtracting([.writeDAC, .writeOwner]))

    }



    /// Removes a temp item through its handle, which holds `DELETE`: the creation handle of a temp file, or the handle
    /// of the temp directory of a directory link.
    static func unlinkItem(handle: borrowing UnsafeSystemHandle) {
        if handle.volumeSupportPosixUnlinkRename() {
            try? handle.posixSemanticUnlink()
        } else {
            try? handle.setAttributes(.windows.isNormal)
            try? handle.unlink()
        }
    }

}

#endif
