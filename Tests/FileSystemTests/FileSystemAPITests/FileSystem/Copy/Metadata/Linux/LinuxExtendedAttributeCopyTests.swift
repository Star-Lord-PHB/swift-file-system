#if os(Linux) || os(Android)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("Linux extended attributes")
    struct LinuxExtendedAttributeCopyTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.requireExtendedAttributesAvailable(at: workspace.root)
        }

    }

}



// NOTE: Common regular-file and directory extended attribute copy cases live in
// `ExtendedAttributeCopyTests`; POSIX empty-value and read-only file cases live in
// `POSIXExtendedAttributeCopyTests`. This suite covers Linux-specific namespace filtering,
// non-UTF-8 names, symlink tolerance, and the `/proc/self/fd` fallback for unreadable writable
// directories.
extension FileSystemAPITests.CopyTests.LinuxExtendedAttributeCopyTests {

    private func setRawExtendedAttribute(
        _ name: [UInt8],
        to value: [UInt8],
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var cName = name.map { CChar(bitPattern: $0) }
        cName.append(0)
        var placeholder = 0 as UInt8
        let result = path.withPlatformString { p in
            cName.withUnsafeBufferPointer { nPtr in
                value.withUnsafeBytes { vPtr in
                    withUnsafeBytes(of: &placeholder) { emptyPtr in
                        lsetxattr(p, nPtr.baseAddress!, vPtr.baseAddress ?? emptyPtr.baseAddress!, vPtr.count, 0)
                    }
                }
            }
        }
        try #require(result == 0, "lsetxattr failed with errno \(errno)", sourceLocation: sourceLocation)
    }


    private func setExtendedAttribute(
        _ name: String,
        to value: String,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try setRawExtendedAttribute(Array(name.utf8), to: Array(value.utf8), at: path, sourceLocation: sourceLocation)
    }


    private func userExtendedAttributes(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [[UInt8]: [UInt8]] {
        let listSize = path.withPlatformString { llistxattr($0, nil, 0) }
        try #require(listSize >= 0, "llistxattr size failed with errno \(errno)", sourceLocation: sourceLocation)
        guard listSize > 0 else { return [:] }

        var rawNames = [UInt8](repeating: 0, count: listSize)
        let bytesListed = path.withPlatformString { p in
            rawNames.withUnsafeMutableBytes { buf in
                llistxattr(p, buf.baseAddress!.assumingMemoryBound(to: CChar.self), buf.count)
            }
        }
        try #require(bytesListed == listSize, sourceLocation: sourceLocation)

        var result = [[UInt8]: [UInt8]]()
        let userPrefix = Array("user.".utf8)
        var start = 0
        for index in 0 ..< bytesListed {
            if rawNames[index] == 0 {
                let nameBytes = Array(rawNames[start ..< index])
                start = index + 1
                guard nameBytes.starts(with: userPrefix) else { continue }
                var cName = nameBytes.map { CChar(bitPattern: $0) }
                cName.append(0)
                let valueSize = path.withPlatformString { p in
                    cName.withUnsafeBufferPointer { nPtr in
                        lgetxattr(p, nPtr.baseAddress!, nil, 0)
                    }
                }
                try #require(valueSize >= 0, "lgetxattr size failed with errno \(errno)", sourceLocation: sourceLocation)
                var valueBytes = [UInt8](repeating: 0, count: valueSize)
                if valueSize > 0 {
                    let read = path.withPlatformString { p in
                        cName.withUnsafeBufferPointer { nPtr in
                            valueBytes.withUnsafeMutableBytes { vBuf in
                                lgetxattr(p, nPtr.baseAddress!, vBuf.baseAddress!, vBuf.count)
                            }
                        }
                    }
                    try #require(read == valueSize, sourceLocation: sourceLocation)
                }
                result[nameBytes] = valueBytes
            }
        }
        return result
    }


    private func userExtendedAttributesStrings(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: String] {
        let raw = try userExtendedAttributes(at: path, sourceLocation: sourceLocation)
        var result = [String: String]()
        for (k, v) in raw {
            result[String(decoding: k, as: UTF8.self)] = String(decoding: v, as: UTF8.self)
        }
        return result
    }


    @Test
    func `Copies non-UTF-8 user attribute names`() throws {

        let src = try workspace.makeFile(at: "src.bin", contents: "bytes")
        let nonUtf8Name = Array("user.".utf8) + [0xFF, 0xFE, 0x80]
        let binaryValue: [UInt8] = [0x00, 0x01, 0xFF, 0x7F]
        try setRawExtendedAttribute(nonUtf8Name, to: binaryValue, at: src)
        let dst = workspace.path("dst.bin")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try userExtendedAttributes(at: dst) == [nonUtf8Name: binaryValue])

    }


    @Test
    func `Does not copy non-user namespaces such as trusted`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setExtendedAttribute("user.keep", to: "user val", at: src)
        let trustedResult = src.withPlatformString { path in
            "trusted val".withCString { val in
                lsetxattr(path, "trusted.skip", val, 11, 0)
            }
        }
        guard trustedResult == 0 else {
            try Test.cancel("Setting trusted.* extended attributes requires CAP_SYS_ADMIN")
        }
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try userExtendedAttributesStrings(at: dst) == ["user.keep": "user val"])
        let trustedOnDst = dst.withPlatformString { lgetxattr($0, "trusted.skip", nil, 0) }
        #expect(trustedOnDst < 0 && errno == ENODATA)

    }


    @Test
    func `Copies a tree containing symlinks without extended attribute errors`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "sub": [
                    "inner.txt": .file(contents: "inner contents")
                ]
            ]
        )
        try workspace.makeSymlink(at: "src/sub/link", pointingTo: "inner.txt")
        try setExtendedAttribute("user.inner", to: "inner val", at: src.appending("sub/inner.txt"))
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try userExtendedAttributesStrings(at: dst.appending("sub/inner.txt")) == ["user.inner": "inner val"])

    }


    @Test
    func `Copies user extended attributes into an existing unreadable writable directory`() throws {

        let src = try workspace.makeFixture(
            at: "src",
            ["file.txt": .file(contents: "contents")]
        )
        try setExtendedAttribute("user.fromsrc", to: "src val", at: src)
        let dst = try workspace.makeDirectory(at: "dst")
        try setExtendedAttribute("user.existing", to: "dst val", at: dst)
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: dst.string)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.string) }

        try fileSystem.copyItem(
            at: src,
            to: dst,
            options: .init(existingTarget: .overwrite, metadataCopyOptions: [.extendedAttributes])
        )

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.string)
        #expect(
            try userExtendedAttributesStrings(at: dst)
                == ["user.fromsrc": "src val", "user.existing": "dst val"]
        )

    }

}

#endif
