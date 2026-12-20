#if canImport(WinSDK)

import PlatformCLib
import Testing
import FileSystemCore
import SwiftFileSystem


extension WindowsAccessCheckerTests {

    /// Value-level tests over constructed security descriptors; no files are involved.
    ///
    /// Expected masks are hand-computed from the DACL contents. Descriptors are built
    /// through the independently tested `WindowsRawSecurityDescriptor` machinery
    /// with SYSTEM as owner/group (so no owner-implied rights leak into results),
    /// except where a test targets the owner-implied grant itself.
    ///
    /// The evaluated identity is LOCAL SERVICE rather than the current user: its groups
    /// resolve locally everywhere (those of a Windows container's virtual account do not),
    /// and the test process does not hold it, so a granted mask can only come from
    /// evaluating that identity rather than the caller's own token.
    @Suite("Effective access mask")
    struct EffectiveAccessMaskTests {}

}



extension WindowsAccessCheckerTests.EffectiveAccessMaskTests {

    private var fileGenericRead: WindowsAccessMask { .init(rawValue: FILE_GENERIC_READ) }


    private var evaluatedIdentity: PlatformIdentity {
        .init(rawId: .localService, platformKind: .user)
    }


    private var evaluatedTrustee: WindowsExplicitAccess.Trustee {
        .init(sid: .localService)
    }


    /// Cancels when Authz cannot build a SID-based context for `identity` because it
    /// cannot resolve the identity's groups, as for the virtual account a Windows
    /// container runs under (ERROR_NO_SUCH_DOMAIN).
    private func requireSidBasedEvaluation(
        of identity: PlatformIdentity,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var resourceManager = nil as AUTHZ_RESOURCE_MANAGER_HANDLE?
        try #require(
            AuthzInitializeResourceManager(DWORD(AUTHZ_RM_FLAG_NO_AUDIT), nil, nil, nil, nil, &resourceManager),
            sourceLocation: sourceLocation
        )
        defer { AuthzFreeResourceManager(resourceManager) }

        var context = nil as AUTHZ_CLIENT_CONTEXT_HANDLE?
        if AuthzInitializeContextFromSid(0, identity.rawId.psid.unsafelyCastedMutableRawPtr, resourceManager, nil, LUID(), nil, &context) {
            AuthzFreeContext(context)
            return
        }
        let error = GetLastError()
        try #require(
            error == ERROR_NO_SUCH_DOMAIN,
            "AuthzInitializeContextFromSid failed with \(error)",
            sourceLocation: sourceLocation
        )
        try Test.cancel("Authz cannot resolve the groups of \(identity)", sourceLocation: sourceLocation)
    }


    private func makeSelfRelativeSD(
        owner: WindowsSid = .system,
        dacl: consuming WindowsRawAclState
    ) -> WindowsRawSecurityDescriptor {
        WindowsRawSecurityDescriptor(dacl: dacl, owner: owner, group: .system).makeSelfRelative()
    }


    @Test
    func `Allow entry grants exactly its mask`() throws {

        let identity = evaluatedIdentity
        let permission = [.readData, .readAttributes, .synchronize] as WindowsAccessMask
        let acl = WindowsRawAcl(entries: [
            .init(permission: permission, trusteeSid: identity.rawId)
        ])
        let sd = makeSelfRelativeSD(dacl: .acl(acl))

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == permission)

    }


    @Test
    func `Deny entry is subtracted from allow grant`() throws {

        let identity = evaluatedIdentity
        let acl = WindowsRawAcl(entries: [
            .init(permission: .readData, accessMode: .denyAccess, trustee: evaluatedTrustee),
            .init(permission: fileGenericRead, trustee: evaluatedTrustee),
        ])
        let sd = makeSelfRelativeSD(dacl: .acl(acl))

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == fileGenericRead.subtracting(.readData))

    }


    @Test
    func `Owner is implicitly granted readControl and writeDAC`() throws {

        let identity = evaluatedIdentity
        let sd = makeSelfRelativeSD(owner: identity.rawId, dacl: .acl(WindowsRawAcl(entries: [])))

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == [.readControl, .writeDAC])

    }


    @Test
    func `Null DACL grants all standard and specific rights`() throws {

        let identity = evaluatedIdentity
        let sd = makeSelfRelativeSD(dacl: .null)

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == .init(rawValue: 0x001F_FFFF))

    }


    @Test
    func `Absent DACL is equivalent to null DACL`() throws {

        // MSDN warns the descriptor must carry DACL information (error 87), but measured
        // behavior is that AuthzAccessCheck treats an absent DACL like a null one:
        // unprotected, full grant. This also pins the three-state design's claim that
        // .absent and .null are equivalent at access-check level.
        let identity = evaluatedIdentity
        let sd = makeSelfRelativeSD(dacl: .absent)

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == .init(rawValue: 0x001F_FFFF))

    }


    @Test
    func `Missing owner evaluation fails`() throws {

        let identity = evaluatedIdentity

        let error = #expect(throws: PlatformError.self) {
            let acl = WindowsRawAcl(entries: [
                .init(permission: .readData, trustee: evaluatedTrustee)
            ])
            let sd = WindowsRawSecurityDescriptor(dacl: .acl(acl)).makeSelfRelative()
            _ = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)
        }

        #expect(error?.systemCode == .invalidParameter)

    }


    @Test
    func `Empty DACL grants nothing`() throws {

        // Empty (present, zero entries) is deny-all, unlike the allow-all null DACL;
        // the result is an empty mask, not an error.
        let identity = evaluatedIdentity
        let sd = makeSelfRelativeSD(dacl: .acl(WindowsRawAcl(entries: [])))

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == [])

    }


    @Test
    func `Inherit-only entry is excluded`() throws {

        let identity = evaluatedIdentity
        let acl = WindowsRawAcl(entries: [
            .init(
                permission: .writeData,
                inheritance: [.inheritOnly, .allSubItems],
                trustee: evaluatedTrustee
            ),
            .init(permission: .readData, trustee: evaluatedTrustee),
        ])
        let sd = makeSelfRelativeSD(dacl: .acl(acl))

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == .readData)

    }


    @Test
    func `Unmapped generic bits grant nothing`() throws {

        // Generic bits are mapped when inheritable entries are instantiated, never at
        // check time; a non-inherit-only entry carrying them is degenerate and matches
        // real open behavior by granting nothing.
        let identity = evaluatedIdentity
        let acl = WindowsRawAcl(entries: [
            .init(permission: .genericRead, trustee: evaluatedTrustee)
        ])
        let sd = makeSelfRelativeSD(dacl: .acl(acl))

        let granted = try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)

        #expect(granted == [])

    }


    @Test
    func `ForCurrentProcess matches explicit current identity`() throws {

        let user = try PlatformAccountSystem().currentIdentity()
        try requireSidBasedEvaluation(of: user)
        let acl = WindowsRawAcl(entries: [
            .init(permission: fileGenericRead, trustee: .everyone)
        ])
        let sd = makeSelfRelativeSD(dacl: .acl(acl))

        let byToken = try WindowsAccessChecker().effectiveAccessMaskForCurrentProcess(whenAccessing: sd)
        let bySid = try WindowsAccessChecker().effectiveAccessMask(for: user, whenAccessing: sd)

        #expect(byToken == fileGenericRead)
        #expect(byToken == bySid)

    }


    @Test
    func `Every descriptor form evaluates alike`() throws {

        // The view overload is fed both storage formats; the owned overloads forward to it.
        let identity = evaluatedIdentity
        let permission = [.readData, .writeAttributes, .synchronize] as WindowsAccessMask
        let acl = WindowsRawAcl(entries: [
            .init(permission: permission, trustee: evaluatedTrustee)
        ])
        let absoluteSD = WindowsRawSecurityDescriptor(dacl: .acl(acl), owner: .system, group: .system)
        let selfRelativeSD = absoluteSD.makeSelfRelative()
        let checker = WindowsAccessChecker()

        let byAbsoluteView = try checker.effectiveAccessMask(for: identity, whenAccessing: absoluteSD.view)
        let bySelfRelativeView = try checker.effectiveAccessMask(for: identity, whenAccessing: selfRelativeSD.view)
        let byAbsolute = try checker.effectiveAccessMask(for: identity, whenAccessing: absoluteSD)
        let bySelfRelative = try checker.effectiveAccessMask(for: identity, whenAccessing: selfRelativeSD)

        #expect(byAbsoluteView == permission)
        #expect(bySelfRelativeView == permission)
        #expect(byAbsolute == permission)
        #expect(bySelfRelative == permission)

    }


    @Test
    func `ForCurrentProcess evaluates every descriptor form alike`() throws {

        let acl = WindowsRawAcl(entries: [
            .init(permission: fileGenericRead, trustee: .everyone)
        ])
        let absoluteSD = WindowsRawSecurityDescriptor(dacl: .acl(acl), owner: .system, group: .system)
        let selfRelativeSD = absoluteSD.makeSelfRelative()
        let checker = WindowsAccessChecker()

        let byAbsoluteView = try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: absoluteSD.view)
        let bySelfRelativeView = try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: selfRelativeSD.view)
        let byAbsolute = try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: absoluteSD)
        let bySelfRelative = try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: selfRelativeSD)

        #expect(byAbsoluteView == fileGenericRead)
        #expect(bySelfRelativeView == fileGenericRead)
        #expect(byAbsolute == fileGenericRead)
        #expect(bySelfRelative == fileGenericRead)

    }


    // The thread impersonates a copy of the process token in which Everyone is deny-only, so
    // the DACL's only entry stops applying exactly while the impersonation lasts.
    @Test
    func `ForCurrentProcess uses the impersonation token of the calling thread`() throws {

        let acl = WindowsRawAcl(entries: [
            .init(permission: fileGenericRead, trustee: .everyone)
        ])
        let sd = makeSelfRelativeSD(dacl: .acl(acl))
        let checker = WindowsAccessChecker()

        var optionalProcessToken = nil as HANDLE?
        try #require(
            OpenProcessToken(
                GetCurrentProcess(),
                DWORD(TOKEN_QUERY | TOKEN_DUPLICATE | TOKEN_IMPERSONATE),
                &optionalProcessToken
            )
        )
        let processToken = try #require(optionalProcessToken)
        defer { CloseHandle(processToken) }

        var optionalRestrictedToken = nil as HANDLE?
        try #require(
            WindowsSid.everyone.withUnsafePSid { everyoneSid in
                var disabledSid = SID_AND_ATTRIBUTES(Sid: everyoneSid, Attributes: 0)
                return CreateRestrictedToken(processToken, 0, 1, &disabledSid, 0, nil, 0, nil, &optionalRestrictedToken)
            }
        )
        let restrictedToken = try #require(optionalRestrictedToken)
        defer { CloseHandle(restrictedToken) }

        #expect(try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd) == fileGenericRead)

        try #require(ImpersonateLoggedOnUser(restrictedToken))
        do {
            defer { _ = RevertToSelf() }
            #expect(try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd) == [])
        }

        #expect(try checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd) == fileGenericRead)

    }


    // The resource manager is never freed, so every evaluation would leak one if the handle were
    // not kept. Only heap memory would grow: a resource manager holds no kernel handle, so
    // counting the handles of the process cannot detect the leak.
    @Test
    func `The shared Authz resource manager is the same on every request`() throws {

        let first = try InternalPlatformAPI.sharedAuthzResourceManager()
        let second = try InternalPlatformAPI.sharedAuthzResourceManager()

        #expect(first == second)

    }


    // White-box smoke test: the implementation shares one process-wide Authz resource
    // manager, so this hammers concurrent context creation and checks against that one
    // handle. It can only demonstrate that concurrent use is safe (a crash or wrong
    // mask would surface here); the test above checks that the handle is shared.
    @Test
    func `Concurrent evaluations return correct masks`() async throws {

        let identity = evaluatedIdentity
        let permission = [.readData, .writeAttributes, .synchronize] as WindowsAccessMask

        try await withThrowingTaskGroup(of: WindowsAccessMask.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let acl = WindowsRawAcl(entries: [
                        .init(permission: permission, trusteeSid: identity.rawId)
                    ])
                    let sd = WindowsRawSecurityDescriptor(
                        dacl: .acl(acl),
                        owner: .system,
                        group: .system
                    ).makeSelfRelative()
                    return try WindowsAccessChecker().effectiveAccessMask(for: identity, whenAccessing: sd)
                }
            }
            for try await granted in group {
                #expect(granted == permission)
            }
        }

    }

}

#endif
