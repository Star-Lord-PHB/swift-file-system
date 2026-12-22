import Testing
import SwiftFileSystem
import PlatformCLib



extension FileHandleAPITests {

    /// `UnsafeHandleContext` and `UnsafeHandleContext.View`, the borrowed view every handle lends
    /// through `unsafeHandleContext`: the system handle the view exposes and, on Windows, the open
    /// info the context and the view record and the per-call reopen behind the metadata setters.
    @Suite("Handle context")
    struct HandleContextTests {

        typealias Support = FileHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileHandleAPITests.HandleContextTests {

    private func isOpen(_ rawHandle: UnsafeSystemHandle.SystemHandleType) -> Bool {
        #if canImport(WinSDK)
        var flags = 0 as DWORD
        return GetHandleInformation(rawHandle, &flags)
        #else
        return fcntl(rawHandle, F_GETFD) != -1
        #endif
    }


    // `systemHandle` is a `_read` accessor over a temporary owning handle. A caller that throws
    // inside the access aborts the coroutine, and the temporary must still not close the handle
    // it never owned.
    @Test
    func `Throwing inside a borrowed system handle access keeps the handle open`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")
        let handle = try ReadWriteFileHandle(forFileAt: path)
        let context = handle.unsafeHandleContext
        let rawHandle = context.systemHandle.unsafeRawHandle

        #expect(try context.systemHandle.info().size == 8)

        let error = #expect(throws: LowLevelError.self) {
            _ = try context.systemHandle.seek(offset: -1)
        }
        #expect(error?.kind == .invalidInput)

        #expect(isOpen(rawHandle))
        #expect(try handle.info().size == 8)

    }

    #if !canImport(WinSDK)
    @Test
    func `OpenInfo ignores Windows granted access on non-Windows platforms`() {

        var info = UnsafeHandleContext.OpenInfo(
            windowsOpenReparsePoint: true,
            windowsGrantedAccess: .genericAll
        )

        #expect(info.windowsGrantedAccess == nil)

        info.windowsGrantedAccess = .genericRead

        #expect(info.windowsGrantedAccess == nil)
        #expect(info == UnsafeHandleContext.OpenInfo(windowsOpenReparsePoint: true, windowsGrantedAccess: nil))

    }
    #endif

}
