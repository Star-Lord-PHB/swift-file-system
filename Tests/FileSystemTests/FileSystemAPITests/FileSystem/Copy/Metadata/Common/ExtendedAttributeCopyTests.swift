#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD) || canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Extended attributes")
    struct ExtendedAttributeCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.requireExtendedAttributesAvailable(at: workspace.root)
        }

    }

}



// NOTE: Extended attributes are not part of `ItemSnapshot`. The tests write and read them through
// native platform calls without going through the library under test, using uppercase ASCII short
// names mapped into each platform's user namespace (avoiding Darwin system attributes such as
// `com.apple.provenance` and matching NTFS uppercase normalization).
extension FileSystemAPITests.CopyTests.ExtendedAttributeCopyTests {

    /// Regular files and directories, which carry user extended attributes on every supported platform.
    enum ItemKind: String, CaseIterable {
        case file
        case directory
    }


    private static let sampleAttributes: [String: Data] = [
        "ALPHA": Data("first value".utf8),
        "BETA": Data([0, 1, 2, 3, 255]),
    ]


    private static func nativeAttributeName(for shortName: String) -> String {
        #if canImport(Darwin)
        "com.example.\(shortName)"
        #elseif os(Linux) || os(Android)
        "user.\(shortName)"
        #else
        shortName
        #endif
    }


    /// Writes `attributes` (keyed by uppercase ASCII short names) onto the item at `path` itself.
    private func writeExtendedAttributes(
        _ attributes: [String: Data],
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        guard !attributes.isEmpty else { return }
        #if canImport(WinSDK)
        try Support.writeWindowsExtendedAttributes(attributes, at: path, sourceLocation: sourceLocation)
        #else
        for (shortName, value) in attributes {
            let nativeName = Self.nativeAttributeName(for: shortName)
            var placeholder = 0 as UInt8
            let result = path.withPlatformString { pathPtr in
                value.withUnsafeBytes { valueBuf in
                    withUnsafeBytes(of: &placeholder) { emptyPtr in
                        #if canImport(Darwin)
                        setxattr(
                            pathPtr,
                            nativeName,
                            valueBuf.baseAddress ?? emptyPtr.baseAddress!,
                            valueBuf.count,
                            0,
                            XATTR_NOFOLLOW
                        )
                        #elseif os(Linux) || os(Android)
                        lsetxattr(
                            pathPtr,
                            nativeName,
                            valueBuf.baseAddress ?? emptyPtr.baseAddress!,
                            valueBuf.count,
                            0
                        )
                        #elseif os(FreeBSD)
                        Int32(
                            extattr_set_link(
                                pathPtr,
                                EXTATTR_NAMESPACE_USER,
                                nativeName,
                                valueBuf.baseAddress ?? emptyPtr.baseAddress!,
                                valueBuf.count
                            ) == valueBuf.count ? 0 : -1
                        )
                        #endif
                    }
                }
            }
            try #require(result == 0, "Failed to set xattr \(nativeName) (errno \(errno))", sourceLocation: sourceLocation)
        }
        #endif
    }


    /// Reads the subset of extended attributes named in `shortNames` from the item at `path` itself.
    private func captureExtendedAttributes(
        named shortNames: [String],
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: Data] {
        #if canImport(WinSDK)
        let all = try Support.captureWindowsExtendedAttributes(at: path, sourceLocation: sourceLocation)
        var filtered = [String: Data]()
        for shortName in shortNames {
            if let value = all[shortName] {
                filtered[shortName] = value
            }
        }
        return filtered
        #else
        var result = [String: Data]()
        for shortName in shortNames {
            let nativeName = Self.nativeAttributeName(for: shortName)
            let (size, err): (Int, Int32) = path.withPlatformString { pathPtr in
                #if canImport(Darwin)
                (getxattr(pathPtr, nativeName, nil, 0, 0, XATTR_NOFOLLOW), errno)
                #elseif os(Linux) || os(Android)
                (lgetxattr(pathPtr, nativeName, nil, 0), errno)
                #elseif os(FreeBSD)
                (extattr_get_link(pathPtr, EXTATTR_NAMESPACE_USER, nativeName, nil, 0), errno)
                #endif
            }
            guard size >= 0 else {
                #if canImport(Darwin) || os(FreeBSD)
                try #require(err == ENOATTR, "Unexpected errno \(err) reading \(nativeName)", sourceLocation: sourceLocation)
                #else
                try #require(err == ENODATA, "Unexpected errno \(err) reading \(nativeName)", sourceLocation: sourceLocation)
                #endif
                continue
            }
            var data = Data(count: size)
            if size > 0 {
                let bytesRead = data.withUnsafeMutableBytes { buf in
                    path.withPlatformString { pathPtr in
                        #if canImport(Darwin)
                        getxattr(pathPtr, nativeName, buf.baseAddress!, buf.count, 0, XATTR_NOFOLLOW)
                        #elseif os(Linux) || os(Android)
                        lgetxattr(pathPtr, nativeName, buf.baseAddress!, buf.count)
                        #elseif os(FreeBSD)
                        extattr_get_link(pathPtr, EXTATTR_NAMESPACE_USER, nativeName, buf.baseAddress!, buf.count)
                        #endif
                    }
                }
                try #require(bytesRead == size, sourceLocation: sourceLocation)
            }
            result[shortName] = data
        }
        return result
        #endif
    }


    private func makeSource(
        _ kind: ItemKind,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let src: FilePath
        switch kind {
            case .file:
                src = try workspace.makeFile(at: "src", contents: "contents", sourceLocation: sourceLocation)
            case .directory:
                src = try workspace.makeFixture(
                    at: "src",
                    ["child.txt": .file(contents: "child contents")],
                    sourceLocation: sourceLocation
                )
        }
        try writeExtendedAttributes(Self.sampleAttributes, at: src, sourceLocation: sourceLocation)
        return src
    }


    @Test(arguments: ItemKind.allCases)
    func `Copies the item's own extended attributes`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(
            try captureExtendedAttributes(named: ["ALPHA", "BETA"], at: dst) == Self.sampleAttributes
        )

    }


    @Test
    func `Copies the extended attributes of every file and directory in a tree`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "contents"),
                "plain.txt": .file(contents: "plain contents"),
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ],
            ]
        )
        let allNames = ["ALPHA", "BETA", "FILE", "SUB", "INNER"]
        let attributes: [FilePath: [String: Data]] = [
            "": Self.sampleAttributes,
            "file.txt": ["FILE": Data([7, 7])],
            "sub": ["SUB": Data([42])],
            "sub/inner.txt": ["INNER": Data("inner val".utf8)],
        ]
        for (relativePath, itemAttributes) in attributes {
            try writeExtendedAttributes(itemAttributes, at: src.pushing(relativePath))
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        for relativePath in [FilePath("")] + srcSnapshot.descendants.keys {
            #expect(
                try captureExtendedAttributes(named: allNames, at: dst.pushing(relativePath))
                    == attributes[relativePath, default: [:]],
                "\(relativePath)"
            )
        }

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

        #if canImport(WinSDK)
        // On Windows writing EAs marks the source directory with ARCHIVE, which the copy does not
        // receive when EAs are not copied.
        let policy = kind == .directory ? Support.ItemComparisonPolicy.copiedItem.excluding(.attributes) : .copiedItem
        try Support.expectTree(at: dst, matches: srcSnapshot, using: policy)
        #else
        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #endif
        #expect(try captureExtendedAttributes(named: ["ALPHA", "BETA"], at: dst) == [:])

    }


    @Test(arguments: ItemKind.allCases)
    func `Copies extended attributes when they are the only metadata selected`(kind: ItemKind) throws {

        let src = try makeSource(kind)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(metadataCopyOptions: [.extendedAttributes])
        )

        #expect(
            try captureExtendedAttributes(named: ["ALPHA", "BETA"], at: dst) == Self.sampleAttributes
        )

    }


    @Test
    func `Overwrite merge replaces same-name extended attributes and keeps the others`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "src file"),
                "sub": [
                    "inner.txt": .file(contents: "src inner")
                ],
            ]
        )
        let dst = try workspace.makeFixture(
            at: "dst",
            [
                "file.txt": .file(contents: "dst file"),
                "keep.txt": .file(contents: "dst keep"),
                "sub": [:],
            ]
        )
        let allNames = ["SHARED", "NEWONLY", "OLDONLY", "SUB", "SUBKEEP", "NEWFILE", "OLDFILE", "KEEP"]
        try writeExtendedAttributes(["SHARED": Data([1]), "NEWONLY": Data([2])], at: src)
        try writeExtendedAttributes(["SHARED": Data([9]), "OLDONLY": Data([3])], at: dst)
        try writeExtendedAttributes(["SUB": Data([10])], at: src.appending("sub"))
        try writeExtendedAttributes(["SUBKEEP": Data([11])], at: dst.appending("sub"))
        try writeExtendedAttributes(["NEWFILE": Data([4])], at: src.appending("file.txt"))
        try writeExtendedAttributes(["OLDFILE": Data([5])], at: dst.appending("file.txt"))
        try writeExtendedAttributes(["KEEP": Data([6])], at: dst.appending("keep.txt"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dstSnapshot = try Support.TreeSnapshot.capture(at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        try expectation.updatePolicies([
            "": CopyTests.overwrittenExistingDirPolicy,
            "sub": CopyTests.overwrittenExistingDirPolicy,
        ])
        try expectation.add(from: dstSnapshot, items: ["keep.txt": .unchanged])
        try Support.expectTree(at: dst, matches: expectation)
        #expect(
            try captureExtendedAttributes(named: allNames, at: dst)
                == ["SHARED": Data([1]), "NEWONLY": Data([2]), "OLDONLY": Data([3])]
        )
        #expect(
            try captureExtendedAttributes(named: allNames, at: dst.appending("sub"))
                == ["SUB": Data([10]), "SUBKEEP": Data([11])]
        )
        // A replaced file keeps only the source's extended attributes.
        #expect(
            try captureExtendedAttributes(named: allNames, at: dst.appending("file.txt"))
                == ["NEWFILE": Data([4])]
        )
        #expect(
            try captureExtendedAttributes(named: allNames, at: dst.appending("keep.txt"))
                == ["KEEP": Data([6])]
        )

    }


    @Test
    func `Skip leaves the extended attributes of an existing directory unchanged`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            ["file.txt": .file(contents: "src file")]
        )
        let dst = try workspace.makeDirectory(at: "dst")
        try writeExtendedAttributes(["SHARED": Data([1]), "NEWONLY": Data([2])], at: src)
        try writeExtendedAttributes(["SHARED": Data([9]), "OLDONLY": Data([3])], at: dst)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .skip))

        #expect(
            try captureExtendedAttributes(named: ["SHARED", "NEWONLY", "OLDONLY"], at: dst)
                == ["SHARED": Data([9]), "OLDONLY": Data([3])]
        )

    }


    @Test
    func `Overwriting an existing file leaves only the source's extended attributes`() throws {

        let src = try makeSource(.file)
        let dst = try workspace.makeFile(at: "dst", contents: "existing contents")
        try writeExtendedAttributes(["OLDONLY": Data([3])], at: dst)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)

        try fileSystem.copyItem(at: src, to: dst, options: .init(existingTarget: .overwrite))

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(
            try captureExtendedAttributes(named: ["ALPHA", "BETA", "OLDONLY"], at: dst)
                == Self.sampleAttributes
        )

    }

}

#endif
