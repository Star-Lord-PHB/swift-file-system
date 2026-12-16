#if os(Linux) || os(Android)

import CFileSystem
import PlatformCLib
import Testing
import SwiftFileSystem



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Suite("Linux")
    struct LinuxTests {}

}



extension FileInfoAPITests.PlatformFileAttributeTests.LinuxTests {

    @Test(
        arguments: [
            (.isCompressed, .init(STATX_ATTR_COMPRESSED)),
            (.isImmutable, .init(STATX_ATTR_IMMUTABLE)),
            (.isAppendOnly, .init(STATX_ATTR_APPEND)),
            (.noDump, .init(STATX_ATTR_NODUMP)),
            (.isEncrypted, .init(STATX_ATTR_ENCRYPTED)),
            (.isAutoMount, .init(STATX_ATTR_AUTOMOUNT)),
            (.isMountRoot, .init(STATX_ATTR_MOUNT_ROOT)),
            (.isVerityProtected, .init(STATX_ATTR_VERITY)),
            (.isWriteAtomic, .init(STATX_ATTR_WRITE_ATOMIC)),
            (.isDAX, .init(STATX_ATTR_DAX))
        ] as [(PlatformFileAttributes.Linux, PlatformInteropTypes.FileAttribute)]
    )
    func `Linux attributes map to statx attributes`(
        _ attribute: PlatformFileAttributes.Linux,
        _ rawValue: PlatformInteropTypes.FileAttribute
    ) {

        #expect(attribute.unsafeRawValue == rawValue)
        #expect(PlatformFileAttributes.linux(attribute).rawValue == rawValue)

    }


    @Test
    func `All contains every Linux attribute`() {

        let expected: PlatformFileAttributes = .linux([
            .isCompressed, .isImmutable, .isAppendOnly,
            .noDump, .isEncrypted, .isAutoMount,
            .isMountRoot, .isVerityProtected, .isWriteAtomic,
            .isDAX
        ])

        #expect(PlatformFileAttributes.all == expected)

    }


    @Test
    func `isImmutable accessor updates Linux attribute`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isImmutable == false)

        attributes.isImmutable = true

        #expect(attributes.contains(.linux(.isImmutable)))
        #expect(attributes.isImmutable == true)

        let immutableAttributes = attributes
        attributes.isImmutable = nil

        #expect(attributes == immutableAttributes)

        attributes.isImmutable = false

        #expect(!attributes.contains(.linux(.isImmutable)))
        #expect(attributes.isImmutable == false)

    }


    @Test
    func `isAppendOnly accessor updates Linux attribute`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isAppendOnly == false)

        attributes.isAppendOnly = true

        #expect(attributes.contains(.linux(.isAppendOnly)))
        #expect(attributes.isAppendOnly == true)

        let appendOnlyAttributes = attributes
        attributes.isAppendOnly = nil

        #expect(attributes == appendOnlyAttributes)

        attributes.isAppendOnly = false

        #expect(!attributes.contains(.linux(.isAppendOnly)))
        #expect(attributes.isAppendOnly == false)

    }


    @Test
    func `isReadOnly and isHidden accessors return nil and ignore mutations on Linux`() {

        var attributes: PlatformFileAttributes = .linux(.noDump)
        let original = attributes

        #expect(attributes.isReadOnly == nil)
        #expect(attributes.isHidden == nil)

        attributes.isReadOnly = true
        attributes.isHidden = true
        #expect(attributes == original)

        attributes.isReadOnly = false
        attributes.isHidden = false
        #expect(attributes == original)

        attributes.isReadOnly = nil
        attributes.isHidden = nil
        #expect(attributes == original)

    }


    @Test
    func `isCompressed and isEncrypted accessors reflect Linux attributes`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isCompressed == false)
        #expect(attributes.isEncrypted == false)

        attributes.insert(.linux(.isCompressed))
        attributes.insert(.linux(.isEncrypted))

        #expect(attributes.isCompressed == true)
        #expect(attributes.isEncrypted == true)

    }

}

#endif
