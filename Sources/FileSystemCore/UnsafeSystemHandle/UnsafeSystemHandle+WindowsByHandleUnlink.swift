import SystemPackage
import PlatformCLib



#if canImport(WinSDK)
extension UnsafeSystemHandle {

    package func volumeSupportPosixUnlinkRename() -> Bool {
        var fileSystemFlags = 0 as DWORD
        let success = GetVolumeInformationByHandleW(unsafeRawHandle, nil, 0, nil, nil, &fileSystemFlags, nil, 0)
        guard success else { return false }
        return fileSystemFlags & DWORD(FILE_SUPPORTS_POSIX_UNLINK_RENAME) != 0
    }

    package func posixSemanticRename(
        to dstPath: FilePath, 
        relativeTo dstParentHandle: UnsafeUnownedSystemHandle? = nil, 
        replace: Bool = false
    ) throws(LowLevelError) {

        if dstParentHandle != nil {
            precondition(dstPath.isRelative, "dstPath must be relative when dstParentHandle is provided")
        }

        let pathToUse = if dstParentHandle != nil {
            dstPath
        } else {
            // The NT layer does not resolve working-directory-relative names.
            try Self.windowsFullPath(of: dstPath)
        }

        let nameBytes = pathToUse.length * MemoryLayout<WCHAR>.size
        // FILE_RENAME_INFO already reserves one WCHAR, which holds the terminator.
        let infoSize = MemoryLayout<FILE_RENAME_INFO>.size + nameBytes

        let infoBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: infoSize,
            alignment: MemoryLayout<FILE_RENAME_INFO>.alignment
        )
        defer { infoBuffer.deallocate() }
        infoBuffer.initializeMemory(as: UInt8.self, repeating: 0, count: infoSize)

        let info = infoBuffer.assumingMemoryBound(to: FILE_RENAME_INFO.self)
        info.pointee.Flags = DWORD(FILE_RENAME_FLAG_POSIX_SEMANTICS)
            | (replace ? DWORD(FILE_RENAME_FLAG_REPLACE_IF_EXISTS) : 0)
        info.pointee.RootDirectory = dstParentHandle?.unsafeRawHandle
        info.pointee.FileNameLength = DWORD(nameBytes)

        let nameOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \.FileName)!
        pathToUse.withPlatformString { dstPtr in
            (infoBuffer + nameOffset).copyMemory(from: dstPtr, byteCount: nameBytes)
        }

        try execThrowingCFunction {
            if dstParentHandle != nil {
                NtRenameFileByHandleEx(unsafeRawHandle, infoBuffer, DWORD(infoSize))
            } else {
                SetFileInformationByHandle(unsafeRawHandle, FileRenameInfoEx, infoBuffer, DWORD(infoSize))
            }
        } onError: { () throws(LowLevelError) in
            let error = LowLevelError.fromLastError()
            switch error?.systemCode {
                // On the replace path the kernel reports a directory destination with
                // the same code as a genuine permission problem.
                case .accessDenied where replace:
                    throw error!.overridingKind(.windows.permissionDeniedOrIsADirectory)
                default:
                    throw error ?? .unknown
            }
        }

    }


    /// Deletes the item through this handle, which holds `DELETE`, with POSIX semantics: its name is gone once the
    /// handle is closed, even while other handles to it stay open. Without `ignoringReadOnlyAttribute`, an item with
    /// the READONLY attribute is not deleted, and the deletion fails with `ERROR_ACCESS_DENIED`.
    ///
    /// The volume must report `FILE_SUPPORTS_POSIX_UNLINK_RENAME`; see ``unlink()`` otherwise.
    package func posixSemanticUnlink(ignoringReadOnlyAttribute: Bool) throws(LowLevelError) {

        var info = FILE_DISPOSITION_INFO_EX()
        info.Flags = DWORD(FILE_DISPOSITION_FLAG_DELETE) 
                     | DWORD(FILE_DISPOSITION_FLAG_POSIX_SEMANTICS) 
                     | (ignoringReadOnlyAttribute ? DWORD(FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE) : 0)

        try execThrowingCFunction {
            SetFileInformationByHandle(unsafeRawHandle, FileDispositionInfoEx, &info, DWORD(MemoryLayout<FILE_DISPOSITION_INFO_EX>.size))
        }

    }


    private func _rename(
        to dstPath: FilePath, 
        relativeTo dstParentHandle: UnsafeUnownedSystemHandle? = nil, 
        replace: Bool = false
    ) throws(LowLevelError) {

        let pathToUse = if dstParentHandle != nil {
            dstPath
        } else {
            // The NT layer does not resolve working-directory-relative names.
            try Self.windowsFullPath(of: dstPath)
        }

        let nameBytes = pathToUse.length * MemoryLayout<WCHAR>.size
        // FILE_RENAME_INFO already reserves one WCHAR, which holds the terminator.
        let infoSize = MemoryLayout<FILE_RENAME_INFO>.size + nameBytes

        let infoBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: infoSize,
            alignment: MemoryLayout<FILE_RENAME_INFO>.alignment
        )
        defer { infoBuffer.deallocate() }
        infoBuffer.initializeMemory(as: UInt8.self, repeating: 0, count: infoSize)

        let info = infoBuffer.assumingMemoryBound(to: FILE_RENAME_INFO.self)
        info.pointee.ReplaceIfExists = replace ? 1 : 0
        info.pointee.RootDirectory = dstParentHandle?.unsafeRawHandle
        info.pointee.FileNameLength = DWORD(nameBytes)

        let nameOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \.FileName)!
        pathToUse.withPlatformString { dstPtr in
            (infoBuffer + nameOffset).copyMemory(from: dstPtr, byteCount: nameBytes)
        }

        try execThrowingCFunction {
            if dstParentHandle != nil {
                NtRenameFileByHandle(unsafeRawHandle, infoBuffer, DWORD(infoSize))
            } else {
                SetFileInformationByHandle(unsafeRawHandle, FileRenameInfo, infoBuffer, DWORD(infoSize))
            }
        }

    }


    /// Renames the item without POSIX semantics, for volumes lacking `FILE_SUPPORTS_POSIX_UNLINK_RENAME`.
    ///
    /// `FileRenameInfo` never replaces an entry carrying the DIRECTORY attribute, so when replacing is
    /// requested such a destination is deleted through its own handle first: an empty directory for a
    /// directory source, a directory symlink or junction for any other source. Unlike
    /// ``posixSemanticRename(to:relativeTo:replace:)`` this takes several steps, and a deleted destination only goes
    /// once every other handle to it is closed. With `dstParentHandle`, `dstPath` is a relative path naming the
    /// destination in that directory.
    package func rename(
        to dstPath: FilePath,
        relativeTo dstParentHandle: UnsafeUnownedSystemHandle? = nil, 
        replace: Bool = false
    ) throws(LowLevelError) {

        if dstParentHandle != nil {
            precondition(dstPath.isRelative, "dstPath must be relative when dstParentHandle is provided")
        }

        // No data or delete access, so neither the entry's DACL nor the share modes of other
        // handles block the inspection.
        func openDstHandle() throws(LowLevelError) -> UnsafeSystemHandle {
            if let dstParentHandle {
                return try dstParentHandle.reOpen(at: dstPath, withAccess: .readAttributes, openOptions: .openReparsePoint)
            } else {
                return try UnsafeSystemHandle.open(
                    at: dstPath,
                    openOptions: .init(
                        access: .none,
                        creation: .never,
                        followSymlink: false,
                        platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                        windowsExtraAccess: .readAttributes,
                        windowsShareMode: [.read, .write, .delete]
                    )
                )
            }
        }

        func unlinkAndClose(_ dstHandle: consuming UnsafeSystemHandle) throws(LowLevelError) {
            let deleteHandle = try dstHandle.reOpen(withAccess: .delete, openOptions: .openReparsePoint)
            try deleteHandle.unlink()
            try deleteHandle.close()
            try dstHandle.close()
        }

        do {
            try _rename(to: dstPath, relativeTo: dstParentHandle, replace: false)
            return
        } catch let error where replace && error.kind == .alreadyExists {
            // The existing destination is replaced below.
        } catch let error where replace && error.systemCode == .accessDenied {
            throw error.overridingKind(.windows.permissionDeniedOrIsADirectory)
        }

        do throws(LowLevelError) {

            if try type() != .directory {
                do throws(LowLevelError) {
                    try _rename(to: dstPath, relativeTo: dstParentHandle, replace: true)
                } catch let error where error.systemCode == .accessDenied {
                    // A destination that cannot be inspected keeps the original error.
                    guard let dstHandle = try? openDstHandle() else { throw error }
                    // Only a directory symlink or junction is deleted and retried. A real directory
                    // (non-surrogate reparse ones such as cloud placeholders included) keeps the error.
                    guard
                        (try? dstHandle.attributes())?.contains(.windows.isDirectory) == true,
                        let dstKind = try? dstHandle.type(), dstKind != .directory
                    else { throw error }
                    try unlinkAndClose(dstHandle)
                    try _rename(to: dstPath, relativeTo: dstParentHandle, replace: true)
                }
                return
            }

            // A directory only replaces an empty directory, which is deleted first.
            do throws(LowLevelError) {
                let dstHandle = try openDstHandle()
                guard try dstHandle.type() == .directory else {
                    throw .init(kind: .notADirectory)
                }
                // The source itself under another spelling, e.g. its 8.3 short name, which FAT reports
                // as a collision: there is nothing to replace, and deleting it would lose the source.
                // A directory has no other hard links, so the same identifier means the same entry.
                if try identifier() == dstHandle.identifier() { return }
                try unlinkAndClose(dstHandle)
            } catch let error where error.kind == .notFound {
                // Only a destination that vanished since the first attempt is ignored.
            }

            try _rename(to: dstPath, relativeTo: dstParentHandle, replace: true)

        } catch let error where error.systemCode == .accessDenied {
            throw error.overridingKind(.windows.permissionDeniedOrIsADirectory)
        }

    }


    /// Deletes the item through this handle, which holds `DELETE`, once every handle to it is closed. An item with the
    /// READONLY attribute is not deleted, and the deletion fails with `ERROR_ACCESS_DENIED`.
    package func unlink() throws(LowLevelError) {

        var info = FILE_DISPOSITION_INFO()
        info.DeleteFileA = 1

        try execThrowingCFunction {
            SetFileInformationByHandle(unsafeRawHandle, FileDispositionInfo, &info, DWORD(MemoryLayout<FILE_DISPOSITION_INFO>.size))
        }

    }


    /// The first buffer holds `MAX_PATH` `WCHAR`s rather than the size a call without one reports: for `.` while the
    /// working directory is a volume root, `GetFullPathNameW` reports 3 for `C:\`, which needs 4, and given a buffer
    /// of 3 writes `C:` and returns as if it had succeeded.
    private static func windowsFullPath(of path: FilePath) throws(LowLevelError) -> FilePath {
        try path.withPlatformStringTypedThrow { pathPtr throws(LowLevelError) in
            try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
                // The length written without the terminator, or the capacity needed with it.
                let length = Int(GetFullPathNameW(pathPtr, DWORD(buffer.count), buffer.baseAddress, nil))
                guard length > 0 else { try LowLevelError.assertError(fallbackToUnknownError: true) }
                guard length < buffer.count else { return .retry(requiredCapacity: length) }
                return .result(FilePath(platformString: buffer.baseAddress!))
            }
        }
    }

}
#endif
