#if os(Linux) || os(Android)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    @Suite("Linux attribute setting")
    struct LinuxSetAttributeTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.LinuxSetAttributeTests {

    @Test
    func `Sets file noDump attribute`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: path)

        try fileSystem.setAttributes(
            forItemAt: path,
            attributes: .linux(.noDump)
        )

        #expect(
            try Support.ItemMetadata.captureAttributes(at: path).values
                .contains(.linux(.noDump))
        )

    }


    @Test
    func `Sets dir noDump attribute`() throws {

        let path = try workspace.makeDirectory(at: "directory")
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: path)

        try fileSystem.setAttributes(
            forItemAt: path,
            attributes: .linux(.noDump)
        )

        #expect(
            try Support.ItemMetadata.captureAttributes(at: path).values
                .contains(.linux(.noDump))
        )

    }


    @Test
    func `Clearing noDump preserves other attributes`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: path)
        let flagsBeforeSet = try Support.captureNativeInodeFlags(at: path)
        try Support.setNativeInodeFlags(flagsBeforeSet.union(.noDump), at: path)
        var requestedAttributes = try Support.ItemMetadata.captureAttributes(
            at: path
        ).values
        try #require(requestedAttributes.remove(.linux(.noDump)) != nil)

        try fileSystem.setAttributes(
            forItemAt: path,
            attributes: requestedAttributes
        )

        #expect(
            try Support.ItemMetadata.captureAttributes(at: path).values
                == requestedAttributes
        )
        #expect(try Support.captureNativeInodeFlags(at: path) == flagsBeforeSet.subtracting(.noDump))

    }


    @Test
    func `Setting attributes keeps the inode flags that no attribute maps to`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireInodeFlagSettable([.noAtime, .noDump], at: path)
        let preparedFlags = try Support.captureNativeInodeFlags(at: path).union(.noAtime)
        try Support.setNativeInodeFlags(preparedFlags, at: path)

        try fileSystem.setAttributes(
            forItemAt: path,
            attributes: .linux(.noDump)
        )

        #expect(try Support.captureNativeInodeFlags(at: path) == preparedFlags.union(.noDump))

    }


    @Test
    func `Default attribute set follows symlink`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: target)

        try fileSystem.setAttributes(
            forItemAt: link,
            attributes: .linux(.noDump)
        )

        #expect(
            try Support.ItemMetadata.captureAttributes(at: target).values
                .contains(.linux(.noDump))
        )

    }


    @Test
    func `No-follow attribute set rejects symlink`() throws {

        let target = try workspace.makeFile(at: "target")
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)
        let targetAttributesBeforeSet = try Support.ItemMetadata.captureAttributes(
            at: target
        ).values

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setAttributes(
                forItemAt: link,
                attributes: .linux(.noDump),
                followSymlink: false
            )
        }

        #expect(error?.systemCode == .tooManyLevelSymbolicLinks)
        #expect(
            try Support.ItemMetadata.captureAttributes(at: target).values
                == targetAttributesBeforeSet
        )

    }


    @Test
    func `Default attribute set fails for dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setAttributes(
                forItemAt: link,
                attributes: .linux(.noDump)
            )
        }

        #expect(error?.kind == .notFound)

    }


    @Test
    func `No-follow attribute set rejects dangling symlink`() throws {

        let link = try workspace.makeSymlink(at: "link", pointingTo: "missing-target")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setAttributes(
                forItemAt: link,
                attributes: .linux(.noDump),
                followSymlink: false
            )
        }

        #expect(error?.systemCode == .tooManyLevelSymbolicLinks)

    }


    @Test
    func `Setting attributes for missing item fails`() throws {

        let path = workspace.path("missing")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setAttributes(
                forItemAt: path,
                attributes: .linux(.noDump)
            )
        }

        #expect(error?.kind == .notFound)

    }


    @Test(arguments: [
        (false, true, .unsupported),
        (false, false, .unsupported),
        (true, true, .unsupported),
        (true, false, .pathResolutionFailed),
    ] as [(Bool, Bool, PlatformErrorKind)])
    func `Attribute set on a FIFO or a link to it fails without opening the FIFO`(
        throughLink: Bool,
        followSymlink: Bool,
        expectedKind: PlatformErrorKind
    ) throws {

        let fifo = try workspace.makeFifo(at: "fifo")
        let path = try throughLink ? workspace.makeSymlink(at: "link", pointingTo: fifo) : fifo

        var error: PlatformError?
        let opened = try Support.opensFifo(at: fifo) {
            error = #expect(throws: PlatformError.self) {
                try fileSystem.setAttributes(forItemAt: path, attributes: .linux(.noDump), followSymlink: followSymlink)
            }
        }

        #expect(error?.kind == expectedKind)
        #expect(!opened)

    }


    @Test
    func `Attribute set on a socket reports unsupported`() throws {

        let path = try workspace.makeUnixSocket(at: "socket")

        let error = #expect(throws: PlatformError.self) {
            try fileSystem.setAttributes(forItemAt: path, attributes: .linux(.noDump))
        }

        #expect(error?.kind == .unsupported)

    }

}

#endif
