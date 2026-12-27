#if canImport(Darwin)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Darwin extended attributes")
    struct DarwinExtendedAttributeCopyTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: Common regular-file and directory extended attribute copy cases live in
// `ExtendedAttributeCopyTests`; POSIX empty-value and read-only file cases live in
// `POSIXExtendedAttributeCopyTests`. This suite covers Darwin-specific symlink xattrs and
// chunked `com.apple.ResourceFork` copying.
extension FileSystemAPITests.CopyTests.DarwinExtendedAttributeCopyTests {

    private static let attributeNames = ["com.example.link", "com.example.other", "com.example.old"]


    private func setExtendedAttribute(
        _ name: String,
        to value: String,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let bytes = Array(value.utf8)
        let result = path.withPlatformString { path in
            bytes.withUnsafeBytes { setxattr(path, name, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        }
        try #require(result == 0, sourceLocation: sourceLocation)
    }


    private func extendedAttributes(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: String] {
        var attributes = [String: String]()
        for name in Self.attributeNames {
            let (size, error) = path.withPlatformString { (getxattr($0, name, nil, 0, 0, XATTR_NOFOLLOW), errno) }
            guard size >= 0 else {
                try #require(error == ENOATTR, sourceLocation: sourceLocation)
                continue
            }
            var value = [UInt8](repeating: 0, count: size)
            let read = path.withPlatformString { getxattr($0, name, &value, size, 0, XATTR_NOFOLLOW) }
            try #require(read == size, sourceLocation: sourceLocation)
            attributes[name] = String(decoding: value, as: UTF8.self)
        }
        return attributes
    }


    private func makeSymlinkSource(sourceLocation: SourceLocation = #_sourceLocation) throws -> FilePath {
        let target = try workspace.makeFile(
            at: "target",
            contents: "target contents",
            sourceLocation: sourceLocation
        )
        try setExtendedAttribute("com.example.other", to: "target value", at: target, sourceLocation: sourceLocation)
        let src = try workspace.makeSymlink(at: "src", pointingTo: target, sourceLocation: sourceLocation)
        try setExtendedAttribute("com.example.link", to: "link value", at: src, sourceLocation: sourceLocation)
        return src
    }


    @Test
    func `Copies a symlink's own extended attributes without touching its target`() throws {

        let src = try makeSymlinkSource()
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        // A link copy that read through the source link would have the target's `com.example.other` instead.
        #expect(try extendedAttributes(at: dst) == ["com.example.link": "link value"])
        #expect(try extendedAttributes(at: workspace.path("target")) == ["com.example.other": "target value"])

    }


    @Test
    func `Copies extended attributes of a nested symlink in a tree`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        let link = try workspace.makeSymlink(at: "src/sub/link", pointingTo: "inner.txt")
        try setExtendedAttribute("com.example.other", to: "inner value", at: src.appending("sub/inner.txt"))
        try setExtendedAttribute("com.example.link", to: "nested link value", at: link)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try extendedAttributes(at: dst.appending("sub/link")) == ["com.example.link": "nested link value"])
        #expect(try extendedAttributes(at: dst.appending("sub/inner.txt")) == ["com.example.other": "inner value"])

    }


    @Test
    func `Does not copy symlink extended attributes when they are not selected`() throws {

        let src = try makeSymlinkSource()
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default.subtracting(.extendedAttributes))
        )

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try extendedAttributes(at: dst) == [:])

    }


    @Test
    func `Copies symlink extended attributes when they are the only metadata selected`() throws {

        let src = try makeSymlinkSource()
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.extendedAttributes])
        )

        #expect(try extendedAttributes(at: dst) == ["com.example.link": "link value"])

    }


    @Test
    func `Overwriting an existing symlink leaves only the source's extended attributes`() throws {

        let src = try makeSymlinkSource()
        let existingTarget = try workspace.makeFile(at: "existing-target", contents: "old")
        let dst = try workspace.makeSymlink(at: "dst", pointingTo: existingTarget)
        try setExtendedAttribute("com.example.old", to: "old link", at: dst)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try extendedAttributes(at: dst) == ["com.example.link": "link value"])
        #expect(try extendedAttributes(at: existingTarget) == [:])

    }


    @Test
    func `Copies a large ResourceFork across chunks`() throws {

        let src = try workspace.makeFile(at: "src.bin", contents: "data")
        let forkSize = 1_500_000
        let payload = [UInt8]((0 ..< forkSize).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        let writeResult = src.withPlatformString { path in
            payload.withUnsafeBytes {
                setxattr(path, XATTR_RESOURCEFORK_NAME, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
            }
        }
        try #require(writeResult == 0)
        try setExtendedAttribute("com.example.link", to: "alongside fork", at: src)
        let dst = workspace.path("dst.bin")

        try fileSystem.copyItem(at: src, to: dst)

        let readSize = dst.withPlatformString { getxattr($0, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW) }
        try #require(readSize == forkSize)
        var readBack = [UInt8](repeating: 0, count: readSize)
        let actualRead = dst.withPlatformString {
            getxattr($0, XATTR_RESOURCEFORK_NAME, &readBack, readSize, 0, XATTR_NOFOLLOW)
        }
        try #require(actualRead == forkSize)
        #expect(readBack == payload)
        #expect(try extendedAttributes(at: dst) == ["com.example.link": "alongside fork"])

    }

}

#endif
