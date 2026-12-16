import PlatformCLib
import Testing
import SwiftFileSystem



extension FileInfoAPITests {

    @Suite("File kind")
    struct FileKindTests {}

}



extension FileInfoAPITests.FileKindTests {

    @Test(
        arguments: [
            (.regular, .directory),
            (.directory, .symlink),
            (.symlink, .regular),
            (.socket, .fifo),
            (.block, .character),
            (.character, .block),
            (.fifo, .socket),
            (.unknown, .regular)
        ] as [(FileKind.GeneralType, FileKind.GeneralType)]
    )
    func `File kind compares with and matches its general type`(_ type: FileKind.GeneralType, _ other: FileKind.GeneralType) {

        let kind = FileKind(type)

        #expect(kind.generalType == type)
        #expect(kind == type)
        #expect((kind != type) == false)
        #expect(kind != other)
        #expect((kind == other) == false)
        #expect(type ~= kind)
        #expect((other ~= kind) == false)

    }


    @Test
    func `Optional file kind compares with a general type`() {

        let kind = FileKind(.directory) as FileKind?
        let none = nil as FileKind?

        #expect(kind == .directory)
        #expect((kind != .directory) == false)
        #expect(kind != .unknown)
        #expect((kind == .unknown) == false)
        #expect(none != .unknown)
        #expect((none == .unknown) == false)

    }


    @Test
    func `Directory entry made from a general type has that type without details`() throws {

        let entry = try #require(DirectoryEntry(path: "link", type: .symlink))

        #expect(entry.type == FileKind(.symlink))
        #expect(entry.type.windowsReparseTag == nil)
        #expect(entry.type.isNameSurrogate)
        #expect(!entry.type.isJunction)
        #expect(!entry.type.isWindowsDirectorySymlink)

    }


    #if !canImport(WinSDK)
    @Test(
        arguments: [
            (mode_t(S_IFREG), .regular),
            (mode_t(S_IFDIR), .directory),
            (mode_t(S_IFLNK), .symlink),
            (mode_t(S_IFSOCK), .socket),
            (mode_t(S_IFBLK), .block),
            (mode_t(S_IFCHR), .character),
            (mode_t(S_IFIFO), .fifo)
        ] as [(mode_t, FileKind.GeneralType)]
    )
    func `POSIX modes map to file kinds`(_ mode: mode_t, _ expected: FileKind.GeneralType) {

        #expect(FileKind(mode: mode) == expected)

    }


    @Test
    func `POSIX mapping ignores permission bits`() {

        let mode = mode_t(S_IFREG) | mode_t(0o751)

        #expect(FileKind(mode: mode) == .regular)

    }


    @Test
    func `Unknown POSIX mode maps to unknown`() {

        #expect(FileKind(mode: 0) == .unknown)

    }
    #else
    @Test(
        arguments: [
            (.symlink, .symlink, .symlink),
            (.mountPoint, .unknown, .unknown),
            (.lxSymlink, .unknown, .unknown),
            (.init(rawValue: 0x2000_1234), .unknown, .unknown),
            (.afUnix, .socket, .socket),
            (.lxFifo, .fifo, .fifo),
            (.lxChr, .character, .character),
            (.lxBlk, .block, .block),
            (.appExecLink, .regular, .directory),
            (.init(rawValue: 0x9000_001A), .regular, .directory),
            (.init(rawValue: 0x1234), .regular, .directory),
            (.init(rawValue: 0), .unknown, .unknown)
        ] as [(WindowsReparseTag, FileKind.GeneralType, FileKind.GeneralType)]
    )
    func `Windows reparse tags map to file kinds that keep the tag`(
        _ tag: WindowsReparseTag,
        _ expectedWithoutDirectoryAttribute: FileKind.GeneralType,
        _ expectedWithDirectoryAttribute: FileKind.GeneralType
    ) {

        let reparsePoint = DWORD(FILE_ATTRIBUTE_REPARSE_POINT)
        let file = FileKind(windowsFileAttributes: reparsePoint, reparseTag: tag.rawValue)
        let directory = FileKind(
            windowsFileAttributes: reparsePoint | DWORD(FILE_ATTRIBUTE_DIRECTORY),
            reparseTag: tag.rawValue
        )

        #expect(file == expectedWithoutDirectoryAttribute)
        #expect(directory == expectedWithDirectoryAttribute)
        for kind in [file, directory] {
            #expect(kind.windowsReparseTag == tag)
            #expect(kind.isNameSurrogate == tag.isNameSurrogate)
            #expect(kind.isJunction == (tag == .mountPoint))
        }
        #expect(!file.isWindowsDirectorySymlink)
        #expect(directory.isWindowsDirectorySymlink == (tag == .symlink))

    }


    @Test
    func `Windows mapping ignores the tag without the reparse point attribute`() {

        let tag = WindowsReparseTag.symlink.rawValue

        let file = FileKind(windowsFileAttributes: DWORD(FILE_ATTRIBUTE_ARCHIVE), reparseTag: tag)
        let directory = FileKind(windowsFileAttributes: DWORD(FILE_ATTRIBUTE_DIRECTORY), reparseTag: tag)

        #expect(file == FileKind(.regular))
        #expect(directory == FileKind(.directory))

    }


    @Test
    func `Name surrogate tags are those with the surrogate bit`() {

        let surrogates = [.symlink, .mountPoint, .lxSymlink, .init(rawValue: 0x2000_1234)] as [WindowsReparseTag]
        let others = [
            .appExecLink, .afUnix, .lxFifo, .lxChr, .lxBlk, .init(rawValue: 0x1234), .init(rawValue: 0)
        ] as [WindowsReparseTag]

        #expect(surrogates.filter(\.isNameSurrogate) == surrogates)
        #expect(others.filter(\.isNameSurrogate) == [])

    }


    @Test
    func `File kinds of the same general type with different details are not equal`() {

        let reparsePoint = DWORD(FILE_ATTRIBUTE_REPARSE_POINT)
        let directoryAttribute = DWORD(FILE_ATTRIBUTE_DIRECTORY)
        let tag = WindowsReparseTag.symlink.rawValue
        let fileSymlink = FileKind(windowsFileAttributes: reparsePoint, reparseTag: tag)
        let directorySymlink = FileKind(windowsFileAttributes: reparsePoint | directoryAttribute, reparseTag: tag)

        #expect(fileSymlink.generalType == directorySymlink.generalType)
        #expect(fileSymlink != directorySymlink)
        #expect(fileSymlink != FileKind(.symlink))
        #expect(directorySymlink != FileKind(.symlink))
        #expect(Set([fileSymlink, directorySymlink, FileKind(.symlink)]).count == 3)

    }
    #endif

}
