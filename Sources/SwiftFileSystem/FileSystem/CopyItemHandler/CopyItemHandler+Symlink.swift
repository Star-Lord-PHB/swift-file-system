import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// Copies the symbolic link at `itemRelativePath`. On Windows a link leaves its item context in `context` while one
    /// of its named streams is being copied, the rest of the copy going on in the following steps.
    mutating func copySymlink(
        itemRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs? = nil,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        try checkCancellationRequest()

        #if canImport(WinSDK)

        precondition(context.itemContext == nil, "There is already an item copy in progress")

        // FSCTL_GET_REPARSE_POINT needs no particular access right. The DACL and the extended attributes are read best
        // effort, as for a regular file. The handle is kept: the named streams of the link are opened relative to it.
        let srcHandle: UnsafeSystemHandle
        do {
            srcHandle = try openHandleBestEffort(
                forItemAt: srcAbsolutePath(of: itemRelativePath),
                requiredAccess: .readAttributes,
                bestEffortAccess: windowsSrcBestEffortAccessForCopy,
                platformOpenFlagsDiff: .inserted(.windows.backupSemantics)
            )
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }
        let srcAttrs = switch consume srcAttrs {
            case .some(let srcAttrs): srcAttrs
            case .none: try cacheItemAttrsForCopy(forHandle: srcHandle)
        }
        guard let srcAttrs else { return }

        try copySymlinkWindows(from: srcHandle, itemRelativePath: itemRelativePath, srcAttrs: srcAttrs, context: &context)

        #else

        let srcAttrs = switch consume srcAttrs {
            case .some(let srcAttrs): srcAttrs
            case .none: try cacheItemAttrsForCopy(forItemAt: itemRelativePath)
        }
        guard let srcAttrs else { return }
        assert(srcAttrs.type == .symlink, "srcAttrs must represent a symlink")

        try copySymlinkPosix(itemRelativePath: itemRelativePath, srcAttrs: srcAttrs, context: context)

        #endif

    }

}



#if !canImport(WinSDK)
extension CopyItemHandler {

    // assume that the item at `itemRelativePath` directly points to a symlink (not a regular file or directory)
    fileprivate mutating func copySymlinkPosix(
        itemRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) {

        let srcPath = srcAbsolutePath(of: itemRelativePath)
        let dstPath = dstAbsolutePath(of: itemRelativePath)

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

        let dstTmpPath: FilePath
        do {
            let targetPath = try errorCollector.execute(operation: .copyContents) {
                try InternalFS.readlink(fromSymlinkAt: srcPath)
            }
            guard let targetPath else { return }
            var trialDstTmpPath = nil as FilePath?
            for _ in 0 ..< 24 {
                trialDstTmpPath = InternalFS.makeRandomTmpName(baseOn: dstPath)
                do {
                    try InternalFS.symlink(dstPath: targetPath, linkPath: trialDstTmpPath!)
                    break
                } catch let error where error.kind == .alreadyExists {
                    trialDstTmpPath = nil
                } catch {
                    try errorCollector.handleError(error, operation: .copyContents)
                    return
                }
            }
            guard let trialDstTmpPath else {
                try errorCollector.handleError(.init(kind: .alreadyExists), operation: .copyContents)
                return
            }
            dstTmpPath = trialDstTmpPath
        }

        if options.preserveSrcAccessTime {
            try? InternalFS.setTimes(forItemAt: srcPath, access: srcAttrs.basicInfo.times.lastAccess, modification: nil, followSymlink: false)
        }

        var srcMetadataHandle = nil as UnsafeSystemHandle?
        var dstMetadataHandle = nil as UnsafeSystemHandle?

        do {
            #if canImport(Darwin)
            do {
                if !options.metadataCopyOptions.isEmpty {
                    dstMetadataHandle = try UnsafeSystemHandle.open(
                        at: dstTmpPath, 
                        openOptions: .init(access: .readOnly, followSymlink: false)
                    )
                }
            } catch {
                try errorCollector.handleError(error, operation: .copyMetadata)
            }
            do {
                let copyEAOrAclRequired = options.metadataCopyOptions.contains(.extendedAttributes) 
                    || options.metadataCopyOptions.contains([.darwinACL, .permissions])
                if dstMetadataHandle != nil, copyEAOrAclRequired {
                    srcMetadataHandle = try UnsafeSystemHandle.open(
                        at: srcPath, 
                        openOptions: .init(access: .readOnly, followSymlink: false)
                    )
                }
            } catch {
                if options.metadataCopyOptions.contains(.extendedAttributes) {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
                if options.metadataCopyOptions.contains([.darwinACL, .permissions]) {
                    try errorCollector.handleError(error, operation: .copyDarwinACL)
                }
            }
            if dstMetadataHandle != nil {
                if srcMetadataHandle != nil {
                    try copyDarwinExtendedAttrs(fromHandle: srcMetadataHandle!, toHandle: dstMetadataHandle!)
                }
                try writeCachedFileTimes(forHandle: dstMetadataHandle!, cachedAttrs: srcAttrs)
                try writeCachedOwnershipAndPermissions(forHandle: dstMetadataHandle!, cachedAttrs: srcAttrs)
                if srcMetadataHandle != nil {
                    try copyDarwinACL(fromHandle: srcMetadataHandle!, toHandle: dstMetadataHandle!)
                }
            }
            #else
            try writeCachedFileTimes(forItemAt: dstTmpPath, cachedAttrs: srcAttrs, ignoringErrorIf: { $0.kind == .unsupported })
            try writeCachedOwnershipAndPermissions(forItemAt: dstTmpPath, cachedAttrs: srcAttrs)
            #endif
        } catch {
            try? InternalFS.unlink(fileAt: dstTmpPath)
            throw error
        }

        switch renameFile(at: dstTmpPath, to: dstPath, replace: options.existingTarget == .overwrite) {
            case .success: break
            case .srcNotDeleted(let error):
                try errorCollector.handleError(error, operation: .releaseResources)
            case .failure(let error):
                try? InternalFS.unlink(fileAt: dstTmpPath)
                if !(error.kind == .alreadyExists && options.existingTarget == .skip) {
                    try errorCollector.handleError(error, operation: .copyContents)
                }
                return
        }

        #if canImport(Darwin)
        if dstMetadataHandle != nil {
            try writeCachedItemFlags(forHandle: dstMetadataHandle!, cachedAttrs: srcAttrs)
        }
        #else
        try writeCachedItemFlags(forItemAt: dstPath, cachedAttrs: srcAttrs)
        #endif

        do {
            try srcMetadataHandle?.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

        do {
            try dstMetadataHandle?.close()
        } catch { try errorCollector.handleError(error, operation: .releaseResources) }

    }

}
#endif



#if canImport(WinSDK)
extension CopyItemHandler {

    fileprivate func readReparsePointDataBuffer(forHandle handle: borrowing UnsafeSystemHandle) throws(LowLevelError) -> UnsafeOwnedMutableAutoPointer<MAPPED_REPARSE_DATA_BUFFER> {

        let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
            byteCount: Int(MAXIMUM_REPARSE_DATA_BUFFER_SIZE), 
            alignment: MemoryLayout<UInt8>.alignment
        ).assumingMemoryBound(to: MAPPED_REPARSE_DATA_BUFFER.self)

        var bytesReturned = 0 as DWORD

        try execThrowingCFunction {
            DeviceIoControl(
                handle.unsafeRawHandle, 
                DWORD(FSCTL_GET_REPARSE_POINT), 
                nil, 0, 
                buffer.unsafeRawPtr, DWORD(MAXIMUM_REPARSE_DATA_BUFFER_SIZE), &bytesReturned, nil
            )
        } 

        guard buffer.pointee.ReparseTag == IO_REPARSE_TAG_SYMLINK else {
            throw .init(kind: .notASymlink)
        }

        return buffer

    }

    fileprivate func makeReparsePoint(
        forHandle handle: borrowing UnsafeSystemHandle, 
        reparseDataBuffer: borrowing UnsafeOwnedMutableAutoPointer<MAPPED_REPARSE_DATA_BUFFER>
    ) throws(LowLevelError) {

        try execThrowingCFunction {
            DeviceIoControl(
                handle.unsafeRawHandle,
                DWORD(FSCTL_SET_REPARSE_POINT),
                reparseDataBuffer.unsafeRawPtr,
                DWORD(reparseDataBuffer.pointee.ReparseDataLength + 8),
                nil, 0, nil, nil
            )
        }

    }


    /// Copies the symbolic link at `itemRelativePath`.
    ///
    /// The link is read through `srcHandle`, a handle to the link itself opened for metadata only like the source of a
    /// regular file, and its reparse data is written as is onto a temp item of the same kind: a directory for a
    /// directory link, a file for a file link. The reparse data does not tell one from the other. The temp item then
    /// goes through the item context as a regular file does after its main stream: the named streams of the link, its
    /// metadata, and the rename onto its destination.
    fileprivate mutating func copySymlinkWindows(
        from srcHandle: consuming UnsafeSystemHandle,
        itemRelativePath: FilePath,
        srcAttrs: consuming CachedCopySrcItemAttrs,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        assert(srcAttrs.type == .symlink, "srcAttrs must represent a symlink")

        let srcPath = srcAbsolutePath(of: itemRelativePath)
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

        let reparseDataBuffer: UnsafeOwnedMutableAutoPointer<MAPPED_REPARSE_DATA_BUFFER>
        do {
            reparseDataBuffer = try readReparsePointDataBuffer(forHandle: srcHandle)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        // The link has been read: an exit before its copy goes on through its item context writes the access time of
        // the source back by path. The item context writes it back itself once the link is copied.
        let srcAccessTime = srcAttrs.basicInfo.times.lastAccess
        var restoresSrcAccessTimeOnExit = options.preserveSrcAccessTime
        defer {
            if restoresSrcAccessTimeOnExit {
                try? InternalFS.setTimes(forItemAt: srcPath, access: srcAccessTime, modification: nil, followSymlink: false)
            }
        }

        // The named streams of the link itself, which are created on the temp item through fresh opens: whether the
        // link has any must be known before the temp item is created.
        var alternateStreams = try listWindowsAlternateDataStreamsForCopy(forHandle: srcHandle)

        // The named streams of an encrypted link are not copied: nothing would encrypt them on the destination, unlike
        // the temp file of an encrypted regular file, which is created encrypted.
        if !alternateStreams.isEmpty {
            do throws(LowLevelError) {
                if try srcHandle.attributes().contains(.windows.isEncrypted) {
                    throw .init(kind: .unsupported)
                }
            } catch {
                alternateStreams = []
                try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
            }
        }

        let dstHandle: UnsafeSystemHandle
        let finalPermissions: ItemFinalPermissions

        if srcAttrs.basicInfo.attributes.contains(.windows.isDirectory) {

            var requiredAccessForNonExclusiveCreate = [.readAttributes, .writeAttributes, .delete, .synchronize] as WindowsAccessMask
            if srcAttrs.extendedAttributes != nil { requiredAccessForNonExclusiveCreate.insert(.writeExtendedAttrs) }

            let creationResult = makeWindowsTmpItem(
                parentPath: dstPath.removingLastComponent(), 
                srcSD: srcAttrs.sdView, 
                context: context, 
                requiredAccessForNonExclusiveCreate: requiredAccessForNonExclusiveCreate, 
                forNamedStreamCopy: !alternateStreams.isEmpty,
                isDir: true,
                creationOperation: { _, permissions throws(LowLevelError) in
                    for _ in 0 ..< 24 {
                        let trialPath = InternalFS.makeRandomTmpName(baseOn: dstPath)
                        do throws(LowLevelError) {
                            if let permissions {
                                try InternalFS.mkdir(at: trialPath, permissions: permissions)
                            } else {
                                try InternalFS.mkdir(at: trialPath, permissions: nil)
                            }
                            return trialPath
                        } catch let error where error.kind == .alreadyExists {
                            continue
                        } catch {
                            throw error
                        }
                    }
                    throw .init(kind: .alreadyExists)
                }
            )

            let tmpDstPath: FilePath

            switch consume creationResult {
                case .success(let tmpPath, let permissions, let permissionCopyError):
                    tmpDstPath = tmpPath
                    finalPermissions = permissions
                    if let permissionCopyError {
                        do {
                            try errorCollector.handleError(permissionCopyError, operation: .copyPermissions)
                        } catch {
                            try? InternalFS.setAttributes(forItemAt: tmpDstPath, attributes: .windows.isNormal, followSymlink: false)
                            try? InternalFS.rmdir(at: tmpDstPath)
                            throw error
                        }
                    }
                case .failure(let error, let operation):
                    try errorCollector.handleError(error, operation: operation)
                    return
            }

            // One handle for everything that follows, as the creation handle of a temp file: the reparse point, the
            // named streams, the metadata, the cleanup and the rename.
            do {
                var bestEffortAccess = [WindowsAccessMask]()
                if finalPermissions.hasNonFinalizedPermissions { bestEffortAccess.append(.writeDAC) }
                if srcAttrs.extendedAttributes != nil { bestEffortAccess.append(.writeExtendedAttrs) }
                if srcAttrs.ownership.isNotEmpty {
                    if !finalPermissions.hasNonFinalizedPermissions {
                        bestEffortAccess.append(.writeDAC)
                    }
                    bestEffortAccess.append(.writeOwner)
                    bestEffortAccess.append(.readControl)
                }
                dstHandle = try openHandleBestEffort(
                    forItemAt: tmpDstPath,
                    requiredAccess: [.readAttributes, .writeAttributes, .delete],
                    bestEffortAccess: bestEffortAccess,
                    platformOpenFlagsDiff: .inserted(.windows.backupSemantics)
                )
            } catch {
                try? InternalFS.setAttributes(forItemAt: tmpDstPath, attributes: .windows.isNormal, followSymlink: false)
                try? InternalFS.rmdir(at: tmpDstPath)
                try errorCollector.handleError(error, operation: .copyContents)
                return
            }

        } else {

            let creationResult = makeWindowsTmpFileForCopy(
                baseOn: dstPath,
                srcSD: srcAttrs.sdView,
                context: context,
                forNamedStreamCopy: !alternateStreams.isEmpty,
                forOwnershipCopy: srcAttrs.ownership.isNotEmpty,
                encrypted: false
            )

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

        }

        // The temp item is still empty, as a symlink reparse point requires of a file (an empty unnamed data stream)
        // and of a directory (no entries). Named streams do not prevent it.
        do {
            try makeReparsePoint(forHandle: dstHandle, reparseDataBuffer: reparseDataBuffer)
        } catch {
            cleanTmpItem(handle: dstHandle)
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        if !alternateStreams.isEmpty, !windowsVolumeSupportsNamedStreams(forHandle: dstHandle) {
            alternateStreams = []
        }

        restoresSrcAccessTimeOnExit = false
        context.itemContext = .init(
            dstAbsPath: dstPath,
            srcAttrs: srcAttrs,
            dstFinalPermissions: finalPermissions,
            contentContext: .init(
                srcHandle: srcHandle,
                dstHandle: dstHandle,
                hasMainStream: false,
                pendingAlternateStreams: alternateStreams
            )
        )
        try copyItemStep(context: &context)

    }

}
#endif
