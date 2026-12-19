import PlatformCLib
import FileSystemCore


extension InternalPlatformAPI {

    package static func identity(
        forAccountName name: String,
        resolvePreference: AccountNameResolvePreference = .preferUser
    ) throws(LowLevelError) -> PlatformIdentity? {
        
        #if canImport(WinSDK)
        
        var sidSize = 0 as DWORD
        var domainSize = 0 as DWORD
        var use = SID_NAME_USE(0)
        
        name.withCString(encodedAs: UTF16.self) { namePtr in
            _ = LookupAccountNameW(nil, namePtr, nil, &sidSize, nil, &domainSize, &use)
        }
        let error = GetLastError()
        guard error == ERROR_INSUFFICIENT_BUFFER else {
            if error == ERROR_NONE_MAPPED { return .none }
            throw .init(rawSystemCode: error) ?? .unknown
        }
        
        let sidBuffer = UnsafeMutableRawPointer.allocate(byteCount: Int(sidSize), alignment: MemoryLayout<UInt8>.alignment)
        let domainBuffer = UnsafeMutablePointer<WCHAR>.allocate(capacity: Int(domainSize))
        defer {
            domainBuffer.deallocate()
        }
        
        do {
            try execThrowingCFunction {
                name.withCString(encodedAs: UTF16.self) { namePtr in
                    LookupAccountNameW(nil, namePtr, sidBuffer, &sidSize, domainBuffer, &domainSize, &use)
                }
            }
        } catch let error where error.systemCode?.rawValue == DWORD(ERROR_NONE_MAPPED) {
            sidBuffer.deallocate()
            return .none
        } catch {
            sidBuffer.deallocate()
            throw error
        }
        
        return .some(.init(
            rawId: .init(unsafeOwningPSid: sidBuffer, freeingFunc: { $0.deallocate() }),
            platformKind: .init(rawValue: use)
        ))
        
        #else
        
        func queryUserIdentity(_ name: String) throws(LowLevelError) -> PlatformIdentity? {
            
            let sizeMax = sysconf(Int32(_SC_GETPW_R_SIZE_MAX))
            
            return try withUnsafeTemporaryAllocationRetrying(
                of: CChar.self, 
                initialCapacity: sizeMax > 0 ? sizeMax : 1024
            ) { buffer throws(LowLevelError) in
                
                var pwd = passwd()
                var result = nil as UnsafeMutablePointer<passwd>?
                let error = getpwnam_r(name, &pwd, buffer.baseAddress!, buffer.count, &result)
                
                // Some libcs (Bionic for groups) report a missing entry as ENOENT instead of 0 with a NULL result.
                if error == ENOENT { return .result(nil) }
                if error == ERANGE { return .retry(requiredCapacity: nil) }
                guard error == 0 else { throw .init(rawSystemCode: error)! }
                
                guard result != nil else { return .result(nil) }
                
                return .result(PlatformIdentity(rawId: pwd.pw_uid, platformKind: .user))
                
            }
            
        }
        
        func queryGroupIdentity(_ name: String) throws(LowLevelError) -> PlatformIdentity? {
            
            let sizeMax = sysconf(Int32(_SC_GETGR_R_SIZE_MAX))
            
            return try withUnsafeTemporaryAllocationRetrying(
                of: CChar.self, 
                initialCapacity: sizeMax > 0 ? sizeMax : 1024
            ) { buffer throws(LowLevelError) in
                
                var grp = group()
                var result = nil as UnsafeMutablePointer<group>?
                let error = getgrnam_r(name, &grp, buffer.baseAddress!, buffer.count, &result)
                
                if error == ENOENT { return .result(nil) }
                if error == ERANGE { return .retry(requiredCapacity: nil) }
                guard error == 0 else { throw .init(rawSystemCode: error)! }
                
                guard result != nil else { return .result(nil) }
                
                return .result(PlatformIdentity(rawId: grp.gr_gid, platformKind: .group))
                
            }
            
        }
        
        switch resolvePreference {
            case .preferUser:
                if let id = try queryUserIdentity(name) {
                    return id
                } else if let id = try queryGroupIdentity(name) {
                    return id
                } else {
                    return nil
                }
            case .preferGroup:
                if let id = try queryGroupIdentity(name) {
                    return id
                } else if let id = try queryUserIdentity(name) {
                    return id
                } else {
                    return nil
                }
        }
        
        #endif
        
    }

}
