#if canImport(WinSDK)

import SwiftFileSystem


/// APIs for evaluating the effective access that would be granted by a Windows security descriptor 
/// to an identity.
public struct WindowsAsyncAccessChecker: Sendable {

    let syncAccessChecker: WindowsAccessChecker
    /// The executor for executing the operations
    public let executor: AsyncFileSystemExecutor

    public init(executor: AsyncFileSystemExecutor = .defaultExecutor) {
        self.executor = executor
        self.syncAccessChecker = .init()
    }

}



extension WindowsAsyncAccessChecker {

    /// Evaluates the access mask the given identity would be granted by the security descriptor.
    /// - Parameters:
    ///   - identity: The identity to evaluate.
    ///   - securityDescriptor: The security descriptor to evaluate against.
    /// 
    /// - Attention: To evaluate the effective access mask for the current process, use 
    ///              ``effectiveAccessMaskForCurrentProcess(whenAccessing:)-(WindowsSecurityDescriptorView)``
    ///              instead, which evaluates an actual token rather than just the SID of the current account.
    /// 
    /// - Attention: The security descriptor must carry an owner. Evaluating one without it fails with
    ///              an invalid-parameter error.
    ///
    /// - Note: If the security descriptor grants no access at all, an empty mask is returned rather
    ///         than an access-denied error, unlike `AuthzAccessCheck`, which reports
    ///         `ERROR_ACCESS_DENIED` for a `MAXIMUM_ALLOWED` request that grants nothing.
    @concurrent
    public func effectiveAccessMask(
        for identity: PlatformIdentity,
        whenAccessing securityDescriptor: WindowsSecurityDescriptorView
    ) async throws(PlatformError) -> WindowsAccessMask {
        return try await executor.runCancellable { () throws(PlatformError) in
            try self.syncAccessChecker.effectiveAccessMask(for: identity, whenAccessing: securityDescriptor)
        }
        .getThrowingPlatformError(operation: .queryEffectiveAccessMask)
    }


    /// Evaluates the access mask the given identity would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMask(for:whenAccessing:)-(_,WindowsSecurityDescriptorView)``
    @concurrent
    public func effectiveAccessMask(
        for identity: PlatformIdentity,
        whenAccessing securityDescriptor: borrowing WindowsSelfRelativeSecurityDescriptor
    ) async throws(PlatformError) -> WindowsAccessMask {
        return try await effectiveAccessMask(for: identity, whenAccessing: securityDescriptor.view)
    }


    /// Evaluates the access mask the given identity would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMask(for:whenAccessing:)-(_,WindowsSecurityDescriptorView)``
    @concurrent
    public func effectiveAccessMask(
        for identity: PlatformIdentity,
        whenAccessing securityDescriptor: borrowing WindowsAbsoluteSecurityDescriptor
    ) async throws(PlatformError) -> WindowsAccessMask {
        return try await effectiveAccessMask(for: identity, whenAccessing: securityDescriptor.view)
    }


    /// Evaluates the access mask the current process would be granted by the security descriptor.
    ///
    /// The check evaluates a token rather than a SID, so the token's actual group list — including
    /// deny-only and restricted SIDs — is reflected. This is more faithful than calling
    /// ``effectiveAccessMask(for:whenAccessing:)-(_,WindowsSecurityDescriptorView)`` with the current identity.
    ///
    /// - Attention: The check runs on an executor thread, so impersonation on the calling thread is not
    ///              carried over: the executor thread's impersonation token is used if it has one,
    ///              otherwise the process token. To evaluate for an impersonated client, use the
    ///              synchronous `WindowsAccessChecker` on the impersonating thread.
    ///
    /// - Attention: The security descriptor must carry an owner. Evaluating one without it fails with
    ///              an invalid-parameter error.
    ///
    /// - Note: If the security descriptor grants no access at all, an empty mask is returned rather
    ///         than an access-denied error, unlike `AuthzAccessCheck`, which reports
    ///         `ERROR_ACCESS_DENIED` for a `MAXIMUM_ALLOWED` request that grants nothing.
    @concurrent
    public func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: WindowsSecurityDescriptorView
    ) async throws(PlatformError) -> WindowsAccessMask {
        return try await executor.runCancellable { () throws(PlatformError) in
            try self.syncAccessChecker.effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor)
        }
        .getThrowingPlatformError(operation: .queryEffectiveAccessMask)
    }


    /// Evaluates the access mask the current process would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMaskForCurrentProcess(whenAccessing:)-(WindowsSecurityDescriptorView)``
    @concurrent
    public func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: borrowing WindowsSelfRelativeSecurityDescriptor
    ) async throws(PlatformError) -> WindowsAccessMask {
        return try await effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }


    /// Evaluates the access mask the current process would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMaskForCurrentProcess(whenAccessing:)-(WindowsSecurityDescriptorView)``
    @concurrent
    public func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: borrowing WindowsAbsoluteSecurityDescriptor
    ) async throws(PlatformError) -> WindowsAccessMask {
        return try await effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }

}

#endif
