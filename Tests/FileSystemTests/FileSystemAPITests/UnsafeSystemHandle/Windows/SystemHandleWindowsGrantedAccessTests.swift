#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// `grantedAccess()`, which reads the access granted to a handle without needing any access
    /// right on it.
    @Suite("Granted access")
    struct GrantedAccessTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.GrantedAccessTests {

    @Test
    func `Granted access of a reopened handle is the requested access`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let handle = try source.reOpen(withAccess: [.readData, .writeAttributes, .synchronize])

        #expect(try handle.grantedAccess() == [.readData, .writeAttributes, .synchronize])

    }


    @Test
    func `Granted access of a handle duplicated without access is empty`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let handle = try source.duplicate(withAccess: [], inheritable: false)

        #expect(try handle.grantedAccess() == [])

    }

}

#endif
