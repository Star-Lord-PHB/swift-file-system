#if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Suite("Darwin and BSD")
    struct DarwinBSDTests {}

}



extension FileInfoAPITests.PlatformFileAttributeTests.DarwinBSDTests {

    @Test(
        arguments: [
            (.noDump, .init(UF_NODUMP)),
            (.isUserImmutable, .init(UF_IMMUTABLE)),
            (.isUserAppendOnly, .init(UF_APPEND)),
            (.isArchived, .init(SF_ARCHIVED)),
            (.isSystemImmutable, .init(SF_IMMUTABLE)),
            (.isSystemAppendOnly, .init(SF_APPEND))
        ] as [(PlatformFileAttributes.BSD, PlatformInteropTypes.FileAttribute)]
    )
    func `BSD attributes map to native flags`(
        _ attribute: PlatformFileAttributes.BSD,
        _ rawValue: PlatformInteropTypes.FileAttribute
    ) {

        #expect(attribute.unsafeRawValue == rawValue)
        #expect(PlatformFileAttributes.bsd(attribute).rawValue == rawValue)

    }


    @Test
    func `All contains every native attribute`() {

        #if canImport(Darwin)
        let expected: PlatformFileAttributes = .darwin([
            .noDump, .isUserImmutable, .isUserAppendOnly,
            .isArchived, .isSystemImmutable, .isSystemAppendOnly,
            .isHidden, .isOpaque, .systemNoUnlink,
            .isCompressed, .isTracked, .isDataVault,
            .isRestricted, .isFirmLink, .isDataLess
        ])
        #elseif os(FreeBSD)
        let expected: PlatformFileAttributes = .freebsd([
            .noDump, .isUserImmutable, .isUserAppendOnly,
            .isArchived, .isSystemImmutable, .isSystemAppendOnly,
            .isHidden, .isOpaque, .systemNoUnlink,
            .userNoUnlink, .isOffline, .isReadOnly,
            .isReparse, .isSparse, .isSystem,
            .isSnapshot
        ])
        #elseif os(OpenBSD)
        let expected: PlatformFileAttributes = .openbsd([
            .noDump, .isUserImmutable, .isUserAppendOnly,
            .isArchived, .isSystemImmutable, .isSystemAppendOnly
        ])
        #endif

        #expect(PlatformFileAttributes.all == expected)

    }


    @Test(
        arguments: [
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly
        ] as [PlatformFileAttributes.BSD]
    )
    func `The bsd view checks the shared flags`(_ flag: PlatformFileAttributes.BSD) {

        let attributes = PlatformFileAttributes.bsd(flag)
        let others = PlatformFileAttributes(unsafeRawValue: .max).subtracting(attributes)

        #expect(attributes.bsd?.contains(flag) == true)
        #expect(others.bsd?.contains(flag) == false)

    }


    @Test
    func `The bsd view has the flags that BSD does not name`() {

        let attributes = PlatformFileAttributes(unsafeRawValue: .max)

        #expect(attributes.bsd?.unsafeRawValue == .max)

    }


    @Test
    func `isImmutable accessor handles BSD user and system flags`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isImmutable == false)

        attributes.isImmutable = true

        #expect(attributes.contains(.bsd(.isUserImmutable)))
        #expect(!attributes.contains(.bsd(.isSystemImmutable)))
        #expect(attributes.isImmutable == true)

        let userImmutableAttributes = attributes
        attributes.isImmutable = nil

        #expect(attributes == userImmutableAttributes)

        attributes.remove(.bsd(.isUserImmutable))
        attributes.insert(.bsd(.isSystemImmutable))

        #expect(attributes.isImmutable == true)

        attributes.isImmutable = false

        #expect(!attributes.contains(.bsd(.isUserImmutable)))
        #expect(!attributes.contains(.bsd(.isSystemImmutable)))
        #expect(attributes.isImmutable == false)

    }


    @Test
    func `isAppendOnly accessor handles BSD user and system flags`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isAppendOnly == false)

        attributes.isAppendOnly = true

        #expect(attributes.contains(.bsd(.isUserAppendOnly)))
        #expect(!attributes.contains(.bsd(.isSystemAppendOnly)))
        #expect(attributes.isAppendOnly == true)

        let userAppendOnlyAttributes = attributes
        attributes.isAppendOnly = nil

        #expect(attributes == userAppendOnlyAttributes)

        attributes.remove(.bsd(.isUserAppendOnly))
        attributes.insert(.bsd(.isSystemAppendOnly))

        #expect(attributes.isAppendOnly == true)

        attributes.isAppendOnly = false

        #expect(!attributes.contains(.bsd(.isUserAppendOnly)))
        #expect(!attributes.contains(.bsd(.isSystemAppendOnly)))
        #expect(attributes.isAppendOnly == false)

    }


    #if canImport(Darwin)

    @Test(
        arguments: [
            (.noDump, .init(UF_NODUMP)),
            (.isUserImmutable, .init(UF_IMMUTABLE)),
            (.isUserAppendOnly, .init(UF_APPEND)),
            (.isArchived, .init(SF_ARCHIVED)),
            (.isSystemImmutable, .init(SF_IMMUTABLE)),
            (.isSystemAppendOnly, .init(SF_APPEND)),
            (.isHidden, .init(UF_HIDDEN)),
            (.isOpaque, .init(UF_OPAQUE)),
            (.systemNoUnlink, .init(SF_NOUNLINK)),
            (.isCompressed, .init(UF_COMPRESSED)),
            (.isTracked, .init(UF_TRACKED)),
            (.isDataVault, .init(UF_DATAVAULT)),
            (.isRestricted, .init(SF_RESTRICTED)),
            (.isFirmLink, .init(SF_FIRMLINK)),
            (.isDataLess, .init(SF_DATALESS))
        ] as [(PlatformFileAttributes.Darwin, PlatformInteropTypes.FileAttribute)]
    )
    func `Darwin attributes map to native flags`(
        _ attribute: PlatformFileAttributes.Darwin,
        _ rawValue: PlatformInteropTypes.FileAttribute
    ) {

        #expect(attribute.unsafeRawValue == rawValue)
        #expect(PlatformFileAttributes.darwin(attribute).rawValue == rawValue)

    }


    @Test
    func `isReadOnly accessor returns nil and ignores mutations on Darwin`() {

        var attributes: PlatformFileAttributes = .darwin(.noDump)
        let original = attributes

        #expect(attributes.isReadOnly == nil)

        attributes.isReadOnly = true
        #expect(attributes == original)

        attributes.isReadOnly = false
        #expect(attributes == original)

        attributes.isReadOnly = nil
        #expect(attributes == original)

    }


    @Test
    func `isHidden accessor updates Darwin flag`() {

        var attributes: PlatformFileAttributes = .darwin(.noDump)

        #expect(attributes.isHidden == false)

        attributes.isHidden = true

        #expect(attributes == .darwin([.noDump, .isHidden]))
        #expect(attributes.isHidden == true)

        attributes.isHidden = nil

        #expect(attributes == .darwin([.noDump, .isHidden]))

        attributes.isHidden = false

        #expect(attributes == .darwin(.noDump))
        #expect(attributes.isHidden == false)

    }


    @Test
    func `isCompressed accessor reflects Darwin flag`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isCompressed == false)

        attributes.insert(.darwin(.isCompressed))

        #expect(attributes.isCompressed == true)

    }


    @Test
    func `isEncrypted accessor returns nil on Darwin`() {

        let attributes: PlatformFileAttributes = []

        #expect(attributes.isEncrypted == nil)

    }

    #elseif os(FreeBSD)

    @Test(
        arguments: [
            (.noDump, .init(UF_NODUMP)),
            (.isUserImmutable, .init(UF_IMMUTABLE)),
            (.isUserAppendOnly, .init(UF_APPEND)),
            (.isArchived, .init(SF_ARCHIVED)),
            (.isSystemImmutable, .init(SF_IMMUTABLE)),
            (.isSystemAppendOnly, .init(SF_APPEND)),
            (.isHidden, .init(UF_HIDDEN)),
            (.isOpaque, .init(UF_OPAQUE)),
            (.systemNoUnlink, .init(SF_NOUNLINK)),
            (.userNoUnlink, .init(UF_NOUNLINK)),
            (.isOffline, .init(UF_OFFLINE)),
            (.isReadOnly, .init(UF_READONLY)),
            (.isReparse, .init(UF_REPARSE)),
            (.isSparse, .init(UF_SPARSE)),
            (.isSystem, .init(UF_SYSTEM)),
            (.isSnapshot, .init(SF_SNAPSHOT))
        ] as [(PlatformFileAttributes.FreeBSD, PlatformInteropTypes.FileAttribute)]
    )
    func `FreeBSD attributes map to native flags`(
        _ attribute: PlatformFileAttributes.FreeBSD,
        _ rawValue: PlatformInteropTypes.FileAttribute
    ) {

        #expect(attribute.unsafeRawValue == rawValue)
        #expect(PlatformFileAttributes.freebsd(attribute).rawValue == rawValue)

    }


    @Test
    func `isReadOnly accessor updates FreeBSD flag`() {

        var attributes: PlatformFileAttributes = []

        #expect(attributes.isReadOnly == false)

        attributes.isReadOnly = true

        #expect(attributes.contains(.freebsd(.isReadOnly)))
        #expect(attributes.isReadOnly == true)

        let readOnlyAttributes = attributes
        attributes.isReadOnly = nil
        #expect(attributes == readOnlyAttributes)

        attributes.isReadOnly = false

        #expect(!attributes.contains(.freebsd(.isReadOnly)))
        #expect(attributes.isReadOnly == false)

    }


    @Test
    func `isHidden accessor updates FreeBSD flag`() {

        var attributes: PlatformFileAttributes = .freebsd(.noDump)

        #expect(attributes.isHidden == false)

        attributes.isHidden = true

        #expect(attributes == .freebsd([.noDump, .isHidden]))
        #expect(attributes.isHidden == true)

        attributes.isHidden = nil

        #expect(attributes == .freebsd([.noDump, .isHidden]))

        attributes.isHidden = false

        #expect(attributes == .freebsd(.noDump))
        #expect(attributes.isHidden == false)

    }


    @Test
    func `isCompressed and isEncrypted accessors return nil on FreeBSD`() {

        let attributes: PlatformFileAttributes = []

        #expect(attributes.isCompressed == nil)
        #expect(attributes.isEncrypted == nil)

    }

    #elseif os(OpenBSD)

    @Test(
        arguments: [
            (.noDump, .init(UF_NODUMP)),
            (.isUserImmutable, .init(UF_IMMUTABLE)),
            (.isUserAppendOnly, .init(UF_APPEND)),
            (.isArchived, .init(SF_ARCHIVED)),
            (.isSystemImmutable, .init(SF_IMMUTABLE)),
            (.isSystemAppendOnly, .init(SF_APPEND))
        ] as [(PlatformFileAttributes.OpenBSD, PlatformInteropTypes.FileAttribute)]
    )
    func `OpenBSD attributes map to native flags`(
        _ attribute: PlatformFileAttributes.OpenBSD,
        _ rawValue: PlatformInteropTypes.FileAttribute
    ) {

        #expect(attribute.unsafeRawValue == rawValue)
        #expect(PlatformFileAttributes.openbsd(attribute).rawValue == rawValue)

    }


    @Test
    func `isReadOnly and isHidden accessors return nil and ignore mutations on OpenBSD`() {

        var attributes: PlatformFileAttributes = .openbsd(.noDump)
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
    func `isCompressed and isEncrypted accessors return nil on OpenBSD`() {

        let attributes: PlatformFileAttributes = []

        #expect(attributes.isCompressed == nil)
        #expect(attributes.isEncrypted == nil)

    }

    #endif

}

#endif
