#if canImport(WinSDK)

import Testing
import Foundation
import SwiftFileSystem
import PlatformCLib



// `CreateFileW` accepts `CREATE_ALWAYS` with `FILE_FLAG_OPEN_REPARSE_POINT` and overwrites a file
// symbolic link itself, which becomes an empty file, so open() refuses
// `createIfMissing(truncate: true)` with `symlinkItself` before any system call. The guard covers
// only that combination: `never(truncate: true)` opens the item as it is and then empties the data
// of what it opened, which leaves a link and its target alone, and `assertMissing` never replaces
// an existing item.
extension UnsafeSystemHandleAPITests.WindowsTests {

    @Test
    func `createIfMissing(truncate: true) with symlinkItself is unsupported`() throws {

        let path = try workspace.makeFile(at: "file", contents: "contents")

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: path,
                openOptions: .init(
                    access: .writeOnly,
                    creation: .createIfMissing(truncate: true),
                    flags: .symlinkItself
                )
            )
        }

        #expect(error?.kind == .unsupported)
        #expect(error?.systemCode == nil)
        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("contents".utf8))

    }


    @Test
    func `createIfMissing(truncate: true) with symlinkItself on a symlink fails and leaves the link intact`() throws {

        let target = try workspace.makeFile(at: "target", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: link,
                openOptions: .init(
                    access: .writeOnly,
                    creation: .createIfMissing(truncate: true),
                    flags: .symlinkItself
                )
            )
        }

        #expect(error?.kind == .unsupported)
        #expect(error?.systemCode == nil)

        let linkHandle = try UnsafeSystemHandle.open(at: link, openOptions: .init(flags: .symlinkItself))

        #expect(try linkHandle.type() == .symlink)
        #expect(try Data(contentsOf: URL(filePath: target.string)) == Data("target contents".utf8))

        try linkHandle.close()

    }


    // Emptying the link's own data stream leaves its reparse data alone, so the link keeps its
    // target and the target keeps its contents.
    @Test
    func `never(truncate: true) with symlinkItself opens a symlink itself and leaves it and its target unchanged`() throws {

        let target = try workspace.makeFile(at: "target", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)

        let handle = try UnsafeSystemHandle.open(
            at: link,
            openOptions: .init(
                access: .writeOnly,
                creation: .never(truncate: true),
                flags: .symlinkItself
            )
        )
        let type = try handle.type()
        try handle.close()

        #expect(type == .symlink)
        #expect(try Support.ItemSnapshot.capture(at: link).payload == linkSnapshot.payload)
        #expect(try Data(contentsOf: URL(filePath: target.string)) == Data("target contents".utf8))

    }


    @Test
    func `assertMissing with symlinkItself creates a missing file`() throws {

        let path = workspace.path("created")

        let handle = try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .writeOnly,
                creation: .assertMissing,
                flags: .symlinkItself
            )
        )

        let payload = Data("created".utf8)

        try #expect(handle.write(contentsOf: payload.bytes) == 7)
        try handle.close()

        #expect(try Data(contentsOf: URL(filePath: path.string)) == Data("created".utf8))

    }


    // The open reaches the system, which refuses the existing link, instead of being stopped by the
    // guard.
    @Test
    func `assertMissing with symlinkItself on a symlink reports alreadyExists and leaves the link unchanged`() throws {

        let target = try workspace.makeFile(at: "target", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let linkSnapshot = try Support.ItemSnapshot.capture(at: link)

        let error = #expect(throws: LowLevelError.self) {
            _ = try UnsafeSystemHandle.open(
                at: link,
                openOptions: .init(
                    access: .writeOnly,
                    creation: .assertMissing,
                    flags: .symlinkItself
                )
            )
        }

        #expect(error?.kind == .alreadyExists)
        #expect(try Support.ItemSnapshot.capture(at: link).payload == linkSnapshot.payload)

    }

}

#endif
