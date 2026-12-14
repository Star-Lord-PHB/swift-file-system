#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib



extension FileHandleAPITests.HandleContextTests {

    /// The open info a context and a view record on Windows: whether the open followed reparse
    /// points, which the metadata reopen resolves the item by, and the access granted to the handle,
    /// which decides whether the metadata access lends the handle itself.
    @Suite("Windows open info")
    struct WindowsOpenInfoTests {

        typealias Support = FileHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileHandleAPITests.HandleContextTests.WindowsOpenInfoTests {

    @Test(arguments: [false, true])
    func `Read handle records in its open info whether it was opened with noFollow`(noFollow: Bool) throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try ReadFileHandle(forFileAt: path, options: .init(noFollow: noFollow))

        let openInfo = handle.unsafeHandleContext.openInfo
        #expect(openInfo.windowsOpenReparsePoint == noFollow)

    }


    @Test(arguments: [false, true])
    func `Directory handle records in its open info whether it was opened with noFollow`(noFollow: Bool) throws {

        let path = try workspace.makeDirectory(at: "directory")
        let handle = try DirectoryHandle(forDirAt: path, options: .init(noFollow: noFollow))

        let openInfo = handle.unsafeHandleContext.openInfo
        #expect(openInfo.windowsOpenReparsePoint == noFollow)

    }


    @Test
    func `Context without open info records the access granted to the handle`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let handle = try source.reOpen(withAccess: [.readData, .writeAttributes, .synchronize])
        let context = UnsafeHandleContext(handle: handle)

        let openInfo = context.openInfo
        #expect(openInfo.windowsGrantedAccess == [.readData, .writeAttributes, .synchronize])

    }


    @Test
    func `View without open info records the access granted to the handle`() throws {

        let path = try workspace.makeFile(at: "file")
        let source = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let handle = try source.reOpen(withAccess: [.readData, .writeAttributes, .synchronize])
        let view = UnsafeHandleContext.View(handle: handle)

        let openInfo = view.openInfo
        #expect(openInfo.windowsGrantedAccess == [.readData, .writeAttributes, .synchronize])

    }


    @Test
    func `Context keeps the granted access its open info gives`() throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let context = UnsafeHandleContext(handle: handle, openInfo: .init(windowsGrantedAccess: [.readData]))

        let openInfo = context.openInfo
        #expect(openInfo.windowsGrantedAccess == [.readData])

    }


    @Test
    func `View keeps the granted access its open info gives`() throws {

        let path = try workspace.makeFile(at: "file")
        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(access: .readOnly))
        let view = UnsafeHandleContext.View(handle: handle, openInfo: .init(windowsGrantedAccess: [.readData]))

        let openInfo = view.openInfo
        #expect(openInfo.windowsGrantedAccess == [.readData])

    }

}

#endif
