import PlatformCLib
import SystemPackage
import FileSystemCore


extension InternalFS {
    
    package static func canAccess(
        itemAt path: FilePath,
        for accessMode: AccessCheckMode = [.read, .write],
        followSymlink: Bool
    ) throws(LowLevelError) -> Bool {
        
        #if canImport(WinSDK)

        let impersonationToken = try WindowsProcessToken.currentImpersonation(level: SecurityImpersonation)

        let sd = try getSecurityInfo(forItemAt: path, flags: [.owner, .group, .dacl], followSymlink: followSymlink)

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
                sd.psd.unsafelyCastedMutableRawPtr, impersonationToken.handle.unsafeResourcePtr, mappedDesiredAccess,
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

}
