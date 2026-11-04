#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("ACL state view")
    struct WindowsAclStateViewTests {}

}



// Most of these tests read the states from descriptors, since the descriptor view decodes them
// on its own. The descriptor API itself is covered by its own suite.
//
// `WindowsRawAclState.View` is `~Escapable`, so a bare `#expect(state.isAbsent)` fails to compile:
// the macro rewrites it into a member access that requires `Escapable`. Comparing the property
// instead keeps the macro on its binary-operation path.
extension PlatformTypesAPITests.WindowsSecurityTests.WindowsAclStateViewTests {

    /// A descriptor straight out of `InitializeSecurityDescriptor`, which leaves both the
    /// DACL and the SACL unset rather than present-and-NULL.
    private static func makeDescriptorWithoutAcls() -> WindowsRawSecurityDescriptor {
        var absoluteDescriptor = SECURITY_DESCRIPTOR()
        InitializeSecurityDescriptor(&absoluteDescriptor, DWORD(SECURITY_DESCRIPTOR_REVISION))

        var size = 0 as DWORD
        _ = withUnsafeMutablePointer(to: &absoluteDescriptor) { descriptorPointer in
            MakeSelfRelativeSD(descriptorPointer, nil, &size)
        }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<DWORD>.alignment
        )
        _ = withUnsafeMutablePointer(to: &absoluteDescriptor) { descriptorPointer in
            MakeSelfRelativeSD(descriptorPointer, buffer, &size)
        }

        return .init(unsafeOwningSdPtr: buffer, allocator: .swift)
    }


    private static func makeDescriptorWithDacl() -> WindowsRawSecurityDescriptor {
        WindowsRawSecurityDescriptor(
            dacl: .acl(.init(entries: [.init(permission: .readData, trustee: .everyone)]))
        ).makeSelfRelative()
    }


    private static func makeDescriptorWithNullDacl() -> WindowsRawSecurityDescriptor {
        WindowsRawSecurityDescriptor(dacl: .null).makeSelfRelative()
    }


    @Test
    func `Unset DACL reports the absent state`() {

        let descriptor = Self.makeDescriptorWithoutAcls()
        let state = descriptor.view.dacl

        #expect(state.case == .absent)
        #expect(state.isAbsent == true)
        #expect(state.isNull == false)

    }


    @Test
    func `Null DACL is present without an ACL`() {

        let descriptor = Self.makeDescriptorWithNullDacl()
        let state = descriptor.view.dacl

        #expect(state.case == .null)
        #expect(state.isAbsent == false)
        #expect(state.isNull == true)

    }


    @Test
    func `Present DACL exposes its ACEs`() {

        let descriptor = Self.makeDescriptorWithDacl()
        let state = descriptor.view.dacl

        #expect(state.case == .acl)
        #expect(state.isAbsent == false)
        #expect(state.isNull == false)

        // Optional-chaining a subscript into the borrowed ACL crashes the Windows 6.2
        // MoveOnlyChecker, so the ACL is bound before its ACEs are read.
        if let acl = state.value {
            #expect(acl.aceCount == 1)
            #expect(acl[0].permission.sid.string == "S-1-1-0")
        } else {
            Issue.record("A present DACL should expose its ACL")
        }

    }


    @Test
    func `detach copies a present ACL and outlives its descriptor`() {

        let detachedState = {
            let descriptor = Self.makeDescriptorWithDacl()
            return descriptor.view.dacl.detach()
        }()

        #expect(detachedState.case == .acl)

        // `WindowsRawAcl` is `~Copyable`, so the macro cannot optional-chain into it here
        // without consuming it.
        if let detachedAcl = detachedState.value {
            #expect(detachedAcl.aceCount == 1)
            #expect(detachedAcl[0].permission.sid.string == "S-1-1-0")
        } else {
            Issue.record("A present DACL should detach into an owning copy")
        }

    }


    @Test
    func `detach preserves the absent and null states`() {

        #expect(Self.makeDescriptorWithoutAcls().view.dacl.detach().case == .absent)
        #expect(Self.makeDescriptorWithNullDacl().view.dacl.detach().case == .null)

    }


    @Test
    func `view of an owning state reports the absent and null states`() {

        let absent = WindowsRawAclState.absent
        let null = WindowsRawAclState.null

        #expect(absent.view.case == .absent)
        #expect(null.view.case == .null)

    }


    @Test
    func `view of an owning state exposes a present ACL`() {

        let state = WindowsRawAclState.acl(.init(entries: [.init(permission: .readData, trustee: .everyone)]))
        let view = state.view

        #expect(view.case == .acl)
        #expect(view.value?.map { $0.permission.sid.string } == ["S-1-1-0"])

    }

}

#endif
