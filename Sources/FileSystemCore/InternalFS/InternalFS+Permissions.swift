import PlatformCLib
import CFileSystem
import SystemPackage


extension InternalFS {
    
    package static func canAccess(
        itemAt path: FilePath,
        for accessMode: FileOperationOptions.FileAccessMode = [.read, .write],
        followSymlink: Bool
    ) throws(LowLevelError) -> Bool {
        
        #if canImport(WinSDK)

        var processToken = nil as HANDLE?
        try execThrowingCFunction {
            OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY | TOKEN_DUPLICATE), &processToken)
        }
        defer { CloseHandle(processToken) }

        var impersonationToken = nil as HANDLE?
        try execThrowingCFunction {
            DuplicateToken(processToken, SecurityImpersonation, &impersonationToken)
        }
        defer { CloseHandle(impersonationToken) }
        
        let sd = try getSecurityInfo(forItemAt: path, members: .allExceptSacl, followSymlink: followSymlink)

        var fileGenericMapping = GENERIC_MAPPING(
            GenericRead: FILE_GENERIC_READ, 
            GenericWrite: FILE_GENERIC_WRITE, 
            GenericExecute: FILE_GENERIC_EXECUTE, 
            GenericAll: FILE_ALL_ACCESS
        )

        var desiredAccess = 0 as DWORD
        if accessMode.contains(.read) { desiredAccess |= DWORD(GENERIC_READ) }
        if accessMode.contains(.write) { desiredAccess |= DWORD(GENERIC_WRITE) }
        if accessMode.contains(.execute) { desiredAccess |= DWORD(GENERIC_EXECUTE) }

        var mappedDesiredAccess = desiredAccess;
        MapGenericMask(&mappedDesiredAccess, &fileGenericMapping);

        var privilegeSet = PRIVILEGE_SET()
        var privilegeSetLength = DWORD(MemoryLayout<PRIVILEGE_SET>.size)
        var grantedAccess = 0 as DWORD
        var accessStatus = false as WindowsBool
        
        try execThrowingCFunction {
            AccessCheck(
                sd.psd.unsafelyCastedMutableRawPtr, impersonationToken, mappedDesiredAccess, 
                &fileGenericMapping, &privilegeSet, &privilegeSetLength, &grantedAccess, &accessStatus
            )
        }

        return accessStatus.boolValue
        
        #else
        
        var mode = 0 as Int32
        if accessMode.contains(.read) { mode |= R_OK }
        if accessMode.contains(.write) { mode |= W_OK }
        if accessMode.contains(.execute) { mode |= X_OK }
        
        #if os(Linux) || os(Android)
        // Bionic rejects AT_SYMLINK_NOFOLLOW and musl needs faccessat2 (Linux 5.8) for it. A symlink's own
        // permissions are fixed and never checked, and anything else has no trailing symlink to follow.
        if !followSymlink, (try? type(ofItemAt: path)) == .symlink { return true }
        let flags = 0 as Int32
        #else
        let flags = followSymlink ? 0 : AT_SYMLINK_NOFOLLOW
        #endif

        let response = path.withPlatformStringTypedThrow { pathPtr in
            PlatformCLib.faccessat(AT_FDCWD, pathPtr, mode, flags)
        }
        
        if response == 0 { return true }
        
        guard let error = LowLevelError.fromLastError() else {
            fatalError("Expect to catch an error when faccessat returns -1, but none was thrown")
        }
        
        switch error.systemCode {
            case .permissionDenied,
                 .operationNotPermitted,
                 .readOnlyFileSystem: return false
            default: throw error
        }
        
        #endif
        
    }
    

    #if canImport(WinSDK)

    package static func setSecurityInfo(
        forItemAt path: FilePath, 
        setting members: FileOperationOptions.WindowsSecurityInfoMembers,
        dacl: WindowsRawAcl.View?, 
        sacl: WindowsRawAcl.View?, 
        owner: WindowsSid?, 
        group: WindowsSid?,
        followSymlink: Bool
    ) throws(LowLevelError) {

        guard !members.isEmpty else { return }
        
        if followSymlink {
            // Request exactly the rights `SetSecurityInfo` checks for the members being set (READ_CONTROL is
            // still required next to WRITE_DAC).
            var accessFlags = [.readControl] as WindowsAccessMask
            if members.contains(.dacl) { accessFlags.insert(.writeDAC) }
            if !members.isDisjoint(with: [.owner, .group]) { accessFlags.insert(.writeOwner) }
            if members.contains(.sacl) { accessFlags.insert(.accessSystemSecurity) }
            let handle = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .none,
                    followSymlink: followSymlink,
                    platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                    windowsExtraAccess: accessFlags
                )
            )
            try handle.setSecurityInfo(members, dacl: dacl, sacl: sacl, owner: owner, group: group)
            try handle.close()
            return
        }

        try execThrowingCFunction { 
            path.withPlatformString { pathPtr in 
                SetNamedSecurityInfoW(
                    .init(mutating: pathPtr), SE_FILE_OBJECT, members.rawValue, 
                    owner?.psid.unsafeResourcePtr, group?.psid.unsafeResourcePtr, 
                    dacl?.pacl.unsafelyCastedMutableRawPtr, sacl?.pacl.unsafelyCastedMutableRawPtr
                )
            }
        } onError: { (code) throws(LowLevelError) in
            if let error = LowLevelError(rawSystemCode: code) {
                throw error
            }
        }

    }


    package static func getSecurityInfo(
        forItemAt path: FilePath,
        members: FileOperationOptions.WindowsSecurityInfoMembers,
        followSymlink: Bool
    ) throws(LowLevelError) -> WindowsSelfRelativeSecurityDescriptor {

        var psd = nil as PSECURITY_DESCRIPTOR?
        
        if followSymlink {
            // Reading a security descriptor needs READ_CONTROL only (plus ACCESS_SYSTEM_SECURITY for the SACL)
            var accessFlags = [.readControl] as WindowsAccessMask
            if members.contains(.sacl) { accessFlags.insert(.accessSystemSecurity) }
            let handle = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .none,
                    followSymlink: followSymlink,
                    platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                    windowsExtraAccess: accessFlags
                )
            )
            let sd = try handle.securityInfo(members)
            try handle.close()
            return sd
        }

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                GetNamedSecurityInfoW(
                    pathPtr, SE_FILE_OBJECT, members.rawValue,
                    nil, nil, nil, nil, &psd
                )
            }
        } onError: { (code) throws(LowLevelError) in
            if let error = LowLevelError(rawSystemCode: code) {
                throw error
            }
        }

        precondition(psd != nil, "Read security descriptor success but returned null pointer")

        return WindowsSelfRelativeSecurityDescriptor(
            psd: .init(owningPointer: psd!.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self), allocator: .localAlloc)
        )

    }


    package static func getFileSecurity(
        forItemAt path: FilePath,
        members: FileOperationOptions.WindowsSecurityInfoMembers,
        followSymlink: Bool
    ) throws(LowLevelError) -> WindowsSelfRelativeSecurityDescriptor {
        
        if followSymlink {
            // Reading a security descriptor needs READ_CONTROL only (plus ACCESS_SYSTEM_SECURITY for the SACL)
            var accessFlags = [.readControl] as WindowsAccessMask
            if members.contains(.sacl) { accessFlags.insert(.accessSystemSecurity) }
            let handle = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .none,
                    followSymlink: followSymlink,
                    platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                    windowsExtraAccess: accessFlags
                )
            )
            let sd = try handle.kernelObjectSecurity(members)
            try handle.close()
            return sd
        }

        var lengthNeeded = 0 as DWORD

        path.withPlatformString { pathPtr in 
            guard !GetFileSecurityW(pathPtr, members.rawValue, nil, 0, &lengthNeeded) else {
                preconditionFailure("GetFileSecurityW should fail on the first call")
            }
        }
        guard GetLastError() == ERROR_INSUFFICIENT_BUFFER else {
            try LowLevelError.assertError()
        }

        let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
            byteCount: Int(lengthNeeded), 
            alignment: MemoryLayout<SECURITY_DESCRIPTOR>.alignment
        )

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                GetFileSecurityW(pathPtr, members.rawValue, buffer.unsafeRawPtr, lengthNeeded, &lengthNeeded)
            }
        }

        return WindowsSelfRelativeSecurityDescriptor(
            psd: buffer.assumingMemoryBound(to: SECURITY_DESCRIPTOR.self).immutableCast()
        )

    }


    package static func setFileSecurity(
        forItemAt path: FilePath, 
        setting members: FileOperationOptions.WindowsSecurityInfoMembers,
        descriptor: WindowsSecurityDescriptorView,
        followSymlink: Bool
    ) throws(LowLevelError) {

        if followSymlink {
            // Request exactly the rights `SetFileSecurity` checks for the members being set (READ_CONTROL is
            // still required next to WRITE_DAC).
            var accessFlags = [.readControl] as WindowsAccessMask
            if members.contains(.dacl) { accessFlags.insert(.writeDAC) }
            if !members.isDisjoint(with: [.owner, .group]) { accessFlags.insert(.writeOwner) }
            if members.contains(.sacl) { accessFlags.insert(.accessSystemSecurity) }
            let handle = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .none,
                    followSymlink: followSymlink,
                    platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                    windowsExtraAccess: accessFlags
                )
            )
            try handle.setKernelObjectSecurity(members, descriptor: descriptor)
            try handle.close()
            return
        }

        try execThrowingCFunction { 
            path.withPlatformString { pathPtr in 
                SetFileSecurityW(pathPtr, members.rawValue, descriptor.psd.unsafelyCastedMutableRawPtr)
            }
        }

    }

    #else
    
    package static func getPosixPermissions(
        forItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> FilePermissions {
        let mode = try followSymlink ? ustat(path).st_mode : ulstat(path).st_mode
        return .init(rawValue: mode & 0o7777)
    }
    

    package static func setPosixPermissions(
        forItemAt path: FilePath,
        permissions: FilePermissions,
        followSymlink: Bool
    ) throws(LowLevelError) {
        if followSymlink {
            try execThrowingCFunction {
                path.withPlatformString { pathPtr in 
                    chmod(pathPtr, permissions.rawValue)
                }
            }
        } else {
            do {
                try execThrowingCFunction {
                    path.withPlatformString { pathPtr in 
                        fchmodat(AT_FDCWD, pathPtr, permissions.rawValue, AT_SYMLINK_NOFOLLOW)
                    }
                }
            } catch let originalError where originalError.kind == .unsupported {
                #if os(Linux) || os(Android)
                let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .none, followSymlink: false))
                if try handle.type() == .symlink { throw originalError }
                do {
                    try execThrowingCFunction {
                        chmod("/proc/self/fd/\(handle.unsafeRawHandle)", permissions.rawValue)
                    }
                } catch where error.kind == .notFound {
                    throw originalError
                }
                try handle.close()
                #else
                throw originalError
                #endif
            }
        }
    }

    #endif
    
    
    package static func getOwner(
        forItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> (owner: PlatformIdentity, group: PlatformIdentity) {
        
        #if canImport(WinSDK)
        
        let sd = try getSecurityInfo(forItemAt: path, members: [.owner, .group], followSymlink: followSymlink)

        guard let owner = sd.owner?.sid.detach() else {
            throw .init(kind: .unsupported)
        }
        guard let group = sd.group?.sid.detach() else {
            throw .init(kind: .unsupported)
        }
        
        return (
            owner: .init(rawId: owner, platformKind: .user),
            group: .init(rawId: group, platformKind: .group)
        )
        
        #else
        
        let st = try followSymlink ? ustat(path) : ulstat(path)
        
        return (
            owner: .init(rawId: st.st_uid, platformKind: .user),
            group: .init(rawId: st.st_gid, platformKind: .group)
        )
        
        #endif
        
    }
    
    
    package static func chown(
        forItemAt path: FilePath,
        owner: PlatformIdentity?,
        group: PlatformIdentity?,
        followSymlink: Bool
    ) throws(LowLevelError) {
        
        #if canImport(WinSDK)
        
        var settingMembers = [] as FileOperationOptions.WindowsSecurityInfoMembers
        if owner != nil {
            settingMembers.insert(.owner)
        }
        if group != nil {
            settingMembers.insert(.group)
        }
        guard !settingMembers.isEmpty else { return }
        try setSecurityInfo(
            forItemAt: path, setting: settingMembers,
            dacl: nil, sacl: nil,
            owner: owner?.rawId, group: group?.rawId,
            followSymlink: followSymlink
        )
        
        #else
        
        if owner == nil && group == nil { return }
        precondition(owner?.platformKind != .group, "owner identity must be of user kind")
        precondition(group?.platformKind != .user, "group identity must be of group kind")
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                PlatformCLib.fchownat(
                    AT_FDCWD, pathPtr,
                    owner?.rawId ?? .init(bitPattern: -1), group?.rawId ?? .init(bitPattern: -1),
                    followSymlink ? 0 : AT_SYMLINK_NOFOLLOW
                )
            }
        }
        
        #endif
        
    }

}
