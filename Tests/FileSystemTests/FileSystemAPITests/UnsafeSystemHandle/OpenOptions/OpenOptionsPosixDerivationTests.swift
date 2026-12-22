#if !canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib


private typealias Options = UnsafeSystemHandle.OpenOptions



extension UnsafeSystemHandleAPITests.OpenOptionsTests {

    @Suite("POSIX derivation")
    struct PosixDerivationTests {}

}



// MARK: - Access

extension UnsafeSystemHandleAPITests.OpenOptionsTests.PosixDerivationTests {

    @Test(arguments: [
        (.readOnly, O_RDONLY),
        (.writeOnly, O_WRONLY),
        (.readWrite, O_RDWR),
        (.appendOnly, O_WRONLY | O_APPEND),
    ] as [(Options.PosixAccess, CInt)])
    func `POSIX access presets wrap their native flags`(
        access: UnsafeSystemHandle.OpenOptions.PosixAccess,
        expected: CInt
    ) {

        #expect(access.rawValue == expected)

    }


    // `.path` identifies the item without reading it: O_PATH where the platform has it, otherwise the closest thing,
    // a plain read-only open. `.executeOnly` is O_EXEC where the platform has it; Linux and Android have no O_EXEC
    // and use O_PATH, whose handle `fexecve` accepts.
    @Test
    func `Path and execute-only presets use the platform's flags`() {

        #if os(Linux) || os(Android) || os(FreeBSD)
        #expect(Options.PosixAccess.path.rawValue == O_PATH)
        #else
        #expect(Options.PosixAccess.path.rawValue == O_RDONLY)
        #endif

        #if canImport(Darwin) || os(FreeBSD)
        #expect(Options.PosixAccess.executeOnly.rawValue == O_EXEC)
        #elseif os(Linux) || os(Android)
        #expect(Options.PosixAccess.executeOnly.rawValue == O_PATH)
        #else
        #expect(Options.PosixAccess.executeOnly.rawValue == O_RDONLY)
        #endif

    }


    // `PosixAccess` covers the access mode, O_APPEND and the flag of `.path` / `.executeOnly`. The bits of the other
    // options are dropped, so they can't reach the open through the access.
    @Test
    func `POSIX access drops the flags of the other options`() {

        let others = O_CREAT | O_EXCL | O_TRUNC | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW | O_DIRECTORY

        #expect(Options.PosixAccess(rawValue: O_RDWR | O_APPEND | others).rawValue == O_RDWR | O_APPEND)
        #if os(Linux) || os(Android)
        #expect(Options.PosixAccess(rawValue: O_PATH | others).rawValue == O_PATH)
        #elseif canImport(Darwin)
        #expect(Options.PosixAccess(rawValue: O_EXEC | others).rawValue == O_EXEC)
        #endif

    }


    @Test
    func `append sets and clears O_APPEND and keeps the access mode`() {

        var access = Options.PosixAccess.readWrite

        #expect(!access.append)

        access.append = true

        #expect(access.append)
        #expect(access.rawValue == O_RDWR | O_APPEND)

        access.append = false

        #expect(!access.append)
        #expect(access.rawValue == O_RDWR)

    }


    @Test(arguments: [
        (.readOnly, false, O_RDONLY),
        (.writeOnly, true, O_WRONLY | O_APPEND),
        (.readWrite, true, O_RDWR | O_APPEND),
    ] as [(UnsafeSystemHandle.PosixAccessMode, Bool, CInt)])
    func `POSIX access from an access mode adds O_APPEND for append`(
        accessMode: UnsafeSystemHandle.PosixAccessMode,
        append: Bool,
        expected: CInt
    ) {

        #expect(Options.PosixAccess(accessMode, append: append).rawValue == expected)

    }


    @Test(arguments: [
        (.readOnly, .readOnly),
        (.writeOnly, .writeOnly),
        (.readWrite, .readWrite),
        (.appendOnly, .appendOnly),
        (.minimal, .path),
    ] as [(Options.PlatformAccess, Options.PosixAccess)])
    func `Access presets map to their POSIX access`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess,
        expected: UnsafeSystemHandle.OpenOptions.PosixAccess
    ) {

        #expect(access.posix == expected)
        #expect(access.rawValue == expected.rawValue)

    }


    @Test
    func `posix(_:) creates an access from a POSIX access`() {

        // NOTE: Read and append has no preset, so it is written as a raw POSIX access.
        let access = Options.PlatformAccess.posix(.init(rawValue: O_RDWR | O_APPEND))

        #expect(access.rawValue == O_RDWR | O_APPEND)

    }


    // NOTE: Only the value for the current platform is kept, so the Windows access holds no rights here.
    @Test
    func `An access for both platforms keeps only the POSIX value`() {

        let access = Options.PlatformAccess(posix: .readWrite, windows: .genericAll)

        #expect(access.posix == .readWrite)
        #expect(access.rawValue == O_RDWR)
        #expect(!access.windows.contains(.genericAll))
        #expect(!access.windows.contains(anyOf: .genericAll))

    }


    @Test
    func `Setting the POSIX access changes the access`() {

        var access = Options.PlatformAccess.readWrite

        access.posix.append = true

        #expect(access.rawValue == O_RDWR | O_APPEND)

    }


    @Test
    func `Setting the Windows access has no effect`() {

        var access = Options.PlatformAccess.readWrite

        access.windows = .genericAll

        #expect(access == .readWrite)
        #expect(!access.windows.contains(.genericAll))

    }

}



// MARK: - Creation

extension UnsafeSystemHandleAPITests.OpenOptionsTests.PosixDerivationTests {

    @Test(arguments: [
        (.never(), 0),
        (.never(truncate: true), O_TRUNC),
        (.createIfMissing(), O_CREAT),
        (.createIfMissing(truncate: true), O_CREAT | O_TRUNC),
        (.assertMissing, O_CREAT | O_EXCL),
    ] as [(Options.Creation, CInt)])
    func `Creation maps to the creation flags`(
        creation: UnsafeSystemHandle.OpenOptions.Creation,
        expected: CInt
    ) {

        #expect(creation.posixOpenFlags.rawValue == expected)

    }

}



// MARK: - Flags

extension UnsafeSystemHandleAPITests.OpenOptionsTests.PosixDerivationTests {

    // Non-blocking is not a cross-platform flag: O_NONBLOCK and FILE_FLAG_OVERLAPPED are different concepts, so
    // callers request each through the members of its own platform.
    @Test(arguments: [
        (.posix.noFollow, O_NOFOLLOW),
        (.posix.nonBlocking, O_NONBLOCK),
        (.posix.noCtty, O_NOCTTY),
        (.posix.directory, O_DIRECTORY),
    ] as [(Options.PlatformOpenFlags, CInt)])
    func `POSIX flags wrap their native flags`(
        flags: UnsafeSystemHandle.OpenOptions.PlatformOpenFlags,
        expected: CInt
    ) {

        #expect(flags.rawValue == expected)

    }


    // NOTE: On Darwin `symlinkItself` is O_SYMLINK, which opens the link itself with any access, while
    // `.posix.noFollow` stays O_NOFOLLOW, which fails on a link. On other POSIX platforms both are O_NOFOLLOW, which
    // opens the link itself only with O_PATH.
    @Test
    func `symlinkItself is O_SYMLINK on Darwin and O_NOFOLLOW elsewhere`() {

        #if canImport(Darwin)
        #expect(Options.PlatformOpenFlags.symlinkItself.rawValue == O_SYMLINK)
        #else
        #expect(Options.PlatformOpenFlags.symlinkItself.rawValue == O_NOFOLLOW)
        #endif

    }


    @Test
    func `Darwin symlink flag is O_SYMLINK on Darwin and 0 elsewhere`() {

        #if canImport(Darwin)
        #expect(Options.PlatformOpenFlags.darwin.symlink.rawValue == O_SYMLINK)
        #else
        #expect(Options.PlatformOpenFlags.darwin.symlink.rawValue == 0)
        #endif

    }


    // Access, creation and closeOnExec each cover their own bits, so the same bits given as flags are dropped and
    // can't change those options.
    @Test
    func `Flags drop the bits that access, creation and closeOnExec cover`() {

        let others = O_NONBLOCK | O_NOCTTY | O_DIRECTORY | O_NOFOLLOW
        let covered = O_WRONLY | O_RDWR | O_APPEND | O_CREAT | O_EXCL | O_TRUNC | O_CLOEXEC

        #expect(Options.PlatformOpenFlags(rawValue: covered | others).rawValue == others)
        #if os(Linux) || os(Android)
        #expect(Options.PlatformOpenFlags(rawValue: O_PATH | others).rawValue == others)
        #elseif canImport(Darwin)
        #expect(Options.PlatformOpenFlags(rawValue: O_EXEC | others).rawValue == others)
        #endif

    }


    // Flags made from native flags drop the same bits as `init(rawValue:)`: those of the access mode, O_APPEND and
    // the creation.
    @Test
    func `Flags from native flags drop the bits that access and creation cover`() {

        let native = [
            .directory, .noFollow, .create, .exclusiveCreate, .truncate, .append,
        ] as UnsafeSystemHandle.PosixOpenFlags

        #expect(Options.PlatformOpenFlags(native).rawValue == O_DIRECTORY | O_NOFOLLOW)
        #expect(Options.PlatformOpenFlags(.create).rawValue == 0)

    }


    // NOTE: Windows members are 0 on POSIX platforms so that cross-platform code can write them without conditional
    // compilation. Being 0, they are contained in any set.
    @Test
    func `Windows flags and attributes are 0, so an empty set contains them`() {

        let flags = [
            .windows.backupSemantics, .windows.overlappedIO, .windows.openReparsePoint, .windows.deleteOnClose,
            .windows.attributeHidden,
        ] as Options.PlatformOpenFlags
        let none = [] as Options.PlatformOpenFlags

        #expect(flags.rawValue == 0)
        #expect(none.contains(.windows.deleteOnClose))

    }


    @Test(
        arguments: [
            [], .init(), .read, .write, .delete, [.read, .write, .delete],
            Options(windowsShareMode: [.read, .write, .delete]).windowsShareMode
        ] as [UnsafeSystemHandle.WindowsShareMode],
        [[], .read, .write, .delete, [.read, .write, .delete]] as [UnsafeSystemHandle.WindowsShareMode]
    )
    func `Windows share mode members hold no flags`(
        _ set: UnsafeSystemHandle.WindowsShareMode,
        _ queried: UnsafeSystemHandle.WindowsShareMode
    ) {

        #expect(!set.contains(queried))
        #expect(!set.contains(anyOf: queried))

    }


    // The share mode has no effect here, so options that differ only in their share mode are equal.
    @Test
    func `Windows share mode is ignored, so options that differ only in it are equal`() {

        let options = Options(windowsShareMode: [.read, .write, .delete])

        #expect(!options.windowsShareMode.contains(anyOf: [.read, .write, .delete]))
        #expect(options == Options(windowsShareMode: []))

    }


    @Test
    func `Setting the Windows share mode has no effect`() {

        var options = Options()

        options.windowsShareMode = .read

        #expect(options == Options())
        #expect(!options.windowsShareMode.contains(.read))
        #expect(!options.windowsShareMode.contains(anyOf: [.read, .write, .delete]))

    }

}



// MARK: - Open flags

extension UnsafeSystemHandleAPITests.OpenOptionsTests.PosixDerivationTests {

    @Test
    func `Default options open an existing item read-only with O_CLOEXEC`() {

        #expect(Options().openFlags == O_RDONLY | O_CLOEXEC)

    }


    @Test(arguments: [false, true])
    func `Open flags combine every option, with O_CLOEXEC for closeOnExec`(closeOnExec: Bool) {

        let options = Options(
            access: .appendOnly,
            creation: .createIfMissing(truncate: true),
            flags: [.posix.nonBlocking, .posix.noCtty],
            closeOnExec: closeOnExec
        )

        let closeOnExecFlag = closeOnExec ? O_CLOEXEC : 0

        #expect(options.openFlags == O_WRONLY | O_APPEND | O_CREAT | O_TRUNC | O_NONBLOCK | O_NOCTTY | closeOnExecFlag)

    }

}

#endif
