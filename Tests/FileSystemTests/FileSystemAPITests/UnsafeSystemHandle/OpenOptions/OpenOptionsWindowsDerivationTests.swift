#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib


private typealias Options = UnsafeSystemHandle.OpenOptions

private let genericRead = GENERIC_READ
private let fileAttributeNormal = DWORD(FILE_ATTRIBUTE_NORMAL)



extension UnsafeSystemHandleAPITests.OpenOptionsTests {

    @Suite("Windows derivation")
    struct WindowsDerivationTests {}

}



// MARK: - Access

extension UnsafeSystemHandleAPITests.OpenOptionsTests.WindowsDerivationTests {

    // The presets ask for generic rights, which the system maps to the file rights. `appendOnly` is
    // FILE_GENERIC_WRITE without FILE_WRITE_DATA, which makes Windows write at the end of the file.
    @Test(arguments: [
        (.readOnly, .genericRead),
        (.writeOnly, .genericWrite),
        (.readWrite, [.genericRead, .genericWrite]),
        (.appendOnly, [.appendData, .writeAttributes, .writeExtendedAttrs, .readControl, .synchronize]),
        (.minimal, []),
    ] as [(Options.PlatformAccess, WindowsAccessMask)])
    func `Access presets map to their Windows access`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess,
        expected: WindowsAccessMask
    ) {

        #expect(access.windows == expected)
        #expect(access.rawValue == expected.rawValue)

    }


    // NOTE: Only the value for the current platform is kept, so the POSIX access reads as 0 here.
    @Test
    func `An access for both platforms keeps only the Windows value`() {

        let access = Options.PlatformAccess(posix: .readWrite, windows: .genericAll)

        #expect(access.windows == .genericAll)
        #expect(access.rawValue == WindowsAccessMask.genericAll.rawValue)
        #expect(access.posix.rawValue == 0)

    }


    @Test
    func `Setting the Windows access changes the access`() {

        var access = Options.PlatformAccess.readOnly

        access.windows.insert(.writeData)

        #expect(access.windows == [.genericRead, .writeData])

    }


    @Test
    func `Setting the POSIX access has no effect`() {

        var access = Options.PlatformAccess.readOnly

        access.posix = .appendOnly

        #expect(access == .readOnly)

    }


    // NOTE: `PosixAccess` covers no bits on Windows, so every value, preset or not, is 0, and `append` stays false.
    @Test
    func `POSIX access is 0 and append has no effect`() {

        var access = Options.PosixAccess(rawValue: ~0)

        #expect(access.rawValue == 0)
        #expect(Options.PosixAccess.appendOnly.rawValue == 0)

        access.append = true

        #expect(!access.append)
        #expect(access.rawValue == 0)

    }


    // NOTE: The access is passed as given, whether it is built by `windows(_:)` or by `init(posix:windows:)`.
    @Test
    func `Desired access is the Windows access as given`() {

        let attributesOnly = Options(access: .windows(.writeAttributes))
        let readWithSecurity = Options(access: .init(posix: .readOnly, windows: [.genericRead, .writeDAC, .writeOwner]))

        #expect(attributesOnly.desiredAccess == DWORD(FILE_WRITE_ATTRIBUTES))
        #expect(readWithSecurity.desiredAccess == genericRead | DWORD(WRITE_DAC | WRITE_OWNER))

    }


    // Truncation doesn't change the access of the handle. `CreateFileW` itself needs GENERIC_WRITE for
    // TRUNCATE_EXISTING, so `open` doesn't pass that disposition for `never(truncate: true)`; the Open suites pin how
    // it truncates instead.
    @Test(
        arguments: [.readOnly, .appendOnly, .minimal] as [Options.PlatformAccess],
        [.never(truncate: true), .createIfMissing(truncate: true)] as [Options.Creation]
    )
    func `Truncation doesn't add GENERIC_WRITE to the desired access`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess,
        creation: UnsafeSystemHandle.OpenOptions.Creation
    ) {

        #expect(Options(access: access, creation: creation).desiredAccess == access.rawValue)

    }


    // The estimate stands in for the access that a `CreateFileW` open is granted when the DACL allows it: each generic
    // right is replaced by the file rights it maps to, and FILE_READ_ATTRIBUTES | SYNCHRONIZE, which `CreateFileW`
    // adds to every open, are added. Other rights, including MAXIMUM_ALLOWED, stay as they are.
    @Test(arguments: [
        (.readOnly, 0x120089),                                           // FILE_GENERIC_READ
        (.writeOnly, 0x120196),                                          // FILE_GENERIC_WRITE | FILE_READ_ATTRIBUTES
        (.readWrite, 0x12019F),                                          // FILE_GENERIC_READ | FILE_GENERIC_WRITE
        (.appendOnly, 0x120194),                                         // appendOnly | FILE_READ_ATTRIBUTES
        (.minimal, 0x100080),                                            // FILE_READ_ATTRIBUTES | SYNCHRONIZE
        (.windows(.genericAll), 0x1F01FF),                               // FILE_ALL_ACCESS
        (.windows(.writeAttributes), 0x100180),                          // kept, with the CreateFileW rights
        (.windows(.init(rawValue: DWORD(MAXIMUM_ALLOWED))), 0x2100080),  // kept, with the CreateFileW rights
    ] as [(Options.PlatformAccess, DWORD)])
    func `Estimated access replaces generic rights and adds the CreateFileW rights`(
        access: UnsafeSystemHandle.OpenOptions.PlatformAccess,
        expected: DWORD
    ) {

        #expect(Options(access: access).estimatedMappedWindowsAccess.rawValue == expected)

    }


    // `CreateFileW` also adds DELETE for FILE_FLAG_DELETE_ON_CLOSE.
    @Test
    func `Estimated access adds DELETE for delete-on-close`() {

        let options = Options(access: .appendOnly, flags: .windows.deleteOnClose)

        #expect(options.estimatedMappedWindowsAccess.rawValue == 0x130194)

    }

}



// MARK: - Creation

extension UnsafeSystemHandleAPITests.OpenOptionsTests.WindowsDerivationTests {

    // NOTE: This is the plain Win32 mapping. `open` replaces TRUNCATE_EXISTING with OPEN_EXISTING and truncates
    // through the handle.
    @Test(arguments: [
        (.never(), DWORD(OPEN_EXISTING)),
        (.never(truncate: true), DWORD(TRUNCATE_EXISTING)),
        (.createIfMissing(), DWORD(OPEN_ALWAYS)),
        (.createIfMissing(truncate: true), DWORD(CREATE_ALWAYS)),
        (.assertMissing, DWORD(CREATE_NEW)),
    ] as [(Options.Creation, DWORD)])
    func `Disposition derives from the creation`(
        creation: UnsafeSystemHandle.OpenOptions.Creation,
        expected: DWORD
    ) {

        #expect(Options(creation: creation).creationDisposition == expected)

    }

}



// MARK: - Flags

extension UnsafeSystemHandleAPITests.OpenOptionsTests.WindowsDerivationTests {

    // Non-blocking is not a cross-platform flag: overlapped I/O is a Windows member of its own, as O_NONBLOCK is a
    // POSIX one.
    @Test(arguments: [
        (.symlinkItself, DWORD(FILE_FLAG_OPEN_REPARSE_POINT)),
        (.windows.openReparsePoint, DWORD(FILE_FLAG_OPEN_REPARSE_POINT)),
        (.windows.overlappedIO, DWORD(FILE_FLAG_OVERLAPPED)),
        (.windows.backupSemantics, DWORD(FILE_FLAG_BACKUP_SEMANTICS)),
        (.windows.deleteOnClose, DWORD(FILE_FLAG_DELETE_ON_CLOSE)),
        (.windows.attributeReadOnly, DWORD(FILE_ATTRIBUTE_READONLY)),
        (.windows.attributeHidden, DWORD(FILE_ATTRIBUTE_HIDDEN)),
        (.windows.attributeSystem, DWORD(FILE_ATTRIBUTE_SYSTEM)),
        (.windows.attributeTemporary, DWORD(FILE_ATTRIBUTE_TEMPORARY)),
    ] as [(Options.PlatformOpenFlags, DWORD)])
    func `Windows flags and attributes wrap their native values`(
        flags: UnsafeSystemHandle.OpenOptions.PlatformOpenFlags,
        expected: DWORD
    ) {

        #expect(flags.rawValue == expected)

    }


    // Unlike on POSIX platforms, no other option covers any of these bits, so none is dropped.
    @Test
    func `Flags keep every bit`() {

        let allBits = ~0 as DWORD

        #expect(Options.PlatformOpenFlags(rawValue: allBits).rawValue == allBits)

    }


    @Test
    func `Flags from native flags and attributes keep every bit`() {

        #expect(Options.PlatformOpenFlags(.backupSemantics).rawValue == DWORD(FILE_FLAG_BACKUP_SEMANTICS))
        #expect(Options.PlatformOpenFlags(.init(rawValue: ~0)).rawValue == ~0 as DWORD)

    }


    // NOTE: POSIX and Darwin members are 0 on Windows so that cross-platform code can write them without conditional
    // compilation. Being 0, they are contained in any set.
    @Test
    func `POSIX and Darwin flags are 0, so an empty set contains them`() {

        let flags = [
            .posix.noFollow, .posix.nonBlocking, .posix.noCtty, .posix.directory, .darwin.symlink,
        ] as Options.PlatformOpenFlags
        let none = [] as Options.PlatformOpenFlags

        #expect(flags.rawValue == 0)
        #expect(none.contains(.posix.directory))

    }


    // FILE_ATTRIBUTE_NORMAL is added only when the low 16 bits, which hold the attributes, are 0. In the argument of
    // CreateFileW 0x10000 belongs to the security quality of service (SECURITY_IDENTIFICATION), not to the attributes
    // (FILE_ATTRIBUTE_VIRTUAL).
    @Test(arguments: [
        ([], DWORD(FILE_ATTRIBUTE_NORMAL)),
        (
            [.symlinkItself, .windows.backupSemantics], 
            DWORD(FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS | FILE_ATTRIBUTE_NORMAL)
        ),
        (.init(rawValue: 0x1_0000), 0x1_0000 | DWORD(FILE_ATTRIBUTE_NORMAL)),
        (.windows.attributeHidden, DWORD(FILE_ATTRIBUTE_HIDDEN)),
        (
            [.windows.deleteOnClose, .windows.attributeTemporary], 
            DWORD(FILE_FLAG_DELETE_ON_CLOSE | FILE_ATTRIBUTE_TEMPORARY)
        ),
        (.init(rawValue: DWORD(FILE_ATTRIBUTE_ENCRYPTED)), DWORD(FILE_ATTRIBUTE_ENCRYPTED)),
    ] as [(Options.PlatformOpenFlags, DWORD)])
    func `Flags and attributes add FILE_ATTRIBUTE_NORMAL only to flags without an attribute`(
        flags: UnsafeSystemHandle.OpenOptions.PlatformOpenFlags,
        expected: DWORD
    ) {

        #expect(Options(flags: flags).flagsAndAttributes == expected)

    }

}



// MARK: - Other arguments

extension UnsafeSystemHandleAPITests.OpenOptionsTests.WindowsDerivationTests {

    @Test
    func `Default options derive a read open of an existing item without flags`() {

        let options = Options()

        #expect(options.desiredAccess == genericRead)
        #expect(options.creationDisposition == DWORD(OPEN_EXISTING))
        #expect(options.flagsAndAttributes == fileAttributeNormal)

    }


    @Test
    func `Share mode defaults to read write delete`() {

        let expected = DWORD(FILE_SHARE_READ) | DWORD(FILE_SHARE_WRITE) | DWORD(FILE_SHARE_DELETE)

        #expect(Options().windowsShareMode.rawValue == expected)

    }


    @Test(arguments: [false, true])
    func `Security attributes have no descriptor, and closeOnExec controls inheritance`(closeOnExec: Bool) {

        let attributes = Options(closeOnExec: closeOnExec).securityAttributes

        #expect(attributes.lpSecurityDescriptor == nil)
        #expect(attributes.bInheritHandle.boolValue == !closeOnExec)

    }

}

#endif
