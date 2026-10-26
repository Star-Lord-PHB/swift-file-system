#if canImport(WinSDK)
import FileSystemCore


/// APIs for evaluating the effective access that would be granted by a Windows security descriptor 
/// to an identity.
public struct WindowsAccessChecker: Sendable {

    public init() { }

}



extension WindowsAccessChecker {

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
    public func effectiveAccessMask(
        for identity: PlatformIdentity,
        whenAccessing securityDescriptor: WindowsSecurityDescriptorView
    ) throws(PlatformError) -> WindowsAccessMask {
        return try catchLowLevelError(operation: .queryEffectiveAccessMask) { () throws(LowLevelError) in
            try InternalPlatformAPI.effectiveAccessMask(for: identity, whenAccessing: securityDescriptor)
        }
    }


    /// Evaluates the access mask the given identity would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMask(for:whenAccessing:)-(_,WindowsSecurityDescriptorView)``
    public func effectiveAccessMask(
        for identity: PlatformIdentity,
        whenAccessing securityDescriptor: borrowing WindowsSelfRelativeSecurityDescriptor
    ) throws(PlatformError) -> WindowsAccessMask {
        return try effectiveAccessMask(for: identity, whenAccessing: securityDescriptor.view)
    }


    /// Evaluates the access mask the given identity would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMask(for:whenAccessing:)-(_,WindowsSecurityDescriptorView)``
    public func effectiveAccessMask(
        for identity: PlatformIdentity,
        whenAccessing securityDescriptor: borrowing WindowsAbsoluteSecurityDescriptor
    ) throws(PlatformError) -> WindowsAccessMask {
        return try effectiveAccessMask(for: identity, whenAccessing: securityDescriptor.view)
    }


    /// Evaluates the access mask the current process would be granted by the security descriptor.
    ///
    /// The check uses the calling thread's impersonation token if the thread is impersonating, and
    /// the process token otherwise. Either way the token's actual group list — including deny-only
    /// and restricted SIDs — is reflected. This is more faithful than calling 
    /// ``effectiveAccessMask(for:whenAccessing:)-(_,WindowsSecurityDescriptorView)`` with the current identity.
    /// 
    /// - Attention: The security descriptor must carry an owner. Evaluating one without it fails with
    ///              an invalid-parameter error.
    ///
    /// - Note: If the security descriptor grants no access at all, an empty mask is returned rather
    ///         than an access-denied error, unlike `AuthzAccessCheck`, which reports
    ///         `ERROR_ACCESS_DENIED` for a `MAXIMUM_ALLOWED` request that grants nothing.
    public func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: WindowsSecurityDescriptorView
    ) throws(PlatformError) -> WindowsAccessMask {
        return try catchLowLevelError(operation: .queryEffectiveAccessMask) { () throws(LowLevelError) in
            try InternalPlatformAPI.effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor)
        }
    }


    /// Evaluates the access mask the current process would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMaskForCurrentProcess(whenAccessing:)-(WindowsSecurityDescriptorView)``
    public func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: borrowing WindowsSelfRelativeSecurityDescriptor
    ) throws(PlatformError) -> WindowsAccessMask {
        return try effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }


    /// Evaluates the access mask the current process would be granted by the security descriptor.
    ///
    /// - Seealso: ``effectiveAccessMaskForCurrentProcess(whenAccessing:)-(WindowsSecurityDescriptorView)``
    public func effectiveAccessMaskForCurrentProcess(
        whenAccessing securityDescriptor: borrowing WindowsAbsoluteSecurityDescriptor
    ) throws(PlatformError) -> WindowsAccessMask {
        return try effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }

}
#endif
