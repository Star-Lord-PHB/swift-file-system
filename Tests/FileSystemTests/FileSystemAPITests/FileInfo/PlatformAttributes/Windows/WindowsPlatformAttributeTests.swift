#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Suite("Windows")
    struct WindowsTests {}

}



extension FileInfoAPITests.PlatformFileAttributeTests.WindowsTests {

    @Test(
        arguments: [
            (.isReadOnly, DWORD(FILE_ATTRIBUTE_READONLY)),
            (.isHidden, DWORD(FILE_ATTRIBUTE_HIDDEN)),
            (.isSystem, DWORD(FILE_ATTRIBUTE_SYSTEM)),
            (.isDirectory, DWORD(FILE_ATTRIBUTE_DIRECTORY)),
            (.isArchive, DWORD(FILE_ATTRIBUTE_ARCHIVE)),
            (.isDevice, DWORD(FILE_ATTRIBUTE_DEVICE)),
            (.isNormal, DWORD(FILE_ATTRIBUTE_NORMAL)),
            (.isTemporary, DWORD(FILE_ATTRIBUTE_TEMPORARY)),
            (.isSparseFile, DWORD(FILE_ATTRIBUTE_SPARSE_FILE)),
            (.isReparsePoint, DWORD(FILE_ATTRIBUTE_REPARSE_POINT)),
            (.isCompressed, DWORD(FILE_ATTRIBUTE_COMPRESSED)),
            (.isOffline, DWORD(FILE_ATTRIBUTE_OFFLINE)),
            (.isNotContentIndexed, DWORD(FILE_ATTRIBUTE_NOT_CONTENT_INDEXED)),
            (.isEncrypted, DWORD(FILE_ATTRIBUTE_ENCRYPTED)),
            (.isIntegrityStream, DWORD(FILE_ATTRIBUTE_INTEGRITY_STREAM)),
            (.isVirtual, DWORD(FILE_ATTRIBUTE_VIRTUAL)),
            (.isNoScrubData, DWORD(FILE_ATTRIBUTE_NO_SCRUB_DATA)),
            (.isPinned, DWORD(FILE_ATTRIBUTE_PINNED)),
            (.isUnpinned, DWORD(FILE_ATTRIBUTE_UNPINNED)),
            (.recallOnOpen, DWORD(FILE_ATTRIBUTE_RECALL_ON_OPEN)),
            (.recallOnDataAccess, DWORD(FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS))
        ] as [(PlatformFileAttributes.Windows, PlatformInteropTypes.FileAttribute)]
    )
    func `Windows attributes map to native attributes`(
        _ attribute: PlatformFileAttributes.Windows,
        _ rawValue: PlatformInteropTypes.FileAttribute
    ) {

        #expect(attribute.unsafeRawValue == rawValue)
        #expect(PlatformFileAttributes.windows(attribute).rawValue == rawValue)

    }


    @Test
    func `All contains every Windows attribute`() {

        let expected: PlatformFileAttributes = .windows([
            .isReadOnly, .isHidden, .isSystem,
            .isDirectory, .isArchive, .isDevice,
            .isNormal, .isTemporary, .isSparseFile,
            .isReparsePoint, .isCompressed, .isOffline,
            .isNotContentIndexed, .isEncrypted,
            .isIntegrityStream, .isVirtual,
            .isNoScrubData, .isPinned, .isUnpinned,
            .recallOnOpen, .recallOnDataAccess
        ])

        #expect(PlatformFileAttributes.all == expected)

    }


    @Test
    func `isReadOnly accessor updates Windows attribute`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isReadOnly == false)

        attributes.isReadOnly = true

        #expect(attributes.contains(.windows(.isReadOnly)))
        #expect(attributes.isReadOnly == true)

        let readOnlyAttributes = attributes
        attributes.isReadOnly = nil

        #expect(attributes == readOnlyAttributes)

        attributes.isReadOnly = false

        #expect(!attributes.contains(.windows(.isReadOnly)))
        #expect(attributes.isReadOnly == false)

    }


    @Test
    func `isHidden accessor updates Windows attribute`() {

        var attributes: PlatformFileAttributes = .windows(.isReadOnly)

        #expect(attributes.isHidden == false)

        attributes.isHidden = true

        #expect(attributes == .windows([.isReadOnly, .isHidden]))
        #expect(attributes.isHidden == true)

        attributes.isHidden = nil

        #expect(attributes == .windows([.isReadOnly, .isHidden]))

        attributes.isHidden = false

        #expect(attributes == .windows(.isReadOnly))
        #expect(attributes.isHidden == false)

    }


    @Test
    func `isImmutable and isAppendOnly accessors return nil and ignore mutations on Windows`() {

        var attributes: PlatformFileAttributes = .windows(.isHidden)
        let original = attributes

        #expect(attributes.isImmutable == nil)
        #expect(attributes.isAppendOnly == nil)

        attributes.isImmutable = true
        attributes.isAppendOnly = true
        #expect(attributes == original)

        attributes.isImmutable = false
        attributes.isAppendOnly = false
        #expect(attributes == original)

        attributes.isImmutable = nil
        attributes.isAppendOnly = nil
        #expect(attributes == original)

    }


    @Test
    func `isCompressed and isEncrypted accessors reflect Windows attributes`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isCompressed == false)
        #expect(attributes.isEncrypted == false)

        attributes.insert(.windows(.isCompressed))
        attributes.insert(.windows(.isEncrypted))

        #expect(attributes.isCompressed == true)
        #expect(attributes.isEncrypted == true)

    }
}

#endif
