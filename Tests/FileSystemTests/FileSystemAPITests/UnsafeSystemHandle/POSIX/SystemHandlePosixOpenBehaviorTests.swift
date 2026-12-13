#if !canImport(WinSDK)

import Testing
import Foundation
import SwiftFileSystem
import PlatformCLib



extension UnsafeSystemHandleAPITests.PosixTests {

    @Test(arguments: [true, false])
    func `closeOnExec controls FD_CLOEXEC`(closeOnExec: Bool) throws {

        let path = try workspace.makeFile(at: "file")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(closeOnExec: closeOnExec)
        )

        let descriptorFlags = fcntl(handle.unsafeRawHandle, F_GETFD)

        try #require(descriptorFlags >= 0)
        #expect(((descriptorFlags & FD_CLOEXEC) != 0) == closeOnExec)

        try handle.close()

    }


    @Test
    func `openDir sets FD_CLOEXEC`() throws {

        let path = try workspace.makeDirectory(at: "dir")

        let handle = try UnsafeSystemHandle.openDir(at: path)

        let descriptorFlags = fcntl(handle.unsafeRawHandle, F_GETFD)

        try #require(descriptorFlags >= 0)
        #expect((descriptorFlags & FD_CLOEXEC) != 0)

        try handle.close()

    }


    #if canImport(Darwin)

    // NOTE: `.symlinkItself` is O_SYMLINK on Darwin: the symlink itself opens instead of failing.
    // Other POSIX platforms map it to O_NOFOLLOW and report ELOOP; see the sibling test.
    @Test
    func `symlinkItself flag opens a symlink itself`() throws {

        let target = try workspace.makeFile(at: "target", contents: "data")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let handle = try UnsafeSystemHandle.open(at: link, openOptions: .init(flags: .symlinkItself))

        #expect(try handle.type() == .symlink)

        try handle.close()

    }

    #else

    // NOTE: On Darwin the same options open the symlink itself; see the sibling test.
    @Test
    func `symlinkItself flag reports pathResolutionFailed on a symlink`() throws {

        let target = try workspace.makeFile(at: "target", contents: "data")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(at: link, openOptions: .init(flags: .symlinkItself))
        }

        #expect(error?.kind == .pathResolutionFailed)
        #expect(error?.systemCode == .tooManyLevelSymbolicLinks)

    }

    #endif


    // NOTE: Unlike `.symlinkItself`, `.posix.noFollow` is O_NOFOLLOW on every POSIX platform
    // including Darwin, so opening a symlink with it fails uniformly.
    @Test
    func `noFollow flag rejects a symlink`() throws {

        let target = try workspace.makeFile(at: "target", contents: "data")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: link,
                openOptions: .init(flags: .posix.noFollow)
            )
        }

        #expect(error?.kind == .pathResolutionFailed)
        #expect(error?.systemCode == .tooManyLevelSymbolicLinks)

    }


    @Test
    func `symlinkItself flag opens a regular file`() throws {

        let path = try workspace.makeFile(at: "file", contents: "data")

        let handle = try UnsafeSystemHandle.open(at: path, openOptions: .init(flags: .symlinkItself))

        #expect(try handle.type() == .regular)

        try handle.close()

    }


    @Test
    func `Directory flag on a regular file reports notADirectory`() throws {

        let path = try workspace.makeFile(at: "file")

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(flags: .posix.directory)
            )
        }

        #expect(error?.systemCode == .notADirectory)

    }


    #if !(canImport(Darwin) || os(OpenBSD))

    // NOTE: `.minimal` access is O_PATH here; Darwin and OpenBSD have no O_PATH and fall back to a
    // plain read-only descriptor, so this restriction is not portable.
    @Test
    func `Minimal access permits metadata queries but rejects reads`() throws {

        let path = try workspace.makeFile(at: "file", contents: "data")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(access: .minimal)
        )

        #expect(try handle.type() == .regular)

        let error = #expect(throws: LowLevelError.self) {
            var buffer = Data(count: 1)
            _ = try handle.read(into: buffer.mutableBytes)
        }

        #expect(error?.systemCode == .badFileDescriptor)

        try handle.close()

    }


    // NOTE: `.symlinkItself` is O_NOFOLLOW here, which alone fails on a symlink; paired with the
    // O_PATH access of `.minimal` it addresses the symlink itself, which is the portable way to
    // hold a metadata handle to a link here.
    @Test
    func `Minimal access with the symlinkItself flag opens a symlink itself`() throws {

        let target = try workspace.makeFile(at: "target", contents: "data")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let handle = try UnsafeSystemHandle.open(
            at: link,
            openOptions: .init(access: .minimal, flags: .symlinkItself)
        )

        #expect(try handle.type() == .symlink)

        try handle.close()

    }

    #endif

}

#endif
