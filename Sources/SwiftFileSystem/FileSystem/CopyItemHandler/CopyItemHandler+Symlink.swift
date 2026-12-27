import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    /// Copies the symbolic link `itemName`, the copy root included, from the basic info read of it: through the handle
    /// its copy goes on with on Windows, by name on POSIX. On Windows a link leaves its item context in `context` while
    /// one of its named streams is being copied, the rest of the copy going on in the following steps.
    mutating func copySymlink(
        itemName: ItemName,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        try checkCancellationRequest()

        #if canImport(WinSDK)

        precondition(context.itemContext == nil, "There is already an item copy in progress")

        // FSCTL_GET_REPARSE_POINT needs no particular access right. The DACL and the extended attributes are read best
        // effort, as for a regular file. The handle is kept: the named streams of the link are opened relative to it.
        let srcHandle: UnsafeSystemHandle
        do {
            srcHandle = try openWindowsSrcMetadataHandle(
                forItemAt: resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle)),
                requireSynchronize: true,
                allowDir: true
            )
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }
        guard let basicInfo = try readSrcBasicInfo(forHandle: srcHandle) else { return }

        try copySymlinkWindows(from: srcHandle, itemName: itemName, basicInfo: basicInfo, context: &context)

        #else

        guard let basicInfo = try readSrcBasicInfo(forItemAt: resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle))) else {
            return
        }

        try copySymlinkPosix(itemName: itemName, basicInfo: basicInfo, context: context)

        #endif

    }

}



#if !canImport(WinSDK)
extension CopyItemHandler {

    // Copies the symbolic link `itemName` from `basicInfo`, read of it by name; an item that is no longer a link is
    // reported (`.unknown`)
    fileprivate mutating func copySymlinkPosix(
        itemName: ItemName,
        basicInfo: BasicInfo,
        context: borrowing CopyContext
    ) throws(RecursiveCopyAbortError) {

        guard basicInfo.type == .symlink else {
            try errorCollector.handleError(.init(kind: .unknown), operation: .copyContents)
            return
        }

        let resolvedSrcItemName = resolveItemName(itemName, relativeTo: .src(context.dirStackTopSrcDirHandle))
        let resolvedDstItemName = resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle))

        let dstFileType = Result { () throws(LowLevelError) in 
            try Self.type(of: resolvedDstItemName)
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
                if itemName.isCopyRoot, dstAbsolutePath(of: "").lastComponent == nil {
                    try errorCollector.handleError(error, operation: .copyContents)
                    return
                }
        }

        // The link is read from here on: every exit writes its access time back, by name, once the copy is done with
        // the source, the Darwin extended attributes and ACL included. On Linux readlink pushes the access time of a
        // link, even when it fails.
        defer {
            if options.preserveSrcAccessTime {
                Self.restoreSrcAccessTime(forItemAt: resolvedSrcItemName, srcBasicInfo: basicInfo)
            }
        }

        let srcMetadata = try completeSrcMetadata(basicInfo, forItemAt: resolvedSrcItemName)

        let dstTmpName: DstTmpItemName
        do {
            let targetPath: FilePath
            do {
                if let dirHandle = resolvedSrcItemName.dirHandle {
                    targetPath = try InternalFS.readlinkat(dir: dirHandle, relativePath: resolvedSrcItemName.path)
                } else {
                    targetPath = try InternalFS.readlink(fromSymlinkAt: resolvedSrcItemName.path)
                }
            } catch {
                try errorCollector.handleError(error, operation: .copyContents)
                return
            }
            do {
                dstTmpName = try Self.makeTmpSymlink(baseOn: resolvedDstItemName, target: targetPath).tmpItemName
            } catch {
                try errorCollector.handleError(error, operation: .copyContents)
                return
            }
        }

        let resolvedDstTmpName = resolveItemName(dstTmpName, dstParentDirHandle: context.dirStackTopDstDirHandle)

        var srcMetadataHandle = nil as UnsafeSystemHandle?
        var dstMetadataHandle = nil as UnsafeSystemHandle?

        do {
            #if canImport(Darwin)
            do {
                if options.hasMetadataToCopy {
                    dstMetadataHandle = try Self.openHandle(forItemAt: resolvedDstTmpName, access: .readOnly)
                }
            } catch {
                try errorCollector.handleError(error, operation: .copyMetadata)
            }
            let copyEARequired = options.metadataCopyOptions.contains(.extendedAttributes)
            let copyDarwinACLRequired = options.metadataCopyOptions.contains([.darwinACL, .permissions])
            do {
                if dstMetadataHandle != nil, copyEARequired || copyDarwinACLRequired {
                    srcMetadataHandle = try Self.openHandle(forItemAt: resolvedSrcItemName, access: .readOnly)
                }
            } catch {
                if copyEARequired {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
                if copyDarwinACLRequired {
                    try errorCollector.handleError(error, operation: .copyDarwinACL)
                }
            }
            if dstMetadataHandle != nil {
                if srcMetadataHandle != nil {
                    try copyPosixExtendedAttributes(
                        fromHandle: srcMetadataHandle!,
                        toHandle: dstMetadataHandle!,
                        srcMetadata: srcMetadata
                    )
                }
                try writeFileTimes(forHandle: dstMetadataHandle!, srcMetadata: srcMetadata)
                try writeOwnershipAndPermissions(forHandle: dstMetadataHandle!, srcMetadata: srcMetadata)
                if srcMetadataHandle != nil {
                    try copyDarwinACL(fromHandle: srcMetadataHandle!, toHandle: dstMetadataHandle!)
                }
            }
            #else
            #if os(FreeBSD)
            let srcFullPath = switch itemName {
                case .copyRoot:
                    srcAbsolutePath(of: .init(root: nil))
                case .name(let name):
                    srcAbsolutePath(of: context.currentDirRelativePath.appending(name))
            }
            let dstTmpFullPath = switch dstTmpName {
                case .fullPath(let path):
                    path
                case .name(let name):
                    dstAbsolutePath(of: context.currentDirRelativePath.appending(name))
            }
            try copyPosixExtendedAttributes(
                fromItemAt: srcFullPath,
                toItemAt: dstTmpFullPath,
                srcMetadata: srcMetadata
            )
            #endif
            try writeFileTimes(
                forItemAt: resolvedDstTmpName, srcMetadata: srcMetadata, 
                ignoringErrorIf: { $0.kind == .unsupported }
            )
            try writeOwnershipAndPermissions(forItemAt: resolvedDstTmpName, srcMetadata: srcMetadata)
            #endif
        } catch {
            try? Self.unlinkItem(at: resolvedDstTmpName)
            throw error
        }

        switch Self.renameTmpFile(at: resolvedDstTmpName, to: resolvedDstItemName, replace: options.existingTarget == .overwrite) {
            case .success: break
            case .srcNotDeleted(let error):
                try errorCollector.handleError(error, operation: .releaseResources)
            case .failure(let error):
                try? Self.unlinkItem(at: resolvedDstTmpName)
                if !(error.kind == .alreadyExists && options.existingTarget == .skip) {
                    try errorCollector.handleError(error, operation: .copyContents)
                }
                return
        }

        #if canImport(Darwin)
        if dstMetadataHandle != nil {
            try writeFileAttributes(forHandle: dstMetadataHandle!, srcMetadata: srcMetadata)
        }
        #else
        try writeFileAttributes(forItemAt: resolvedDstItemName, srcMetadata: srcMetadata)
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


    /// Copies the symbolic link `itemName` from `basicInfo`, the basic info read of it through `srcHandle`.
    ///
    /// The link is read through `srcHandle`, a handle to the link itself opened for metadata only like the source of a
    /// regular file, and its reparse data is written as is onto a temp item of the same kind: a directory for a
    /// directory link, a file for a file link. The reparse data does not tell one from the other. The temp item then
    /// goes through the item context as a regular file does after its main stream: the named streams of the link, its
    /// metadata, and the rename onto its destination.
    fileprivate mutating func copySymlinkWindows(
        from srcHandle: consuming UnsafeSystemHandle,
        itemName: ItemName,
        basicInfo: BasicInfo,
        context: inout CopyContext
    ) throws(RecursiveCopyAbortError) {

        guard basicInfo.type == .symlink else {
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
                if itemName.isCopyRoot, dstAbsolutePath(of: "").lastComponent == nil {
                    try errorCollector.handleError(error, operation: .copyContents)
                    return
                }
        }

        // The link is read from here on, through its reparse data: an exit before its copy goes on through its item
        // context writes the access time of the source back as the item context does. The item context, made as read,
        // writes it back itself on every exit once it exists.
        var srcHandle = Optional(srcHandle)
        defer {
            if let readHandle = srcHandle.take() {
                try? Self.closeSrcHandle(
                    readHandle,
                    restoringAccessTimeWith: options.preserveSrcAccessTime ? basicInfo : nil
                )
            }
        }

        let srcMetadata = try completeSrcMetadata(basicInfo, forHandle: srcHandle!)

        let reparseDataBuffer: UnsafeOwnedMutableAutoPointer<MAPPED_REPARSE_DATA_BUFFER>
        do {
            reparseDataBuffer = try readReparsePointDataBuffer(forHandle: srcHandle!)
        } catch {
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        // The named streams of the link itself, which are created on the temp item through fresh opens: whether the
        // link has any must be known before the temp item is created.
        var alternateDataStreams = try listAlternateDataStreams(forHandle: srcHandle!)

        // The named streams of an encrypted link are not copied: nothing would encrypt them on the destination, unlike
        // the temp file of an encrypted regular file, which is created encrypted.
        if !alternateDataStreams.isEmpty {
            do throws(LowLevelError) {
                if try srcHandle!.attributes().contains(.windows(.isEncrypted)) {
                    throw .init(kind: .unsupported)
                }
            } catch {
                alternateDataStreams = []
                try errorCollector.handleError(error, operation: .copyAlternateDataStreams)
            }
        }

        let creationResult = if basicInfo.attributes.contains(.windows(.isDirectory)) {
            makeTmpDirChoosingDacl(
                baseOn: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
                srcMetadata: srcMetadata,
                context: context,
                forAlternateDataStreamCopy: !alternateDataStreams.isEmpty
            )
        } else {
            makeTmpFileChoosingDacl(
                baseOn: resolveItemName(itemName, relativeTo: .dst(context.dirStackTopDstDirHandle)),
                srcMetadata: srcMetadata,
                context: context,
                forAlternateDataStreamCopy: !alternateDataStreams.isEmpty,
                encrypted: false
            )
        }

        let dstHandle: UnsafeSystemHandle
        let finalPermissions: WindowsItemFinalPermissions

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

        // The temp item is still empty, as a symlink reparse point requires of a file (an empty unnamed data stream)
        // and of a directory (no entries). Named streams do not prevent it.
        do {
            try makeReparsePoint(forHandle: dstHandle, reparseDataBuffer: reparseDataBuffer)
        } catch {
            Self.unlinkItem(handle: dstHandle)
            try errorCollector.handleError(error, operation: .copyContents)
            return
        }

        if !alternateDataStreams.isEmpty, !Self.windowsVolumeSupportsAlternateDataStreams(forHandle: dstHandle) {
            alternateDataStreams = []
        }

        context.itemContext = .init(
            itemName: itemName,
            srcMetadata: srcMetadata,
            dstFinalPermissions: finalPermissions,
            restoresSrcAccessTime: options.preserveSrcAccessTime,
            contentContext: .init(
                srcHandle: srcHandle.take()!,
                dstHandle: dstHandle,
                hasMainStream: false,
                pendingAlternateDataStreams: alternateDataStreams,
                srcContentRead: true
            )
        )
        try copyItemStep(context: &context)

    }

}
#endif
