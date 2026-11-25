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
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



// NOTE: Extended attributes are not part of `ItemSnapshot`. The tests write the source's extended
// attributes natively before taking snapshots, spell the expected ones out, and read the copy's
// back after comparing the copy with `expectTree`. Only the names the tests set are read: the
// system adds attributes of its own, such as `com.apple.provenance` on every item a test makes.
extension FileSystemAPITests.CopyTests.DarwinExtendedAttributeCopyTests {

    /// The kinds of items that carry extended attributes of their own.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
        case symlink
    }


    /// The names of every extended attribute the tests set.
    private static let attributeNames = ["com.example.root", "com.example.sub", "com.example.other"]


    /// Gives the item at `path` itself the extended attribute `name` with `value`.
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


    /// Creates `src` of the given kind, giving the item itself `com.example.root`. A directory holds
    /// `child.txt`, and a link points to `target`, which has `com.example.other` instead.
    private func makeSource(
        _ kind: ItemKind,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let src: FilePath
        switch kind {
            case .file:
                src = try workspace.makeFile(
                    at: "src",
                    contents: "contents",
                    sourceLocation: sourceLocation
                )
            case .directory:
                src = try workspace.makeFixture(
                    at: "src",
                    [
                        "child.txt": .file(contents: "child contents")
                    ],
                    sourceLocation: sourceLocation
                )
            case .symlink:
                let target = try workspace.makeFile(
                    at: "target",
                    contents: "target contents",
                    sourceLocation: sourceLocation
                )
                try setExtendedAttribute(
                    "com.example.other",
                    to: "target value",
                    at: target,
                    sourceLocation: sourceLocation
                )
                src = try workspace.makeSymlink(
                    at: "src",
                    pointingTo: target,
                    sourceLocation: sourceLocation
                )
        }
        try setExtendedAttribute(
            "com.example.root",
            to: "root value",
            at: src,
            sourceLocation: sourceLocation
        )
        return src
    }


    /// The extended attributes the item at `path` itself has among those the tests set.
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


    @Test(arguments: ItemKind.allCases)
    func `Copies the item's own extended attributes`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        // A link copy that read through the source link would have the target's `com.example.other`
        // instead.
        #expect(try extendedAttributes(at: dst) == ["com.example.root": "root value"])
        if kind == .symlink {
            // Written to the new link itself, never through it.
            #expect(
                try extendedAttributes(at: workspace.path("target"))
                    == ["com.example.other": "target value"]
            )
        }

    }


    // The extended attributes of a directory are written when it is committed, after its entries.
    @Test
    func `A copied directory gets the extended attributes of its source`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "file.txt": .file(contents: "contents")
                ]
            ]
        )
        try setExtendedAttribute("com.example.root", to: "root value", at: src)
        try setExtendedAttribute("com.example.sub", to: "sub value", at: src.appending("sub"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try extendedAttributes(at: dst) == ["com.example.root": "root value"])
        #expect(try extendedAttributes(at: dst.appending("sub")) == ["com.example.sub": "sub value"])

    }


    @Test(arguments: ItemKind.allCases)
    func `Does not copy extended attributes when they are not selected`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: .default.subtracting(.extendedAttributes))
        )

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try extendedAttributes(at: dst) == [:])

    }


    // The copy replaces the whole set of an existing directory with that of its source: those of the same name are
    // overwritten, and those the source does not have are removed.
    @Test
    func `A directory merged into an existing one gets exactly the extended attributes of its source`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "file.txt": .file(contents: "contents")
                ]
            ]
        )
        try setExtendedAttribute("com.example.root", to: "root value", at: src)
        try setExtendedAttribute("com.example.sub", to: "sub value", at: src.appending("sub"))
        let dst = try workspace.makeFixture(at: "dst", ["sub": [:]])
        try setExtendedAttribute("com.example.root", to: "existing root value", at: dst)
        try setExtendedAttribute("com.example.other", to: "existing value", at: dst)
        try setExtendedAttribute("com.example.sub", to: "existing sub value", at: dst.appending("sub"))
        try setExtendedAttribute("com.example.other", to: "existing value", at: dst.appending("sub"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies([
            "": CopyTests.overwrittenExistingDirPolicy,
            "sub": CopyTests.overwrittenExistingDirPolicy,
        ])
        try Support.expectTree(at: dst, matches: expectation)
        #expect(try extendedAttributes(at: dst) == ["com.example.root": "root value"])
        #expect(try extendedAttributes(at: dst.appending("sub")) == ["com.example.sub": "sub value"])

    }

}

#endif
