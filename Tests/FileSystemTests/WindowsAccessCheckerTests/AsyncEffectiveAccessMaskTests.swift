#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftAsyncFileSystem


extension WindowsAccessCheckerTests {

    /// Forwarding contract of `WindowsAsyncAccessChecker`: every overload is a shell over the
    /// synchronous checker, whose semantics `EffectiveAccessMaskTests` pins. The overloads are
    /// checked against a hand-computed mask (fixtures as in `EffectiveAccessMaskTests`) and for
    /// their pre-submit cancellation checkpoint. The owned descriptor overloads forward alike, so
    /// only the absolute one is exercised.
    @Suite("Async effective access mask")
    struct AsyncEffectiveAccessMaskTests {

        /// The overload that receives the security descriptor.
        enum DescriptorForm {
            case view
            case absolute
        }

    }

}



extension WindowsAccessCheckerTests.AsyncEffectiveAccessMaskTests {

    private static var fileGenericRead: WindowsAccessMask { .init(rawValue: FILE_GENERIC_READ) }


    private static var identityPermission: WindowsAccessMask { [.readData, .writeAttributes, .synchronize] }


    private static var evaluatedIdentity: PlatformIdentity { .init(rawId: .localService, platformKind: .user) }


    /// A descriptor that allows `evaluatedIdentity` `identityPermission`.
    private static func makeIdentityDescriptor() -> WindowsAbsoluteSecurityDescriptor {
        let acl = WindowsRawAcl(entries: [
            .init(permission: identityPermission, trustee: .init(sid: evaluatedIdentity.rawId, type: .user))
        ])
        return WindowsAbsoluteSecurityDescriptor(dacl: .acl(acl), owner: .system, group: .system)
    }


    /// A descriptor that allows Everyone `fileGenericRead`.
    private static func makeEveryoneDescriptor() -> WindowsAbsoluteSecurityDescriptor {
        let acl = WindowsRawAcl(entries: [
            .init(permission: fileGenericRead, trustee: .everyone)
        ])
        return WindowsAbsoluteSecurityDescriptor(dacl: .acl(acl), owner: .system, group: .system)
    }


    /// Runs `body` inside a task that is already cancelled when the evaluation is entered and
    /// expects the standard cancellation error (kind `.cancelled`, no system code, a
    /// `CancellationError` underneath). A successful evaluation fails the expectation, so it also
    /// proves the body never ran.
    private static func expectPreCancelled(
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: sending @escaping @isolated(any) () async throws -> WindowsAccessMask
    ) async {
        let task = Task {
            // Make the cancellation observable before the evaluation is entered.
            while !Task.isCancelled { await Task.yield() }
            return try await body()
        }
        task.cancel()

        let error = await #expect(throws: PlatformError.self, sourceLocation: sourceLocation) {
            try await task.value
        }
        #expect(error?.kind == .cancelled, sourceLocation: sourceLocation)
        #expect(error?.systemCode == nil, sourceLocation: sourceLocation)
        #expect(error?.underlyingError is CancellationError, sourceLocation: sourceLocation)
    }


    @Test(arguments: [.view, .absolute] as [DescriptorForm])
    func `effectiveAccessMask forwards the descriptor`(_ form: DescriptorForm) async throws {

        let sd = Self.makeIdentityDescriptor()
        let checker = WindowsAsyncAccessChecker()

        let granted = switch form {
            case .view:     try await checker.effectiveAccessMask(for: Self.evaluatedIdentity, whenAccessing: sd.view)
            case .absolute: try await checker.effectiveAccessMask(for: Self.evaluatedIdentity, whenAccessing: sd)
        }

        #expect(granted == Self.identityPermission)

    }


    @Test(arguments: [.view, .absolute] as [DescriptorForm])
    func `effectiveAccessMaskForCurrentProcess forwards the descriptor`(_ form: DescriptorForm) async throws {

        let sd = Self.makeEveryoneDescriptor()
        let checker = WindowsAsyncAccessChecker()

        let granted = switch form {
            case .view:     try await checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd.view)
            case .absolute: try await checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd)
        }

        #expect(granted == Self.fileGenericRead)

    }


    @Test(arguments: [.view, .absolute] as [DescriptorForm])
    func `Pre-cancelled effectiveAccessMask reports cancellation`(_ form: DescriptorForm) async {

        await Self.expectPreCancelled {
            let sd = Self.makeIdentityDescriptor()
            let checker = WindowsAsyncAccessChecker()
            return switch form {
                case .view:     try await checker.effectiveAccessMask(for: Self.evaluatedIdentity, whenAccessing: sd.view)
                case .absolute: try await checker.effectiveAccessMask(for: Self.evaluatedIdentity, whenAccessing: sd)
            }
        }

    }


    @Test(arguments: [.view, .absolute] as [DescriptorForm])
    func `Pre-cancelled effectiveAccessMaskForCurrentProcess reports cancellation`(_ form: DescriptorForm) async {

        await Self.expectPreCancelled {
            let sd = Self.makeEveryoneDescriptor()
            let checker = WindowsAsyncAccessChecker()
            return switch form {
                case .view:     try await checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd.view)
                case .absolute: try await checker.effectiveAccessMaskForCurrentProcess(whenAccessing: sd)
            }
        }

    }

}

#endif
