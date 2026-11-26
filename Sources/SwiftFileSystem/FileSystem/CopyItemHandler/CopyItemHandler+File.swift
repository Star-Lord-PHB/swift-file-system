import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// A regular file whose copy spans steps: its content (``CopyItemContentContext``), then its metadata, and the
    /// rename of its temp item onto its destination. On Windows, also a symbolic link, whose content is its named
    /// streams. What the item is comes from `srcAttrs.type`.
    ///
    /// Every exit of the copy of the item closes it through ``close()``, which writes the access time of the source
    /// back on its own (see `restoresSrcAccessTime`). It has no deinit (it is closed field by field), so a handler
    /// dropped before its copy completes drops the context unclosed: its handles close, the time is not written back.
    struct CopyItemContext: ~Copyable {

        let itemName: ItemName
        #if !canImport(WinSDK)
        let dstItemTmpName: DstTmpItemName
        #endif

        let srcAttrs: CachedCopySrcItemAttrs

        #if canImport(WinSDK)
        let dstFinalPermissions: ItemFinalPermissions
        #endif

        /// Whether closing the context writes back the access time cached for the source (`preserveSrcAccessTime`).
        /// It is written back once the copy has read the source, on every exit: a cancellation and a failed or
        /// aborted copy included.
        let restoresSrcAccessTime: Bool

        /// The source and the temp item, and the copy of the content between them.
        var contentContext: CopyItemContentContext


        /// Closes both handles, writing back the access time cached for the source when `restoresSrcAccessTime` asks
        /// for it and the copy has read the source.
        consuming func close() throws(LowLevelError) {
            let shouldRestoreSrcAccessTime = restoresSrcAccessTime && contentContext.srcContentRead
            try CopyItemHandler.closeSrcHandle(
                contentContext.srcHandle,
                restoringAccessTimeWith: shouldRestoreSrcAccessTime ? srcAttrs.basicInfo : nil
            )
            try contentContext.dstHandle.close()
        }

    }
    

    mutating func startCopyFile(
        itemName: ItemName,
        srcAttrs: consuming CachedCopySrcItemAttrs? = nil,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        precondition(context.itemContext == nil, "There is already an item copy in progress")

        try checkCancellationRequest()

        #if canImport(WinSDK)
        // Only metadata access: the content is read through a reopen once the target check has passed. Share modes
        // do not apply to such an open, so a source another process keeps from readers can still be skipped. The
        // DACL and the extended attributes are read best effort: a source denying them is copied without them, and
        // the failure reported.
        let srcHandle: UnsafeSystemHandle
        do {
            var bestEffortAccess = [WindowsAccessMask]()
            if !options.metadataCopyOptions.isDisjoint(with: [.permissions, .ownership]) { bestEffortAccess.append(.readControl) }
            if options.metadataCopyOptions.contains(.extendedAttributes) { bestEffortAccess.append(.readExtentedAttrs) }
            srcHandle = try Self.openHandleBestEffort(
                forItemAt: resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle)), 
                requiredAccess: .readAttributes, 
                bestEffortAccess: bestEffortAccess,
                followSymlink: false
            )
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }
        #else
        let srcHandle: UnsafeSystemHandle
        do {
            srcHandle = try Self.openHandle(for: resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle)), access: .readOnly)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }
        #endif
        let srcCachedAttrs = switch consume srcAttrs {
            case .some(let srcAttrs): srcAttrs
            case .none: try cacheItemAttrsForCopy(forHandle: srcHandle)
        }
        guard let srcCachedAttrs else { return }

        #if canImport(WinSDK)
        try startCopyFileWindows(from: srcHandle, itemName: itemName, srcAttrs: srcCachedAttrs, context: &context)
        #else
        try startCopyFilePosix(from: srcHandle, itemName: itemName, srcFileAttrs: srcCachedAttrs, context: &context)
        #endif

    }


    mutating func copyItemStep(context: inout CopyContext) throws(RecursiveCopyAbortError) {
        precondition(context.itemContext != nil, "There is no item copy in progress")
        let itemContext = context.itemContext.take()!
        #if canImport(WinSDK)
        context.itemContext = try copyItemStepWindows(context: itemContext, stackTopDstDirHandle: context.dirStackTopDstDirHandle)
        #else
        context.itemContext = try copyItemStepPosix(context: itemContext, stackTopDstDirHandle: context.dirStackTopDstDirHandle)
        #endif
    }

}


#if !canImport(WinSDK)

extension CopyItemHandler {

    fileprivate mutating func startCopyFilePosix(
        from srcHandle: consuming UnsafeSystemHandle,
        itemName: ItemName,
        srcFileAttrs: consuming CachedCopySrcItemAttrs,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        guard srcFileAttrs.type == .regular else {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return
        }

        let dstHandle: UnsafeSystemHandle
        let tmpDstName: DstTmpItemName

        let dstFileType = Result { () throws(LowLevelError) in 
            try Self.type(of: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)))
        }

        switch (dstFileType, options.existingTarget) {
            case (.success(_), .error): 
                try errorCollector.handleError(.init(kind: .alreadyExists), operation: .copyContents)
                return
            case (.success(_), .skip): 
                return
            case (.success(.directory), .overwrite): 
                try errorCollector.handleError(.init(kind: .isADirectory), operation: .copyContents)
                return
            case (.success(.unknown), .overwrite): 
                try errorCollector.handleError(.init(kind: .unsupported), operation: .copyContents)
                return
            case (.success(_), .overwrite):
                break
            case (.failure(let error), _):
                if itemName.isCopyRoot, dstAbsolutePath(of: "").isEmpty {
                    try errorCollector.handleError(error, operation: .copyContents)
                    return
                }
        }

        // Created without special bits, they come after the owner and group. With the owner and group to copy too, the
        // file stays closed to group and others until then. It starts with the group of its parent or of the process,
        // which may not be the group the source permissions are meant for, and a handle opened meanwhile keeps its
        // access
        let creationPermissions = srcFileAttrs.permission?.intersection(
            srcFileAttrs.ownership != nil ? .ownerReadWriteExecute : .init(rawValue: 0o777)
        )
        do {
            let tmpFileResult = try Self.makeTmpFile(
                baseOn: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)), 
                permissions: creationPermissions
            )
            tmpDstName = tmpFileResult.tmpItemName
            dstHandle = tmpFileResult.result
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        context.itemContext = .init(
            itemName: itemName,
            dstItemTmpName: tmpDstName,
            srcAttrs: srcFileAttrs,
            restoresSrcAccessTime: options.preserveSrcAccessTime,
            contentContext: .init(srcHandle: srcHandle, dstHandle: dstHandle)
        )

    }


    fileprivate mutating func copyItemStepPosix(
        context: consuming CopyItemContext,
        stackTopDstDirHandle: UnsafeUnownedSystemHandle?
    ) throws(RecursiveCopyAbortError) -> CopyItemContext? {

        let resolvedTmpItemName = resolveItemName(context.dstItemTmpName, dstParentDirHandle: stackTopDstDirHandle)
        let resolvedDstItemName = resolveItemName(context.itemName, relativeTo: .dst(stackTopDstDirHandle))

        let contentResult: ContentStepResult
        do {
            contentResult = try copyItemContentStep(&context.contentContext)
        } catch {
            discardCopyItemPosix(context: context, tmpItemName: resolvedTmpItemName)
            throw error
        }

        switch contentResult {
            case .failure(let error):
                discardCopyItemPosix(context: context, tmpItemName: resolvedTmpItemName)
                try errorCollector.handleError(error, operation: .copyContents)
                return nil
            case .paused:
                return context
            case .completed:
                break
        }

        do {
            #if canImport(Darwin)
            try copyDarwinExtendedAttrs(fromHandle: context.contentContext.srcHandle, toHandle: context.contentContext.dstHandle)
            #endif
            // Times before the chown, once the file belongs to someone else we may not set them anymore
            try writeCachedFileTimes(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
            try writeCachedOwnershipAndPermissions(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
            #if canImport(Darwin)
            try copyDarwinACL(fromHandle: context.contentContext.srcHandle, toHandle: context.contentContext.dstHandle)
            #endif
        } catch {
            discardCopyItemPosix(context: context, tmpItemName: resolvedTmpItemName)
            throw error
        }

        switch Self.renameTmpFile(at: resolvedTmpItemName, to: resolvedDstItemName, replace: options.existingTarget == .overwrite) {
            case .success: break
            case .srcNotDeleted(let error):
                do {
                    try errorCollector.handleError(error, operation: .releaseResources)
                } catch {
                    try? context.close()
                    throw error
                }
            case .failure(let error):
                discardCopyItemPosix(context: context, tmpItemName: resolvedTmpItemName)
                if !(error.kind == .alreadyExists && options.existingTarget == .skip) {
                    try errorCollector.handleError(error, operation: .copyContents)
                }
                return nil
        }

        //// Atributes are written after the rename to avoid immutable bit block the rename operation.
        do {
            try writeCachedItemFlags(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
        } catch {
            try? context.close()
            throw error
        }

        do {
            try context.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }


    /// Drops a regular file whose copy does not complete, ignoring errors: removes its temp file and closes it, which
    /// writes the access time of the source back once the source has been read.
    fileprivate func discardCopyItemPosix(context: consuming CopyItemContext, tmpItemName: borrowing ResolvedItemName) {
        try? Self.unlinkItem(at: tmpItemName)
        try? context.close()
    }

}

#else

extension CopyItemHandler {

    fileprivate mutating func startCopyFileWindows(
        from srcHandle: consuming UnsafeSystemHandle,
        itemName: ItemName,
        srcAttrs: consuming CachedCopySrcItemAttrs,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        guard srcAttrs.type == .regular else {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return
        }

        let dstFileType = Result { () throws(LowLevelError) in 
            try Self.type(of: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)))
        }

        switch (options.existingTarget, dstFileType) {
            case (.error, .success(_)):
                try errorCollector.handleError(.init(kind: .alreadyExists), operation: .copyContents)
                return
            case (.skip, .success(_)):
                return
            case (.overwrite, .success(.directory)):
                try errorCollector.handleError(.init(kind: .isADirectory), operation: .copyContents)
                return
            case (.overwrite, .success(.unknown)):
                try errorCollector.handleError(.init(kind: .unsupported), operation: .copyContents)
                return
            case (.overwrite, .success(_)):
                break
            case (_, .failure(let error)):
                if itemName.isCopyRoot, dstAbsolutePath(of: "").isEmpty {
                    try errorCollector.handleError(error, operation: .copyContents)
                    return
                }
        }

        // The content is read through a reopen without FILE_OPEN_REPARSE_POINT, so that a reparse point owned by a
        // filter rather than a link (a Cloud Files placeholder, a deduplicated file) serves its data as it does to
        // any other reader. A reopen that reaches another file means the item has become a link. The reopen is
        // asynchronous: on a local volume, reads through it leave the access time of the source untouched, as with
        // CopyFileExW. Over SMB, the open itself and the reads push it.
        var srcDataHandle = try errorCollector.execute(operation: .copyContents) {
            let dataHandle = try srcHandle.reOpen(
                withAccess: [.readData, .readAttributes, .synchronize],
                openOptions: .nonDirectoryFile
            )
            guard try dataHandle.identifier() == srcHandle.identifier() else {
                throw LowLevelError(kind: .unknown)
            }
            return dataHandle
        }

        // The source counts as read from here on: an exit before its copy goes on through its item context writes the
        // access time of the source back as the item context does. The item context, made as read, writes it back
        // itself on every exit once it exists.
        let srcBasicInfo = srcAttrs.basicInfo
        defer {
            if let readHandle = srcDataHandle.take() {
                try? Self.closeSrcHandle(
                    readHandle,
                    restoringAccessTimeWith: options.preserveSrcAccessTime ? srcBasicInfo : nil
                )
            }
        }
        guard srcDataHandle != nil else { return }

        // An encrypted source is copied into a file encrypted for the copier alone. This is decided from the file
        // actually read: attributes cached by path may describe an earlier one.
        let isEncrypted: Bool
        do throws(LowLevelError) {
            isEncrypted = try srcDataHandle!.attributes().contains(.windows.isEncrypted)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        // Named streams are created on the temp file through fresh opens, so unlike everything else they need its
        // DACL to grant write access: whether the source has any must be known before the temp file is created.
        var alternateStreams = try listWindowsAlternateDataStreamsForCopy(forHandle: srcHandle)

        let creationResult = makeWindowsTmpFileForCopy(
            baseOn: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
            srcSD: srcAttrs.sdView,
            context: context,
            forNamedStreamCopy: !alternateStreams.isEmpty,
            forOwnershipCopy: srcAttrs.ownership.isNotEmpty,
            encrypted: isEncrypted
        )

        let finalPermissions: ItemFinalPermissions
        let dstHandle: UnsafeSystemHandle

        switch consume creationResult {
            case .success(let handle, let permissions, let permissionCopyError):
                dstHandle = handle
                finalPermissions = permissions
                if let permissionCopyError {
                    do {
                        try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                    } catch {
                        Self.unlinkItem(handle: dstHandle)
                        throw error
                    }
                }
            case .failure(let error, let operation):
                try errorCollector.handleError(error, operation: operation)
                return
        }

        // Where the dst file cannot be encrypted (a file system or an edition without EFS), abort the copy of 
        // this file to avoid writing its content in plain text.
        if isEncrypted {
            do throws(LowLevelError) {
                guard try dstHandle.attributes().contains(.windows.isEncrypted) else {
                    throw .init(kind: .unsupported)
                }
            } catch {
                Self.unlinkItem(handle: dstHandle)
                try errorCollector.handleError(error, operation: .copyContents)
                return
            }
        }

        if !alternateStreams.isEmpty, !Self.windowsVolumeSupportsNamedStreams(forHandle: dstHandle) {
            alternateStreams = []
        }

        context.itemContext = .init(
            itemName: itemName,
            srcAttrs: srcAttrs,
            dstFinalPermissions: finalPermissions,
            restoresSrcAccessTime: options.preserveSrcAccessTime,
            contentContext: .init(
                srcHandle: srcDataHandle.take()!,
                dstHandle: dstHandle,
                hasMainStream: true,
                pendingAlternateStreams: alternateStreams,
                srcContentRead: true
            )
        )

    }


    /// Takes the copy of a regular file or a symbolic link one step further, returning its context while the copy
    /// goes on.
    ///
    /// The content goes through ``copyItemContentStep(_:)``: one block of the main stream of a regular file per step,
    /// then one block of the named streams per step, one stream after another. Once none is left, the extended
    /// attributes, times, owner, group and DACL, and attributes are written, and the temp item is renamed onto its
    /// destination through its handle. A context just made for a link has no stream being copied yet: the step opens its first named
    /// stream, or completes the link at once when none can be opened.
    fileprivate mutating func copyItemStepWindows(
        context: consuming CopyItemContext,
        stackTopDstDirHandle: UnsafeUnownedSystemHandle?
    ) throws(RecursiveCopyAbortError) -> CopyItemContext? {

        let contentResult: ContentStepResult
        do {
            contentResult = try copyItemContentStep(&context.contentContext)
        } catch {
            discardCopyItemWindows(context: context)
            throw error
        }

        switch contentResult {
            case .paused:
                return context
            case .failure(let error):
                discardCopyItemWindows(context: context)
                try errorCollector.handleError(error, operation: .copyContents)
                return nil
            case .completed:
                break
        }

        do {
            //// Write the extended attributes, times, owner, group and DACL, and attributes to the temp item if needed.
            try writeCachedExtendedAttributes(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
            try writeCachedFileTimes(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
            try writeCachedOwnershipAndPermissions(
                forHandle: context.contentContext.dstHandle,
                cachedAttrs: context.srcAttrs,
                finalPermissions: context.dstFinalPermissions
            )
            try writeCachedItemFlags(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
        } catch {
            discardCopyItemWindows(context: context)
            throw error
        }

        do {
            //// Rename the item to the destination with the handle of its temp item
            let resolvedDstItemName = resolveItemName(context.itemName, relativeTo: .dst(stackTopDstDirHandle))
            if context.contentContext.dstHandle.volumeSupportPosixUnlinkRename() {
                try context.contentContext.dstHandle.posixSemanticRename(
                    to: resolvedDstItemName.path, relativeTo: resolvedDstItemName.dirHandle, replace: options.existingTarget == .overwrite
                )
            } else {
                try context.contentContext.dstHandle.rename(
                    to: resolvedDstItemName.path, relativeTo: resolvedDstItemName.dirHandle, replace: options.existingTarget == .overwrite
                )
            }
        } catch {
            discardCopyItemWindows(context: context)
            if !(error.kind == .alreadyExists && options.existingTarget == .skip) {
                try errorCollector.handleError(error, operation: .copyContents)
            }
            return nil
        }

        do {
            try context.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }


    /// Drops a regular file or a link whose copy does not complete, ignoring errors: removes its temp item and closes
    /// it, which writes the access time of the source back once the source has been read. The content step has
    /// closed any named stream and deleted what was written of it.
    fileprivate func discardCopyItemWindows(context: consuming CopyItemContext) {
        Self.unlinkItem(handle: context.contentContext.dstHandle)
        try? context.close()
    }

}

#endif

