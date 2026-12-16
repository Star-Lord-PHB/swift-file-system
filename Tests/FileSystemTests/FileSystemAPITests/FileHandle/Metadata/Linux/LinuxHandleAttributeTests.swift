#if os(Linux) || os(Android)

import Testing
import SwiftFileSystem



extension FileHandleAPITests.MetadataTests {

    @Suite("Linux attributes")
    struct LinuxAttributeTests {

        typealias Support = FileHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileHandleAPITests.MetadataTests.LinuxAttributeTests {

    @Test
    func `Attribute query matches statx`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: path)
        let preparedFlags = try Support.captureNativeInodeFlags(at: path).union(.noDump)
        try Support.setNativeInodeFlags(preparedFlags, at: path)
        let handle = try ReadFileHandle(forFileAt: path)

        let actual = try handle.attributes()
        let expected = try Support.ItemMetadata.captureAttributes(at: path).values

        #expect(actual == expected)
        #expect(actual.contains(.linux(.noDump)))

        try handle.close()

    }


    @Test
    func `Sets noDump attribute`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: path)
        let handle = try ReadFileHandle(forFileAt: path)

        try handle.setAttributes(.linux(.noDump))

        try handle.close()

        #expect(try Support.ItemMetadata.captureAttributes(at: path).values.contains(.linux(.noDump)))

    }


    @Test
    func `Clearing noDump preserves other attributes`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireAttributeQueryAvailable(for: .linux(.noDump), at: path)
        let flagsBeforeSet = try Support.captureNativeInodeFlags(at: path)
        try Support.setNativeInodeFlags(flagsBeforeSet.union(.noDump), at: path)
        var requestedAttributes = try Support.ItemMetadata.captureAttributes(at: path).values
        try #require(requestedAttributes.remove(.linux(.noDump)) != nil)
        let handle = try ReadFileHandle(forFileAt: path)

        try handle.setAttributes(requestedAttributes)

        try handle.close()

        #expect(try Support.ItemMetadata.captureAttributes(at: path).values == requestedAttributes)
        #expect(try Support.captureNativeInodeFlags(at: path) == flagsBeforeSet.subtracting(.noDump))

    }


    @Test
    func `Setting attributes keeps the inode flags that no attribute maps to`() throws {

        let path = try workspace.makeFile(at: "file")
        try Support.requireInodeFlagSettable([.noAtime, .noDump], at: path)
        let preparedFlags = try Support.captureNativeInodeFlags(at: path).union(.noAtime)
        try Support.setNativeInodeFlags(preparedFlags, at: path)
        let handle = try ReadFileHandle(forFileAt: path)

        try handle.setAttributes(.linux(.noDump))

        try handle.close()

        #expect(try Support.captureNativeInodeFlags(at: path) == preparedFlags.union(.noDump))

    }

}

#endif
