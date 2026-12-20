#if os(Linux) || os(Android)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Linux inode flags")
    struct InodeFlagCopyTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.InodeFlagCopyTests {

    /// Inserts `flag` into the item's current flags.
    private func insertFlag(
        _ flag: LinuxInodeFlags,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let flags = try Support.captureNativeInodeFlags(at: path, sourceLocation: sourceLocation)
        try Support.setNativeInodeFlags(flags.union(flag), at: path, sourceLocation: sourceLocation)
    }


    /// Removes the immutable flag, ignoring failures; an immutable item blocks the
    /// workspace cleanup.
    private func clearImmutableFlag(at path: FilePath) {
        let descriptor = path.withPlatformString { open($0, O_RDONLY | O_CLOEXEC) }
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var rawFlags: PlatformInteropTypes.PosixInodeFlags = 0
        guard ioctl(descriptor, FS_IOC_GETFLAGS, &rawFlags) == 0 else { return }
        var flags = LinuxInodeFlags(rawValue: rawFlags)
        flags.remove(.immutable)
        rawFlags = flags.rawValue
        _ = ioctl(descriptor, FS_IOC_SETFLAGS, &rawFlags)
    }


    @Test
    func `Preserves the noDump flag of a file`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try Support.requireInodeFlagSettable(.noDump, at: src)
        try insertFlag(.noDump, at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try Support.captureNativeInodeFlags(at: dst).contains(.noDump))

    }


    @Test
    func `Preserves the noDump flag of a directory`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents")
            ]
        )
        try Support.requireInodeFlagSettable(.noDump, at: src)
        try insertFlag(.noDump, at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try Support.captureNativeInodeFlags(at: dst).contains(.noDump))

    }


    // The flags of a directory in the tree are read relative to its parent, unlike those of the copy root. Only the
    // nested directory has the flag, so a copy that read the flags of its parent would leave it out.
    @Test
    func `Preserves the noDump flag of a nested directory`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": .directory([:])
            ]
        )
        // ext4 gives the noDump flag of a directory to the items made in it: the source has it if the workspace does.
        try #require(try !Support.captureNativeInodeFlags(at: src).contains(.noDump))
        let sub = src.appending("sub")
        try Support.requireInodeFlagSettable(.noDump, at: sub)
        try insertFlag(.noDump, at: sub)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try Support.captureNativeInodeFlags(at: dst.appending("sub")).contains(.noDump))

    }


    @Test
    func `Preserves the immutable flag`() throws {

        // Setting FS_IMMUTABLE_FL requires CAP_LINUX_IMMUTABLE, which even root inside
        // the test container usually lacks; the probe cancels in that case.
        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        let dst = workspace.path("dst.txt")
        defer {
            clearImmutableFlag(at: src)
            clearImmutableFlag(at: dst)
        }
        try Support.requireInodeFlagSettable(.immutable, at: src)
        try insertFlag(.immutable, at: src)

        try fileSystem.copyItem(at: src, to: dst)

        // Like BSD uchg, the flags are written last, after the rename.
        #expect(try Support.captureNativeInodeFlags(at: dst).contains(.immutable))

    }


    @Test
    func `Copies a symlink without flag or permission errors`() throws {

        // NOTE: Linux-specific pin — symlinks carry no inode flags, and Linux does not
        // support chmod on a symlink either; the copy skips both silently instead of
        // reporting per-item errors. The link's own times are asserted by
        // `Preserves a symlink's own times` in the Symlink-as-link group.
        let target = try workspace.makeFile(at: "target.txt", contents: "target contents")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let dst = workspace.path("dst-link")

        let report = fileSystem.copyItem(at: link, to: dst, errorStrategy: .collectAndReturn).makeItemErrorReport()

        #expect(report == nil)
        try Support.expectItemExistNoFollow(at: dst)

    }


    @Test
    func `Copies procfs contents without unsupported flag errors`() throws {

        // /proc/version has stable contents and is only read. All destination writes stay
        // in the workspace, and source access-time restoration is explicitly disabled.
        let src: FilePath = "/proc/version"
        try Support.requireProcfsFileReadable(at: src)
        let descriptor = src.withPlatformString { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW) }
        try #require(descriptor >= 0)
        defer { close(descriptor) }

        var flags: PlatformInteropTypes.PosixInodeFlags = 0
        let queryResult = ioctl(descriptor, FS_IOC_GETFLAGS, &flags)
        let queryError = errno
        try #require(queryResult == -1)
        try #require(queryError == ENOTTY)

        let contents = try Data(contentsOf: URL(filePath: src.string))
        try #require(!contents.isEmpty)
        let dst = workspace.path("version.txt")

        let result = fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(preserveSrcAccessTime: false),
            errorStrategy: .collectAndReturn
        )

        #expect(result.itemErrors == nil)
        #expect(result.operationCancelled == false)
        #expect(try Data(contentsOf: URL(filePath: dst.string)) == contents)

    }

}

#endif
