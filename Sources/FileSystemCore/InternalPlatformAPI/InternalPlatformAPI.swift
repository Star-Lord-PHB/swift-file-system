import PlatformCLib
import Synchronization


package enum InternalPlatformAPI {

    package static func accountName(for identity: PlatformIdentity) throws(LowLevelError) -> String? {

        #if canImport(WinSDK)

        var nameSize = 0 as DWORD
        var domainSize = 0 as DWORD
        var use = SID_NAME_USE(0)

        LookupAccountSidW(nil, identity.rawId.psid.unsafelyCastedMutableRawPtr, nil, &nameSize, nil, &domainSize, nil)
        let error = GetLastError()
        guard error == ERROR_INSUFFICIENT_BUFFER else {
            if error == ERROR_NONE_MAPPED { return nil }
            throw .init(rawSystemCode: error) ?? .unknown
        }

        let nameBuffer = UnsafeMutablePointer<WCHAR>.allocate(capacity: Int(nameSize))
        let domainBuffer = UnsafeMutablePointer<WCHAR>.allocate(capacity: Int(domainSize))
        defer {
            nameBuffer.deallocate()
            domainBuffer.deallocate()
        }

        do {
            try execThrowingCFunction {
                LookupAccountSidW(nil, identity.rawId.psid.unsafelyCastedMutableRawPtr, nameBuffer, &nameSize, domainBuffer, &domainSize, &use)
            }
        } catch let error where error.systemCode?.rawValue == DWORD(ERROR_NONE_MAPPED) {
            return nil
        }

        return String(decodingCString: nameBuffer, as: UTF16.self)

        #else 

        switch identity.platformKind {

            case .user: do {

                let sizeMax = sysconf(Int32(_SC_GETPW_R_SIZE_MAX))

                return try withUnsafeTemporaryAllocationRetrying(
                    of: CChar.self, 
                    initialCapacity: sizeMax > 0 ? sizeMax : 1024
                ) { buffer throws(LowLevelError) in

                    var pwd = passwd()
                    var result = nil as UnsafeMutablePointer<passwd>?
                    let error = getpwuid_r(identity.rawId, &pwd, buffer.baseAddress!, buffer.count, &result)

                    // Some libcs (Bionic for groups) report a missing entry as ENOENT instead of 0 with a NULL result.
                    if error == ENOENT { return .result(nil) }
                    if error == ERANGE { return .retry(requiredCapacity: nil) }
                    guard error == 0 else { throw .init(rawSystemCode: error)! }

                    guard result != nil, let name = pwd.pw_name else { return .result(nil) }

                    return .result(name.withMemoryRebound(to: UTF8.CodeUnit.self, capacity: 1) { pointer in
                        String(decodingCString: pointer, as: UTF8.self)
                    })

                }

            }

            case .group: do {

                let sizeMax = sysconf(Int32(_SC_GETGR_R_SIZE_MAX))

                return try withUnsafeTemporaryAllocationRetrying(
                    of: CChar.self, 
                    initialCapacity: sizeMax > 0 ? sizeMax : 1024
                ) { buffer throws(LowLevelError) in

                    var grp = group()
                    var result = nil as UnsafeMutablePointer<group>?
                    let error = getgrgid_r(identity.rawId, &grp, buffer.baseAddress!, buffer.count, &result)

                    if error == ENOENT { return .result(nil) }
                    if error == ERANGE { return .retry(requiredCapacity: nil) }
                    guard error == 0 else { throw .init(rawSystemCode: error)! }

                    guard result != nil, let name = grp.gr_name else { return .result(nil) }

                    return .result(name.withMemoryRebound(to: UTF8.CodeUnit.self, capacity: 1) { pointer in
                        String(decodingCString: pointer, as: UTF8.self)
                    })

                }

            }

        }

        #endif 

    }
    
    
    package static func currentIdentity() throws(LowLevelError) -> PlatformIdentity {

        #if canImport(WinSDK)

        let tokenUserPtr = try WindowsProcessToken.current().getUser()

        // Ths SID in the tokenUserPtr is owned by that value, so we need to first copy it out 

        let sidSize = GetLengthSid(tokenUserPtr.pointee.User.Sid)
        let copiedSidBuffer = UnsafeMutableRawPointer.allocate(byteCount: Int(sidSize), alignment: MemoryLayout<SID>.alignment)
        copiedSidBuffer.copyMemory(from: tokenUserPtr.pointee.User.Sid, byteCount: Int(sidSize))

        return .init(rawId: .init(unsafeOwningPSid: copiedSidBuffer, deallocator: { $0.deallocate() }), platformKind: .user)

        #else 

        let uid = getuid()
        return PlatformIdentity(rawId: uid, platformKind: .user)

        #endif
    
    }


    #if canImport(WinSDK)

    /// Process-wide Authz resource manager handle, stored as a pointer bit pattern
    /// (0 = not yet created). Created lazily on first use and never freed; creation
    /// failure is not cached, so a failing call throws and the next call retries.
    private static let sharedAuthzResourceManagerBits = Mutex<UInt>(0)


    package static func sharedAuthzResourceManager() throws(LowLevelError) -> AUTHZ_RESOURCE_MANAGER_HANDLE {

        let bits = try sharedAuthzResourceManagerBits.withLock { (bits) throws(LowLevelError) -> UInt in

            if bits != 0 { return bits }

            var authResourceManager = nil as AUTHZ_RESOURCE_MANAGER_HANDLE?
            try execThrowingCFunction {
                AuthzInitializeResourceManager(
                    DWORD(AUTHZ_RM_FLAG_NO_AUDIT), 
                    nil, nil, nil, nil, 
                    &authResourceManager
                )
            }
            guard let authResourceManager else {
                try LowLevelError.assertError(fallbackToUnknownError: true)
            }
            bits = UInt(bitPattern: authResourceManager)
            return bits

        }

        guard let handle = AUTHZ_RESOURCE_MANAGER_HANDLE(bitPattern: bits) else {
            fatalError("Shared Authz resource manager is unexpectedly null after initialization")
        }
        return handle

    }


    package static func effectiveAccessMask(
        for identity: PlatformIdentity, 
        whenAccessing securityDescriptor: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) -> WindowsAccessMask {

        let authResourceManager = try sharedAuthzResourceManager()

        var authClientContext = nil as AUTHZ_CLIENT_CONTEXT_HANDLE?
        try execThrowingCFunction {
            AuthzInitializeContextFromSid(0, identity.rawId.psid.unsafelyCastedMutableRawPtr, authResourceManager, nil, LUID(), nil, &authClientContext)
        }
        guard let authClientContext else {
            try LowLevelError.assertError(fallbackToUnknownError: true)
        }
        defer { AuthzFreeContext(authClientContext) }

        return try effectiveAccessMask(inContext: authClientContext, whenAccessing: securityDescriptor)

    }


    package static func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) -> WindowsAccessMask {

        let authResourceManager = try sharedAuthzResourceManager()
        let processToken = try WindowsProcessToken.current()

        var authClientContext = nil as AUTHZ_CLIENT_CONTEXT_HANDLE?
        try execThrowingCFunction {
            AuthzInitializeContextFromToken(0, processToken.unsafeRawHandle, authResourceManager, nil, LUID(), nil, &authClientContext)
        }
        guard let authClientContext else {
            try LowLevelError.assertError(fallbackToUnknownError: true)
        }
        defer { AuthzFreeContext(authClientContext) }

        return try effectiveAccessMask(inContext: authClientContext, whenAccessing: securityDescriptor)

    }


    // NOTE: No generic-rights mapping happens here on purpose. Authz evaluates ACE masks
    // bit-literally and never returns GENERIC_* bits for MAXIMUM_ALLOWED.
    // Windows maps generic bits when inheritable ACEs are instantiated onto children, not
    // at access-check time.
    private static func effectiveAccessMask(
        inContext authClientContext: AUTHZ_CLIENT_CONTEXT_HANDLE, 
        whenAccessing securityDescriptor: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) -> WindowsAccessMask {

        var request = AUTHZ_ACCESS_REQUEST(
            DesiredAccess: DWORD(MAXIMUM_ALLOWED), 
            PrincipalSelfSid: nil, ObjectTypeList: nil, ObjectTypeListLength: 0, OptionalArguments: nil
        )

        var grantedAccessMask = 0 as DWORD
        var error = 0 as DWORD

        try execThrowingCFunction {
            withUnsafeMutablePointer(to: &grantedAccessMask) { grantedAccessMaskPtr in 
                withUnsafeMutablePointer(to: &error) { errorPtr in 
                    var reply = AUTHZ_ACCESS_REPLY(
                        ResultListLength: 1, 
                        GrantedAccessMask: grantedAccessMaskPtr, 
                        SaclEvaluationResults: nil, 
                        Error: errorPtr
                    )
                    return AuthzAccessCheck(0, authClientContext, &request, nil, securityDescriptor.psd.unsafelyCastedMutableRawPtr, nil, 0, &reply, nil)
                }
            }
        }

        // MAXIMUM_ALLOWED-only requests encode "zero access bits granted" as
        // ERROR_ACCESS_DENIED with a zero granted mask (AUTHZ_ACCESS_REPLY documents
        // exactly three per-element codes; the only other one, ERROR_PRIVILEGE_NOT_HELD,
        // requires requesting ACCESS_SYSTEM_SECURITY, which this call never does).
        // That is a legitimate empty result, not a failure. Structural failures (bad SD,
        // missing owner) fail the AuthzAccessCheck call itself and throw above.
        switch (error, grantedAccessMask) {
            case (SystemErrorCode.accessDenied.rawValue, 0): return .init(rawValue: 0)
            case (LowLevelError.successCode, let mask): return .init(rawValue: mask)
            case (let errorCode, _): throw .init(rawSystemCode: errorCode)!
        }

    }
    #endif

}
