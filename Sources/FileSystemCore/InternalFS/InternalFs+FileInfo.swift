import PlatformCLib
import CFileSystem
import SystemPackage



extension InternalFS {
    
    package static func ustat(_ path: FilePath) throws(LowLevelError) -> PlatformInteropTypes.Stat {
        
        var st = PlatformInteropTypes.Stat.PlatformStat()
        
        #if canImport(WinSDK)
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                _stat64(pathPtr, &st)
            }
        }
        #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                stat(pathPtr, &st)
            }
        }
        #else
        try execThrowingCFunction {
            path.withPlatformString { pathStr in
                _statx(AT_FDCWD, pathStr, 0, &st)
            }
        }
        #endif
        
        return .init(platformStat: st)
        
    }
    
    
    #if !canImport(WinSDK)
    package static func ulstat(_ path: FilePath) throws(LowLevelError) -> PlatformInteropTypes.Stat {
        
        var st = PlatformInteropTypes.Stat.PlatformStat()
        
        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                lstat(pathPtr, &st)
            }
        }
        #else
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                _statx(AT_FDCWD, pathPtr, AT_SYMLINK_NOFOLLOW, &st)
            }
        }
        #endif
        
        return .init(platformStat: st)
        
    }

    
    package static func fstatat(
        dir dirHandle: UnsafeUnownedSystemHandle, 
        relativePath: FilePath, 
        followSymlink: Bool
    ) throws(LowLevelError) -> PlatformInteropTypes.Stat {

        precondition(relativePath.isRelative, "The path must be relative")

        var st = PlatformInteropTypes.Stat.PlatformStat()

        var flags = 0 as Int32
        if !followSymlink { flags |= AT_SYMLINK_NOFOLLOW }

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in
                PlatformCLib.fstatat(dirHandle.unsafeRawHandle, pathPtr, &st, flags)
            }
        }
        #else
        if relativePath.isEmpty { flags |= AT_EMPTY_PATH }
        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in
                _statx(dirHandle.unsafeRawHandle, pathPtr, flags, &st)
            }
        }
        #endif

        return .init(platformStat: st)

    }
    #endif


    #if canImport(WinSDK)
    /// A faster path for getting information of files without opening a handle: queries the item
    /// with `GetFileInformationByName`, which does not follow a reparse point at the item itself.
    ///
    /// Returns `false` when the caller should fall back to the handle-based method: the function is
    /// unavailable, or it failed with an error other than one from resolving the name. File systems
    /// and redirectors without the query by name fail it even for an item a handle can query, e.g.
    /// FAT and exFAT with `ERROR_INVALID_PARAMETER` and SMB with `ERROR_NOT_SUPPORTED`.
    private static func queryInformationByName<Info>(
        forItemAt path: FilePath,
        infoClass: FILE_INFO_BY_NAME_CLASS,
        into info: inout Info
    ) throws(LowLevelError) -> Bool {

        guard let GetFileInformationByNameFuncPtr = getGetFileInformationByNameFuncPtr() else { return false }

        do {
            try execThrowingCFunction {
                withUnsafeMutableBytes(of: &info) { infoBuffer in
                    path.withPlatformString { pathPtr in
                        GetFileInformationByNameFuncPtr(pathPtr, infoClass, infoBuffer.baseAddress, DWORD(infoBuffer.count)).boolValue
                    }
                }
            }
            return true
        } catch let e where e.systemCode != nil && [
            ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_INVALID_NAME, ERROR_FILENAME_EXCED_RANGE,
            ERROR_BAD_NETPATH, ERROR_BAD_NET_NAME,
        ].contains(.init(bitPattern: e.systemCode!.rawValue)) {
            // The name cannot be resolved: the handle-based method resolves the same name and fails
            // the same way, whether or not it follows a link at the item
            throw e
        } catch {
            // Errors about the item itself, e.g. ERROR_ACCESS_DENIED, may not hold for the item that a
            // following open reaches
            return false
        }

    }
    #endif


    package static func getInfo(forItemAt path: FilePath, followSymlink: Bool) throws(LowLevelError) -> FileInfo {

        #if canImport(WinSDK)

        var infoByName = FILE_STAT_BASIC_INFORMATION()

        if try queryInformationByName(forItemAt: path, infoClass: FileStatBasicByNameInfo, into: &infoByName) {

            let type = FileKind(
                windowsFileAttributes: infoByName.FileAttributes,
                reparseTag: infoByName.ReparseTag
            )

            if !followSymlink || !type.isNameSurrogate {

                return .init(
                    size: .init(infoByName.EndOfFile.QuadPart), 
                    type: type,
                    times: .init(
                        lastAccess: .init(platformFileTime: infoByName.LastAccessTime), 
                        lastModification: .init(platformFileTime: infoByName.LastWriteTime), 
                        lastChange: .init(platformFileTime: infoByName.ChangeTime), 
                        creation: .init(platformFileTime: infoByName.CreationTime)
                    ), 
                    fileIdentifier: .init(fileId: infoByName.FileId128.uint128, deviceId: .init(bitPattern: infoByName.VolumeSerialNumber.QuadPart)), 
                    attributes: .init(unsafeRawValue: infoByName.FileAttributes), 
                    supportedAttributes: .all
                )

            }

            // if following is required and the item is a name-surrogate reparse point (symlink,
            // junction / mount point), fall back to the handle-based method, which resolves it

        }

        let handle = try UnsafeSystemHandle.open(
            at: path, 
            openOptions: .init(
                access: .windows(.readAttributes),
                flags: [.windows.backupSemantics, followSymlink ? [] : .symlinkItself]
            )
        )

        return try handle.info()

        #else 

        let st = if followSymlink {
            try ustat(path)
        } else {
            try ulstat(path)
        }

        return .init(stat: st)

        #endif 

    }


    package static func getInfo(
        forDescendantAt relativePath: FilePath, 
        inDir dirHandle: UnsafeUnownedSystemHandle, 
        followSymlink: Bool
    ) throws(LowLevelError) -> FileInfo {

        #if canImport(WinSDK)

        let handle = try dirHandle.reOpen(
            at: relativePath, 
            withAccess: .readAttributes, 
            openOptions: [.openForBackupIntent, followSymlink ? [] : .openReparsePoint]
        )

        return try handle.info()

        #else

        return try .init(stat: fstatat(dir: dirHandle, relativePath: relativePath, followSymlink: followSymlink))

        #endif

    }

}



// - MARK: File Type
extension InternalFS {

    package static func type(ofItemAt path: FilePath) throws(LowLevelError) -> FileKind {
        
        #if canImport(WinSDK)

        var infoByName = FILE_STAT_BASIC_INFORMATION()

        if try queryInformationByName(forItemAt: path, infoClass: FileStatBasicByNameInfo, into: &infoByName) {
            return FileKind(
                windowsFileAttributes: infoByName.FileAttributes,
                reparseTag: infoByName.ReparseTag
            )
        }

        do throws(LowLevelError) {
            let handle = try UnsafeSystemHandle.open(
                at: path, 
                openOptions: .init(
                    access: .windows(.readAttributes),
                    flags: [.symlinkItself, .windows.backupSemantics]
                )
            )
            return try handle.type()
        } catch let error where error.kind == .permissionDenied {
            // The attributes of an item that denies access can often still be read, as with the query by name. They do
            // not include the tag of a reparse point.
            guard
                let attributes = try? getAttributes(forItemAt: path, followSymlink: false),
                !attributes.contains(.windows(.isReparsePoint))
            else { throw error }
            return FileKind(windowsFileAttributes: attributes.rawValue, reparseTag: 0)
        }

        #else 

        return .init(mode: try ulstat(path).st_mode)

        #endif

    }

}



// MARK: - Times
extension InternalFS {
    
    #if !canImport(WinSDK)
    private static func utimens(for path: FilePath, times: (FileTimeSpec, FileTimeSpec), followSymlink: Bool) throws(LowLevelError) {
        let platformTimes = (times.0.platformFileTime, times.1.platformFileTime)
        try execThrowingCFunction {
            withUnsafePointer(to: platformTimes) { ptr in
                ptr.withMemoryRebound(to: timespec.self, capacity: 2) { reboundPtr in
                    path.withPlatformString { pathPtr in
                        PlatformCLib.utimensat(AT_FDCWD, pathPtr, reboundPtr, followSymlink ? 0 : AT_SYMLINK_NOFOLLOW)
                    }
                }
            }
        }
    }

    private static func utimensat(
        dir dirHandle: UnsafeUnownedSystemHandle, 
        relativePath: FilePath, 
        times: (FileTimeSpec, FileTimeSpec), 
        followSymlink: Bool
    ) throws(LowLevelError) {
        let platformTimes = (times.0.platformFileTime, times.1.platformFileTime)
        try execThrowingCFunction {
            withUnsafePointer(to: platformTimes) { ptr in
                ptr.withMemoryRebound(to: timespec.self, capacity: 2) { reboundPtr in
                    relativePath.withPlatformString { pathPtr in
                        PlatformCLib.utimensat(dirHandle.unsafeRawHandle, pathPtr, reboundPtr, followSymlink ? 0 : AT_SYMLINK_NOFOLLOW)
                    }
                }
            }
        }
    }

    package static func setTimes(
        forDescendantAt relativePath: FilePath, 
        inDir dirHandle: UnsafeUnownedSystemHandle, 
        access: FileTimeSpec?, 
        modification: FileTimeSpec?, 
        creation: FileTimeSpec? = nil,
        followSymlink: Bool
    ) throws(LowLevelError) {
        
        if access == nil && modification == nil && creation == nil { return }

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

        // MARK: TODO: on Darwin, use setattrlist to set the three times in one syscall

        let access = access ?? .utimeOmit

        var times = (access, FileTimeSpec(platformFileTime: .init()))

        if let creation {
            times.1 = creation
            try self.utimensat(dir: dirHandle, relativePath: relativePath, times: times, followSymlink: followSymlink)
        }

        guard creation == nil || modification != nil else {
            // the next call is only necessary when creation time is not set or modification time need to be set
            return
        }

        times.1 = modification ?? .utimeOmit

        try self.utimensat(dir: dirHandle, relativePath: relativePath, times: times, followSymlink: followSymlink)

        #else 

        var times = (access ?? .utimeOmit, modification ?? .utimeOmit)

        try self.utimensat(dir: dirHandle, relativePath: relativePath, times: times, followSymlink: followSymlink)

        #endif 

    }
    #endif
    

    package static func setTimes(
        forItemAt path: FilePath, 
        access: FileTimeSpec?, 
        modification: FileTimeSpec?,
        creation: FileTimeSpec? = nil,
        followSymlink: Bool
    ) throws(LowLevelError) {

        if access == nil && modification == nil && creation == nil { return }

        #if canImport(WinSDK)

        // needs FILE_WRITE_ATTRIBUTES only
        let handle = try UnsafeSystemHandle.open(
            at: path, 
            openOptions: .init(
                access: .windows(.writeAttributes),
                flags: [.windows.backupSemantics, followSymlink ? [] : .symlinkItself]
            )
        )
        try handle.setTimes(access: access, modification: modification, creation: creation)
        try handle.close()

        #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

        // MARK: TODO: on Darwin, use setattrlist to set the three times in one syscall

        let access = access ?? .utimeOmit

        var times = (access, FileTimeSpec(platformFileTime: .init()))

        if let creation {
            times.1 = creation
            try self.utimens(for: path, times: times, followSymlink: followSymlink)
        }

        guard creation == nil || modification != nil else {
            // the next call is only necessary when creation time is not set or modification time need to be set
            return
        }

        times.1 = modification ?? .utimeOmit

        try self.utimens(for: path, times: times, followSymlink: followSymlink)

        #else 

        var times = (access ?? .utimeOmit, modification ?? .utimeOmit)

        try self.utimens(for: path, times: times, followSymlink: followSymlink)

        #endif 

    }


    package static func getTimes(
        fromItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> FileTimes {

        #if canImport(WinSDK)

        var infoByName = FILE_STAT_BASIC_INFORMATION()

        if followSymlink == false, try queryInformationByName(forItemAt: path, infoClass: FileStatBasicByNameInfo, into: &infoByName) {
            return .init(
                lastAccess: .init(largeInteger: infoByName.LastAccessTime),
                lastModification: .init(largeInteger: infoByName.LastWriteTime),
                lastChange: .init(largeInteger: infoByName.ChangeTime),
                creation: .init(largeInteger: infoByName.CreationTime)
            )

        }

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .windows(.readAttributes),
                flags: [.windows.backupSemantics, followSymlink ? [] : .symlinkItself]
            )
        )
        
        let times = try handle.times()

        try handle.close()

        return times

        #else

        let st = if followSymlink {
            try ustat(path)
        } else {
            try ulstat(path)
        }
        return .init(
            lastAccess: st.st_atim, 
            lastModification: st.st_mtim, 
            lastChange: st.st_ctim,
            creation: st.st_btim
        )

        #endif 

    }

}



// MARK: - Attributes & Flags
extension InternalFS {

    package static func getAttributes(forItemAt path: FilePath, followSymlink: Bool) throws(LowLevelError) -> PlatformFileAttributes {
        #if canImport(WinSDK)
        if followSymlink {
            let handle = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .windows(.readAttributes),
                    flags: .windows.backupSemantics
                )
            )
            let attr = try handle.attributes()
            try handle.close()
            return attr
        }
        let attributes = path.withPlatformString { pathPtr in
            GetFileAttributesW(pathPtr)
        }
        guard attributes != DWORD(INVALID_FILE_ATTRIBUTES) else {
            try LowLevelError.assertError()
        }
        return .init(unsafeRawValue: attributes)
        #else
        .init(unsafeRawValue: try followSymlink ? ustat(path).st_attributes : ulstat(path).st_attributes)
        #endif
    }

    #if canImport(WinSDK) || canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

    package static func setAttributes(forItemAt path: FilePath, attributes: PlatformFileAttributes, followSymlink: Bool) throws(LowLevelError) {

        #if canImport(WinSDK)
        
        if followSymlink {
            // needs FILE_WRITE_ATTRIBUTES only
            let handle = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .windows(.writeAttributes),
                    flags: .windows.backupSemantics
                )
            )
            try handle.setAttributes(attributes)
            try handle.close()
            return
        }

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                SetFileAttributesW(pathPtr, attributes.normalized.rawValue)
            }
        }

        #else

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                followSymlink ? chflags(pathPtr, attributes.rawValue) : lchflags(pathPtr, attributes.rawValue)
            }
        }

        #endif 

    }

    #if os(FreeBSD) || os(OpenBSD)
    package static func setAttributes(
        forDescendantAt relativePath: FilePath, 
        inDir dirHandle: UnsafeUnownedSystemHandle, 
        attributes: PlatformFileAttributes, 
        followSymlink: Bool
    ) throws(LowLevelError) {    
        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in 
                chflagsat(dirHandle.unsafeRawHandle, pathPtr, attributes.rawValue, followSymlink ? 0 : AT_SYMLINK_NOFOLLOW)
            }
        }
    }
    #endif

    #elseif os(Linux) || os(Android)

    @available(*, unavailable, message: "Setting the statx attributes is not supported on Linux / Android, please use inode flags instead")
    package static func setAttributes(forItemAt path: FilePath, attributes: PlatformFileAttributes, followSymlink: Bool) throws(LowLevelError) {
        throw .init(kind: .unsupported)
    }


    /// Opens the item at `path` for the inode flag ioctls. Only a regular file or a directory is opened: a FIFO, a
    /// socket or a device fails with `unsupported` without being opened, as opening a FIFO waits for a writer (and
    /// wakes a writer waiting for a reader), and opening a device runs its driver.
    private static func openForInodeFlags(at path: FilePath, followSymlink: Bool) throws(LowLevelError) -> UnsafeSystemHandle {
        // A link that is not followed passes on to the open, which rejects it with ELOOP.
        let type = try getInfo(forItemAt: path, followSymlink: followSymlink).type
        guard type == .regular || type == .directory || type == .symlink else {
            throw .init(kind: .unsupported)
        }
        // The item may be replaced after the check: O_NONBLOCK keeps the open from waiting on a FIFO, O_NOCTTY keeps
        // a terminal from becoming the controlling terminal, and checking the opened item again keeps the ioctls
        // from reaching a device driver. O_NONBLOCK also keeps the open of a regular file from waiting for the break
        // of a write lease that another process holds on it: the open starts the break and fails with EAGAIN.
        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .readOnly,
                flags: [.posix.nonBlocking, .posix.noCtty, followSymlink ? [] : .symlinkItself]
            )
        )
        let openedType = try handle.type()
        guard openedType == .regular || openedType == .directory else {
            throw .init(kind: .unsupported)
        }
        return handle
    }


    package static func setInodeFlags(forItemAt path: FilePath, flags: LinuxInodeFlags, followSymlink: Bool) throws(LowLevelError) {
        let fd = try openForInodeFlags(at: path, followSymlink: followSymlink)
        try fd.setInodeFlags(flags)
        try fd.close()
    }


    /// Sets the inode flags that the statx `attributes` map to, keeping every other inode flag of the item.
    package static func setInodeFlags(forItemAt path: FilePath, mappedFrom attributes: PlatformFileAttributes, followSymlink: Bool) throws(LowLevelError) {
        let fd = try openForInodeFlags(at: path, followSymlink: followSymlink)
        let flags = try fd.inodeFlags().replacingFlags(mappedFrom: attributes)
        try fd.setInodeFlags(flags)
        try fd.close()
    }


    package static func readInodeFlags(forItemAt path: FilePath, followSymlink: Bool) throws(LowLevelError) -> LinuxInodeFlags {
        let fd = try openForInodeFlags(at: path, followSymlink: followSymlink)
        let flags = try fd.inodeFlags()
        try fd.close()
        return flags
    }

    #endif 

}
