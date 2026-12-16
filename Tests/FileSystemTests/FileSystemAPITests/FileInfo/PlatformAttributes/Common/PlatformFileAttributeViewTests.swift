import Testing
import SwiftFileSystem



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Suite("Platform views")
    struct ViewTests {

        #if canImport(Darwin)
        private typealias NativeFlags = PlatformFileAttributes.Darwin
        private static let nativeViews = ["bsd", "darwin"]
        private static let flag1: NativeFlags = .noDump
        private static let flag2: NativeFlags = .isHidden
        #elseif os(FreeBSD)
        private typealias NativeFlags = PlatformFileAttributes.FreeBSD
        private static let nativeViews = ["bsd", "freebsd"]
        private static let flag1: NativeFlags = .noDump
        private static let flag2: NativeFlags = .isHidden
        #elseif os(OpenBSD)
        private typealias NativeFlags = PlatformFileAttributes.OpenBSD
        private static let nativeViews = ["bsd", "openbsd"]
        private static let flag1: NativeFlags = .noDump
        private static let flag2: NativeFlags = .isUserImmutable
        #elseif os(Linux) || os(Android)
        private typealias NativeFlags = PlatformFileAttributes.Linux
        private static let nativeViews = ["linux"]
        private static let flag1: NativeFlags = .noDump
        private static let flag2: NativeFlags = .isImmutable
        #elseif canImport(WinSDK)
        private typealias NativeFlags = PlatformFileAttributes.Windows
        private static let nativeViews = ["windows"]
        private static let flag1: NativeFlags = .isReadOnly
        private static let flag2: NativeFlags = .isHidden
        #endif

        /// The view that has all the attributes of the current platform.
        private static var nativeView: WritableKeyPath<PlatformFileAttributes, NativeFlags?> {
            #if canImport(Darwin)
            \.darwin
            #elseif os(FreeBSD)
            \.freebsd
            #elseif os(OpenBSD)
            \.openbsd
            #elseif os(Linux) || os(Android)
            \.linux
            #elseif canImport(WinSDK)
            \.windows
            #endif
        }


        private static func attributes(_ flags: NativeFlags) throws -> PlatformFileAttributes {
            .init(unsafeRawValue: try #require(flags.unsafeRawValue))
        }

    }

}



extension FileInfoAPITests.PlatformFileAttributeTests.ViewTests {

    @Test(arguments: [[], .all] as [PlatformFileAttributes])
    func `A view is nil except on its own platform`(_ attributes: PlatformFileAttributes) {

        let views = [
            ("bsd", attributes.bsd != nil),
            ("darwin", attributes.darwin != nil),
            ("freebsd", attributes.freebsd != nil),
            ("openbsd", attributes.openbsd != nil),
            ("linux", attributes.linux != nil),
            ("windows", attributes.windows != nil)
        ]

        #expect(views.filter { $0.1 }.map { $0.0 } == Self.nativeViews)

    }


    @Test
    func `The view of the current platform checks the attributes`() throws {

        let attributes = try Self.attributes(Self.flag1)
        let view = try #require(attributes[keyPath: Self.nativeView])

        #expect(view.contains(Self.flag1))
        #expect(!view.contains(Self.flag2))
        #expect(!view.contains([Self.flag1, Self.flag2]))
        #expect(view.contains(anyOf: [Self.flag1, Self.flag2]))
        #expect(!view.contains(anyOf: Self.flag2))

    }


    @Test
    func `Changing the view of the current platform keeps the other attributes`() throws {

        let others = try PlatformFileAttributes(unsafeRawValue: .max)
            .subtracting(Self.attributes([Self.flag1, Self.flag2]))
        var attributes = try others.union(Self.attributes(Self.flag1))

        attributes[keyPath: Self.nativeView]?.formUnion(Self.flag2)
        #expect(try attributes == others.union(Self.attributes([Self.flag1, Self.flag2])))

        attributes[keyPath: Self.nativeView]?.subtract(Self.flag1)
        #expect(try attributes == others.union(Self.attributes(Self.flag2)))

    }


    @Test
    func `Setting the view of the current platform replaces all the attributes`() throws {

        var attributes = PlatformFileAttributes(unsafeRawValue: .max)

        attributes[keyPath: Self.nativeView] = [Self.flag1]
        #expect(try attributes == Self.attributes(Self.flag1))

        attributes[keyPath: Self.nativeView] = []
        #expect(attributes == [])

    }


    @Test(arguments: [[], .all] as [PlatformFileAttributes])
    func `Setting a view to nil has no effect`(_ original: PlatformFileAttributes) {

        var attributes = original

        attributes.darwin = nil
        attributes.freebsd = nil
        attributes.openbsd = nil
        attributes.linux = nil
        attributes.windows = nil

        #expect(attributes == original)

    }


    @Test(arguments: [[], .all] as [PlatformFileAttributes])
    func `Changing the view of another platform has no effect`(_ original: PlatformFileAttributes) {

        var attributes = original

        func change<Flags: PlatformSpecificFlagsProtocol>(
            _ view: WritableKeyPath<PlatformFileAttributes, Flags?>,
            with flag: Flags
        ) {
            attributes[keyPath: view]?.formUnion(flag)
            #expect(attributes == original)
            attributes[keyPath: view]?.subtract(flag)
            #expect(attributes == original)
            attributes[keyPath: view] = flag
            #expect(attributes == original)
            attributes[keyPath: view] = []
            #expect(attributes == original)
        }

        #if !canImport(Darwin)
        change(\.darwin, with: .isHidden)
        #endif
        #if !os(FreeBSD)
        change(\.freebsd, with: .isHidden)
        #endif
        #if !os(OpenBSD)
        change(\.openbsd, with: .noDump)
        #endif
        #if !(os(Linux) || os(Android))
        change(\.linux, with: .isImmutable)
        #endif
        #if !canImport(WinSDK)
        change(\.windows, with: .isHidden)
        #endif

    }


    @Test
    func `The members of another platform have no flags`() {

        func expectNoFlags<Flags: PlatformSpecificFlagsProtocol>(
            in members: [Flags],
            sourceLocation: SourceLocation = #_sourceLocation
        ) {
            let sets = members + [[], .init(unsafeRawValue: 0), .init(unsafeRawValue: ~0)]
            for set in sets {
                #expect(set.unsafeRawValue == nil, sourceLocation: sourceLocation)
                for member in members {
                    #expect(!set.contains(member), sourceLocation: sourceLocation)
                    #expect(!set.contains(anyOf: member), sourceLocation: sourceLocation)
                }
            }
        }

        #if !(canImport(Darwin) || os(FreeBSD) || os(OpenBSD))
        expectNoFlags(in: [
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly
        ] as [PlatformFileAttributes.BSD])
        #endif

        #if !canImport(Darwin)
        expectNoFlags(in: [
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly,
            .isHidden, .isOpaque, .systemNoUnlink, .isCompressed, .isTracked, .isDataVault, .isRestricted,
            .isFirmLink, .isDataLess
        ] as [PlatformFileAttributes.Darwin])
        #endif

        #if !os(FreeBSD)
        expectNoFlags(in: [
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly,
            .isHidden, .isOpaque, .systemNoUnlink, .userNoUnlink, .isOffline, .isReadOnly, .isReparse, .isSparse,
            .isSystem, .isSnapshot
        ] as [PlatformFileAttributes.FreeBSD])
        #endif

        #if !os(OpenBSD)
        expectNoFlags(in: [
            .noDump, .isUserImmutable, .isUserAppendOnly, .isArchived, .isSystemImmutable, .isSystemAppendOnly
        ] as [PlatformFileAttributes.OpenBSD])
        #endif

        #if !(os(Linux) || os(Android))
        expectNoFlags(in: [
            .isCompressed, .isImmutable, .isAppendOnly, .noDump, .isEncrypted, .isAutoMount, .isMountRoot,
            .isVerityProtected, .isWriteAtomic, .isDAX
        ] as [PlatformFileAttributes.Linux])
        #endif

        #if !canImport(WinSDK)
        expectNoFlags(in: [
            .isReadOnly, .isHidden, .isSystem, .isDirectory, .isArchive, .isDevice, .isNormal, .isTemporary,
            .isSparseFile, .isReparsePoint, .isCompressed, .isOffline, .isNotContentIndexed, .isEncrypted,
            .isIntegrityStream, .isVirtual, .isNoScrubData, .isPinned, .isUnpinned, .recallOnOpen,
            .recallOnDataAccess
        ] as [PlatformFileAttributes.Windows])
        #endif

    }

}
