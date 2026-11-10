import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// A regular file whose copy spans steps: its content (``CopyItemContentContext``), then its metadata, and the
    /// rename of its temp item onto its destination. On Windows, also a symbolic link, whose content is its named
    /// streams. What the item is comes from `srcAttrs.type`.
    struct CopyItemContext: ~Copyable {

        let dstAbsPath: FilePath
        #if !canImport(WinSDK)
        let dstTmpAbsPath: FilePath
        #endif

        let srcAttrs: CachedCopySrcItemAttrs

        #if canImport(WinSDK)
        let dstFinalPermissions: ItemFinalPermissions
        #endif

        /// The source and the temp item, and the copy of the content between them.
        var contentContext: CopyItemContentContext


        #if canImport(WinSDK)
        /// Closes both handles. With `restoringSrcAccessTime`, the access time cached for the source is written back
        /// once the source handle is closed: on FAT the close of a handle that read the file pushes its access time
        /// again. The restore goes through a reopen of the source taken before, which its DACL may deny. A link is
        /// reopened itself.
        consuming func close(restoringSrcAccessTime: Bool) throws(LowLevelError) {
            let srcAccessTime = srcAttrs.basicInfo.times.lastAccess
            let srcTimesHandle = if restoringSrcAccessTime {
                try? contentContext.srcHandle.reOpen(
                    withAccess: [.writeAttributes, .synchronize],
                    openOptions: srcAttrs.type == .regular
                        ? [.nonDirectoryFile, .synchronousIONonAlert]
                        : [.openReparsePoint, .synchronousIONonAlert]
                )
            } else {
                nil as UnsafeSystemHandle?
            }
            var firstError: LowLevelError? = nil
            do {
                try contentContext.srcHandle.close()
            } catch {
                firstError = error
            }
            switch srcTimesHandle {
                case .some(let srcTimesHandle):
                    try? srcTimesHandle.setTimes(access: srcAccessTime)
                case .none:
                    break
            }
            do {
                try contentContext.dstHandle.close()
            } catch {
                firstError = firstError ?? error
            }
            if let firstError { throw firstError }
        }
        #endif

    }
    

    mutating func startCopyFile(
        itemRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs? = nil,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        precondition(context.itemContext == nil, "There is already an item copy in progress")

        try checkCancellationRequest()

        let path = srcAbsolutePath(of: itemRelativePath)

        #if canImport(WinSDK)
        // Only metadata access: the content is read through a reopen once the target check has passed. Share modes
        // do not apply to such an open, so a source another process keeps from readers can still be skipped. The
        // DACL and the extended attributes are read best effort: a source denying them is copied without them, and
        // the failure reported.
        let srcHandle: UnsafeSystemHandle
        do {
            srcHandle = try openHandleBestEffort(
                forItemAt: path,
                requiredAccess: .readAttributes,
                bestEffortAccess: windowsSrcBestEffortAccessForCopy
            )
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }
        #else
        let srcHandle = try errorCollector.execute(operation: .copyContents) {
            try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly, followSymlink: false))
        }
        guard let srcHandle else { return }
        #endif
        let srcCachedAttrs = switch consume srcAttrs {
            case .some(let srcAttrs): srcAttrs
            case .none: try cacheItemAttrsForCopy(forHandle: srcHandle)
        }
        guard let srcCachedAttrs else { return }

        #if canImport(WinSDK)
        try startCopyFileWindows(from: srcHandle, itemRelativePath: itemRelativePath, srcAttrs: srcCachedAttrs, context: &context)
        #else
        try startCopyFilePosix(from: srcHandle, itemRelativePath: itemRelativePath, srcFileAttrs: srcCachedAttrs, context: &context)
        #endif

    }


    mutating func copyItemStep(context: inout CopyContext) throws(RecursiveCopyAbortError) {
        precondition(context.itemContext != nil, "There is no item copy in progress")
        let itemContext = context.itemContext.take()!
        #if canImport(WinSDK)
        context.itemContext = try copyItemStepWindows(context: itemContext)
        #else
        context.itemContext = try copyItemStepPosix(context: itemContext)
        #endif
    }

}


#if !canImport(WinSDK)

extension CopyItemHandler {

    fileprivate mutating func startCopyFilePosix(
        from srcHandle: consuming UnsafeSystemHandle,
        itemRelativePath: FilePath,
        srcFileAttrs: consuming CachedCopySrcItemAttrs,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        assert(srcFileAttrs.type == .regular, "srcFileAttrs must represent a regular file")

        let dstPath = dstAbsolutePath(of: itemRelativePath)

        let dstHandle: UnsafeSystemHandle
        let tmpDstPath: FilePath

        let dstFileType = Result { () throws(LowLevelError) in try InternalFS.type(ofItemAt: dstPath) }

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
                if dstPath.lastComponent == nil {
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
            let tmpFileResult = try InternalFS.makeTmpFileWithRandomName(
                baseOn: dstPath, 
                openOptions: .init(access: .writeOnly, creation: .assertMissing, followSymlink: false), 
                permissions: creationPermissions
            )
            tmpDstPath = tmpFileResult.path
            dstHandle = tmpFileResult.takeHandle()
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        context.itemContext = .init(
            dstAbsPath: dstPath,
            dstTmpAbsPath: tmpDstPath,
            srcAttrs: srcFileAttrs,
            contentContext: .init(srcHandle: srcHandle, dstHandle: dstHandle)
        )

    }


    fileprivate mutating func copyItemStepPosix(
        context: consuming CopyItemContext
    ) throws(RecursiveCopyAbortError) -> CopyItemContext? {

        let contentResult: ContentStepResult
        do {
            contentResult = try copyItemContentStep(&context.contentContext)
        } catch {
            try? InternalFS.unlink(fileAt: context.dstTmpAbsPath)
            throw error
        }

        switch contentResult {
            case .failure(let error):
                try? InternalFS.unlink(fileAt: context.dstTmpAbsPath)
                try errorCollector.handleError(error, operation: .copyContents)
                return nil
            case .paused:
                return context
            case .completed:
                break
        }

        if options.preserveSrcAccessTime {
            try? context.contentContext.srcHandle.setTimes(access: context.srcAttrs.basicInfo.times.lastAccess, modification: nil)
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
            try? InternalFS.unlink(fileAt: context.dstTmpAbsPath)  // error of this operation is ignored
            throw error
        }

        switch renameFile(at: context.dstTmpAbsPath, to: context.dstAbsPath, replace: options.existingTarget == .overwrite) {
            case .success: break
            case .srcNotDeleted(let error):
                try errorCollector.handleError(error, operation: .releaseResources)
            case .failure(let error):
                try? InternalFS.unlink(fileAt: context.dstTmpAbsPath)
                if !(error.kind == .alreadyExists && options.existingTarget == .skip) {
                    try errorCollector.handleError(error, operation: .copyContents)
                }
                return nil
        }

        //// Atributes are written after the rename to avoid immutable bit block the rename operation.
        try writeCachedItemFlags(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)

        do {
            try context.contentContext.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }

}

#else

extension CopyItemHandler {

    fileprivate mutating func startCopyFileWindows(
        from srcHandle: consuming UnsafeSystemHandle,
        itemRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        assert(srcAttrs.type == .regular, "srcAttrs must represent a regular file")

        let dstPath = dstAbsolutePath(of: itemRelativePath)

        let dstFileType = Result { () throws(LowLevelError) in try InternalFS.type(ofItemAt: dstPath) }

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
                if dstPath.lastComponent == nil {
                    try errorCollector.handleError(error, operation: .copyContents)
                    return
                }
        }

        // The content is read through a reopen without FILE_OPEN_REPARSE_POINT, so that a reparse point owned by a
        // filter rather than a link (a Cloud Files placeholder, a deduplicated file) serves its data as it does to
        // any other reader. A reopen that reaches another file means the item has become a link. The reopen is
        // asynchronous: reads through it leave the access time of the source untouched, as with CopyFileExW.
        let srcDataHandle = try errorCollector.execute(operation: .copyContents) {
            let dataHandle = try srcHandle.reOpen(
                withAccess: [.readData, .readAttributes, .synchronize],
                openOptions: .nonDirectoryFile
            )
            guard try dataHandle.identifier() == srcHandle.identifier() else {
                throw LowLevelError(kind: .unknown)
            }
            return dataHandle
        }
        guard let srcDataHandle else { return }

        // An encrypted source is copied into a file encrypted for the copier alone. This is decided from the file
        // actually read: attributes cached by path may describe an earlier one.
        let isEncrypted = try errorCollector.execute(operation: .copyContents) {
            try srcDataHandle.attributes().contains(.windows.isEncrypted)
        }
        guard let isEncrypted else { return }

        // Named streams are created on the temp file through fresh opens, so unlike everything else they need its
        // DACL to grant write access: whether the source has any must be known before the temp file is created.
        var alternateStreams = try listWindowsAlternateDataStreamsForCopy(forHandle: srcHandle)

        let creationResult = makeWindowsTmpFileForCopy(
            baseOn: dstPath,
            srcSD: srcAttrs.sdView,
            context: context,
            forNamedStreamCopy: !alternateStreams.isEmpty,
            encrypted: isEncrypted
        )

        let finalPermissions: ItemFinalPermissions
        let dstHandle: UnsafeSystemHandle

        switch consume creationResult {
            case .success(let creationResult, let permissions, let permissionCopyError):
                dstHandle = creationResult.takeHandle()
                finalPermissions = permissions
                if let permissionCopyError {
                    do {
                        try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                    } catch {
                        cleanTmpItem(handle: dstHandle)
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
                cleanTmpItem(handle: dstHandle)
                try errorCollector.handleError(error, operation: .copyContents)
                return
            }
        }

        if !alternateStreams.isEmpty, !windowsVolumeSupportsNamedStreams(forHandle: dstHandle) {
            alternateStreams = []
        }

        context.itemContext = .init(
            dstAbsPath: dstPath,
            srcAttrs: srcAttrs,
            dstFinalPermissions: finalPermissions,
            contentContext: .init(
                srcHandle: srcDataHandle,
                dstHandle: dstHandle,
                hasMainStream: true,
                pendingAlternateStreams: alternateStreams
            )
        )

    }


    /// Takes the copy of a regular file or a symbolic link one step further, returning its context while the copy
    /// goes on.
    ///
    /// The content goes through ``copyItemContentStep(_:)``: one block of the main stream of a regular file per step,
    /// then one block of the named streams per step, one stream after another. Once none is left, the extended
    /// attributes, times, DACL and attributes are written, and the temp item is renamed onto its destination through
    /// its handle. A context just made for a link has no stream being copied yet: the step opens its first named
    /// stream, or completes the link at once when none can be opened.
    fileprivate mutating func copyItemStepWindows(context: consuming CopyItemContext) throws(RecursiveCopyAbortError) -> CopyItemContext? {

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
            //// Write the extended attributes, times, permissions and attributes to the temp item if needed.
            try writeCachedExtendedAttributes(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
            try writeCachedFileTimes(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
            switch context.dstFinalPermissions {
                case .some(let finalPermissions):
                    do {
                        try setSecurityDescriptor(forHandle: context.contentContext.dstHandle, with: finalPermissions.view)
                    } catch {
                        try errorCollector.handleError(error, operation: .copyPermissions)
                    }
                case .recovery(let finalPermissions):
                    try? setSecurityDescriptor(forHandle: context.contentContext.dstHandle, with: finalPermissions.view)
                default: break
            }
            try writeCachedItemFlags(forHandle: context.contentContext.dstHandle, cachedAttrs: context.srcAttrs)
        } catch {
            cleanTmpItem(handle: context.contentContext.dstHandle)
            try? context.close(restoringSrcAccessTime: options.preserveSrcAccessTime)
            throw error
        }

        do {
            //// Rename the item to the destination with the handle of its temp item
            if context.contentContext.dstHandle.volumeSupportPosixUnlinkRename() {
                try context.contentContext.dstHandle.posixSemanticRename(to: context.dstAbsPath, replace: options.existingTarget == .overwrite)
            } else {
                try context.contentContext.dstHandle.rename(to: context.dstAbsPath, replace: options.existingTarget == .overwrite)
            }
        } catch {
            cleanTmpItem(handle: context.contentContext.dstHandle)
            try? context.close(restoringSrcAccessTime: options.preserveSrcAccessTime)
            if !(error.kind == .alreadyExists && options.existingTarget == .skip) {
                try errorCollector.handleError(error, operation: .copyContents)
            }
            return nil
        }

        do {
            try context.close(restoringSrcAccessTime: options.preserveSrcAccessTime)
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        return nil

    }


    /// Drops a regular file or a link whose copy does not complete, ignoring errors: removes its temp item and closes
    /// it, without writing back the access time of the source. The content step has closed any named stream and
    /// deleted what was written of it.
    fileprivate func discardCopyItemWindows(context: consuming CopyItemContext) {
        cleanTmpItem(handle: context.contentContext.dstHandle)
        try? context.close(restoringSrcAccessTime: false)
    }

}

#endif

