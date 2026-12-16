import SystemPackage
import PlatformCLib



#if !canImport(WinSDK)
extension UnsafeSystemHandle {

    package func fstat() throws(LowLevelError) -> PlatformInteropTypes.Stat {

        var st = PlatformInteropTypes.Stat.PlatformStat()

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        try execThrowingCFunction {
            PlatformCLib.fstat(unsafeRawHandle, &st)
        }
        #else
        try execThrowingCFunction {
            _statx(unsafeRawHandle, "", AT_EMPTY_PATH, &st)
        }
        #endif

        return .init(platformStat: st)

    }

}
#endif



extension UnsafeSystemHandle {

    package func info() throws(LowLevelError) -> FileInfo {

        #if canImport(WinSDK)

        var fileStandardInfo = FILE_STANDARD_INFO()
        try execThrowingCFunction {
            GetFileInformationByHandleEx(unsafeRawHandle, FileStandardInfo, &fileStandardInfo, DWORD(MemoryLayout<FILE_STANDARD_INFO>.size))
        }

        var fileBasicInfo = FILE_BASIC_INFO()
        try execThrowingCFunction {
            GetFileInformationByHandleEx(
                unsafeRawHandle, FileBasicInfo, &fileBasicInfo, DWORD(MemoryLayout<FILE_BASIC_INFO>.size)
            )
        }

        let type = try type(prefetchedAttributes: fileBasicInfo.FileAttributes)

        let fileIdentifier = try identifier()

        return .init(
            size: .init(fileStandardInfo.EndOfFile.QuadPart), 
            type: type, 
            times: .init(
                lastAccess: .init(largeInteger: fileBasicInfo.LastAccessTime), 
                lastModification: .init(largeInteger: fileBasicInfo.LastWriteTime), 
                lastChange: .init(largeInteger: fileBasicInfo.ChangeTime), 
                creation: .init(largeInteger: fileBasicInfo.CreationTime)
            ),
            fileIdentifier: fileIdentifier,
            attributes: .init(unsafeRawValue: fileBasicInfo.FileAttributes), 
            supportedAttributes: .all
        )

        #else 

        return .init(stat: try self.fstat())

        #endif

    }

}



extension UnsafeSystemHandle {

    package func type() throws(LowLevelError) -> FileKind {

        #if canImport(WinSDK)

        var fileBasicInfo = FILE_BASIC_INFO()
        try execThrowingCFunction {
            GetFileInformationByHandleEx(
                unsafeRawHandle, FileBasicInfo, &fileBasicInfo, DWORD(MemoryLayout<FILE_BASIC_INFO>.size)
            )
        }

        return try type(prefetchedAttributes: fileBasicInfo.FileAttributes)

        #else

        return .init(mode: try self.fstat().st_mode)

        #endif

    }


    #if canImport(WinSDK)
    func type(prefetchedAttributes: DWORD) throws(LowLevelError) -> FileKind {

        SetLastError(DWORD(NO_ERROR))
        let fileTypeFlags = GetFileType(unsafeRawHandle)
        try LowLevelError.check()

        var reparseTag: DWORD {
            get throws(LowLevelError) {
                guard prefetchedAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 else {
                    return 0
                }
                var fileAttributeTagInfo = _FILE_ATTRIBUTE_TAG_INFO()
                let structSize = DWORD(MemoryLayout<_FILE_ATTRIBUTE_TAG_INFO>.size)
                try execThrowingCFunction {
                    GetFileInformationByHandleEx(unsafeRawHandle, FileAttributeTagInfo, &fileAttributeTagInfo, structSize)
                }
                return fileAttributeTagInfo.ReparseTag
            }
        }

        return switch fileTypeFlags {
            case .init(FILE_TYPE_DISK):
                FileKind(windowsFileAttributes: prefetchedAttributes, reparseTag: try reparseTag)
            case .init(FILE_TYPE_CHAR):                         .init(.character)
            case .init(FILE_TYPE_PIPE):                         .init(.fifo)
            default:                                            .init(.unknown)
        }

    }
    #endif 

}



#if canImport(WinSDK)
extension UnsafeSystemHandle {
    package func identifier() throws(LowLevelError) -> FileIdentifier {
        do {
            var fileIdInfo = FILE_ID_INFO()
            try execThrowingCFunction {
                GetFileInformationByHandleEx(
                    unsafeRawHandle, FileIdInfo, &fileIdInfo, DWORD(MemoryLayout<FILE_ID_INFO>.size)
                )
            }
            return .init(fileId: fileIdInfo.FileId.uint128, deviceId: fileIdInfo.VolumeSerialNumber)
        } catch {
            var info = BY_HANDLE_FILE_INFORMATION()
            try execThrowingCFunction {
                GetFileInformationByHandle(unsafeRawHandle, &info)
            }
            return .init(
                fileId: UInt128(info.nFileIndexHigh) << 32 | UInt128(info.nFileIndexLow), 
                deviceId: .init(truncatingIfNeeded: info.dwVolumeSerialNumber)
            )
        }
    }
}
#endif



extension UnsafeSystemHandle {

    #if !canImport(WinSDK)
    private func futimens(_ times: (FileTimeSpec, FileTimeSpec)) throws(LowLevelError) {
        let platformTimes = (times.0.platformFileTime, times.1.platformFileTime)
        try execThrowingCFunction {
            withUnsafePointer(to: platformTimes) { ptr in 
                ptr.withMemoryRebound(to: timespec.self, capacity: 2) { reboundPtr in 
                    PlatformCLib.futimens(self.unsafeRawHandle, reboundPtr)
                }
            }
        }
    }
    #endif


    package func setTimes(
        access: FileTimeSpec? = nil, 
        modification: FileTimeSpec? = nil,
        creation: FileTimeSpec? = nil
    ) throws(LowLevelError) {

        if access == nil && modification == nil && creation == nil { return }

        #if canImport(WinSDK)

        let platformAccess = access?.platformFileTime
        let platformModify = modification?.platformFileTime
        let platformCreation = creation?.platformFileTime

        try execThrowingCFunction {
            withUnsafeOptionalPointer(to: platformCreation) { creationPtr in 
                withUnsafeOptionalPointer(to: platformAccess) { accessPtr in 
                    withUnsafeOptionalPointer(to: platformModify) { modifyPtr in 
                        PlatformCLib.SetFileTime(
                            unsafeRawHandle, 
                            creationPtr, 
                            accessPtr, 
                            modifyPtr
                        )
                    }
                }
            }
        }

        #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

        let access = access ?? .utimeOmit
        var times = (access, FileTimeSpec(platformFileTime: .init()))

        if let creation {
            times.1 = creation
            try futimens(times)
        }

        times.1 = modification ?? .utimeOmit

        try futimens(times)

        #else 

        var times = (access ?? .utimeOmit, modification ?? .utimeOmit)

        try futimens(times)

        #endif 

    }


    package func times() throws(LowLevelError) -> FileTimes {

        #if canImport(WinSDK)

        var fileBasicInfo = FILE_BASIC_INFO()

        try execThrowingCFunction {
            GetFileInformationByHandleEx(
                unsafeRawHandle, FileBasicInfo, &fileBasicInfo, DWORD(MemoryLayout<FILE_BASIC_INFO>.size)
            )
        }

        return .init(
            lastAccess: .init(largeInteger: fileBasicInfo.LastAccessTime), 
            lastModification: .init(largeInteger: fileBasicInfo.LastWriteTime), 
            lastChange: .init(largeInteger: fileBasicInfo.ChangeTime),
            creation: .init(largeInteger: fileBasicInfo.CreationTime)
        )

        #else

        let st = try fstat()
        return .init(
            lastAccess: st.st_atim, 
            lastModification: st.st_mtim, 
            lastChange: st.st_ctim,
            creation: st.st_btim
        )

        #endif 

    }

}



extension UnsafeSystemHandle {

    package func attributes() throws(LowLevelError) -> PlatformFileAttributes {
        #if canImport(WinSDK)
        var fileBasicInfo = FILE_BASIC_INFO()
        try execThrowingCFunction {
            GetFileInformationByHandleEx(
                unsafeRawHandle, FileBasicInfo, &fileBasicInfo, DWORD(MemoryLayout<FILE_BASIC_INFO>.size)
            )
        }
        return .init(unsafeRawValue: fileBasicInfo.FileAttributes)
        #else 
        .init(unsafeRawValue: try fstat().st_attributes)
        #endif
    }


    #if canImport(WinSDK) || canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

    package func setAttributes(_ attributes: PlatformFileAttributes) throws(LowLevelError) {

        #if canImport(WinSDK)

        var basicInfo = FILE_BASIC_INFO(
            CreationTime: .init(QuadPart: 0), 
            LastAccessTime: .init(QuadPart: 0), 
            LastWriteTime: .init(QuadPart: 0), 
            ChangeTime: .init(QuadPart: 0), 
            FileAttributes: attributes.normalized.rawValue
        )

        try execThrowingCFunction {
            SetFileInformationByHandle(
                unsafeRawHandle, FileBasicInfo, &basicInfo, DWORD(MemoryLayout<FILE_BASIC_INFO>.size)
            )
        }

        #else

        try execThrowingCFunction {
            fchflags(unsafeRawHandle, attributes.rawValue)
        }

        #endif 

    }

    #else 

    @available(*, unavailable, message: "Setting the statx attributes is not supported on Linux / Android, please use inode flags instead")
    package func setAttributes(_ attributes: PlatformFileAttributes) throws(LowLevelError) {
        throw .init(kind: .unsupported)
    }


    package func inodeFlags() throws(LowLevelError) -> LinuxInodeFlags {
        var flags: PlatformInteropTypes.PosixInodeFlags = 0
        try execThrowingCFunction {
            ioctl(unsafeRawHandle, FS_IOC_GETFLAGS, &flags)
        } onError: { () throws(LowLevelError) in
            // Filesystems without this ioctl report ENOTTY. Classify it here, retaining
            // the native code and leaving the general POSIX error mapping unchanged.
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode?.rawValue == ENOTTY ? error.overridingKind(.unsupported) : error
        }
        return .init(rawValue: flags)
    }


    package func setInodeFlags(_ flags: LinuxInodeFlags) throws(LowLevelError) {
        var flags = flags.rawValue
        try execThrowingCFunction {
            return ioctl(unsafeRawHandle, FS_IOC_SETFLAGS, &flags)
        } onError: { () throws(LowLevelError) in
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode?.rawValue == ENOTTY ? error.overridingKind(.unsupported) : error
        }
    }

    #endif

}



extension UnsafeSystemHandle {

    #if canImport(WinSDK)

    package func securityInfo(_ flags: FileOperationOptions.WindowsSecurityInfoFlags) throws(LowLevelError) -> WindowsRawSecurityDescriptor {

        var psd = nil as PSECURITY_DESCRIPTOR?

        try execThrowingCFunction {
            GetSecurityInfo(
                unsafeRawHandle, SE_FILE_OBJECT, flags.rawValue,
                nil, nil, nil, nil, &psd
            )
        } onError: { (code) throws(LowLevelError) in
            if let error = LowLevelError(rawSystemCode: code) {
                throw error
            }
        }

        precondition(psd != nil, "Read security descriptor success but returned null pointer")

        return WindowsRawSecurityDescriptor(
            psd: .init(owningPointer: psd!.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self), allocator: .localAlloc)
        )

    }


    package func setSecurityInfo(
        _ flags: FileOperationOptions.WindowsSecurityInfoFlags,
        dacl: WindowsRawAcl.View?, 
        sacl: WindowsRawAcl.View?, 
        owner: WindowsSid?, 
        group: WindowsSid?
    ) throws(LowLevelError) {

        guard !flags.isEmpty else { return }

        try execThrowingCFunction { 
            SetSecurityInfo(
                unsafeRawHandle, SE_FILE_OBJECT, flags.rawValue, 
                owner?.psid.unsafeResourcePtr, group?.psid.unsafeResourcePtr, 
                dacl?.pacl.unsafelyCastedMutableRawPtr, sacl?.pacl.unsafelyCastedMutableRawPtr
            )
        } onError: { (code) throws(LowLevelError) in
            if let error = LowLevelError(rawSystemCode: code) {
                throw error
            }
        }

    }


    package func kernelObjectSecurity(
        _ flags: FileOperationOptions.WindowsSecurityInfoFlags
    ) throws(LowLevelError) -> WindowsRawSecurityDescriptor {

        var lengthNeeded = 0 as DWORD

        guard !GetKernelObjectSecurity(unsafeRawHandle, flags.rawValue, nil, 0, &lengthNeeded) else {
            preconditionFailure("GetKernelObjectSecurity should have failed in the first call")
        }
        guard GetLastError() == ERROR_INSUFFICIENT_BUFFER else { try LowLevelError.assertError() }

        let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
            byteCount: Int(lengthNeeded),
            alignment: MemoryLayout<SECURITY_DESCRIPTOR>.alignment
        )

        try execThrowingCFunction {
            GetKernelObjectSecurity(unsafeRawHandle, flags.rawValue, buffer.unsafeRawPtr, lengthNeeded, &lengthNeeded)
        }

        return WindowsRawSecurityDescriptor(
            psd: buffer.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self).immutableCast()
        )

    }


    package func setKernelObjectSecurity(
        _ flags: FileOperationOptions.WindowsSecurityInfoFlags,
        descriptor: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) {
        try execThrowingCFunction {
            SetKernelObjectSecurity(unsafeRawHandle, flags.rawValue, descriptor.psd.unsafelyCastedMutableRawPtr)
        }
    }

    #else
    
    package func posixPermissions() throws(LowLevelError) -> FilePermissions {
        return try .init(rawValue: fstat().st_mode & 0o7777)
    }
    

    package func setPosixPermissions(_ permissions: FilePermissions) throws(LowLevelError) {
        try execThrowingCFunction {
            fchmod(unsafeRawHandle, permissions.rawValue)
        }
    }

    #endif

}



extension UnsafeSystemHandle {
    
    package func owner() throws(LowLevelError) -> (owner: PlatformIdentity, group: PlatformIdentity) {
        
        #if canImport(WinSDK)
        
        let sd = try securityInfo([.owner, .group])

        guard let owner = sd.owner else {
            throw .init(kind: .unsupported)
        }
        guard let group = sd.group else {
            throw .init(kind: .unsupported)
        }
        
        return (
            owner: .init(rawId: owner, platformKind: .user),
            group: .init(rawId: group, platformKind: .group)
        )
        
        #else
        
        let st = try fstat()
        
        return (
            owner: .init(rawId: st.st_uid, platformKind: .user),
            group: .init(rawId: st.st_gid, platformKind: .group)
        )
        
        #endif
        
    }
    
    
    package func fchown(owner: PlatformIdentity?, group: PlatformIdentity?) throws(LowLevelError) {
        
        #if canImport(WinSDK)
        
        var flags = [] as FileOperationOptions.WindowsSecurityInfoFlags
        if owner != nil {
            flags.insert(.owner)
        }
        if group != nil {
            flags.insert(.group)
        }
        guard !flags.isEmpty else { return }
        
        try setSecurityInfo(flags, dacl: nil, sacl: nil, owner: owner?.rawId, group: group?.rawId)
        
        #else
        
        if owner == nil && group == nil { return }
        
        precondition(owner?.platformKind != .group, "owner identity must be of user kind")
        precondition(group?.platformKind != .user, "group identity must be of group kind")
        
        try execThrowingCFunction {
            PlatformCLib.fchown(unsafeRawHandle, owner?.rawId ?? .init(bitPattern: -1), group?.rawId ?? .init(bitPattern: -1))
        }
        
        #endif
        
    }
    
}
