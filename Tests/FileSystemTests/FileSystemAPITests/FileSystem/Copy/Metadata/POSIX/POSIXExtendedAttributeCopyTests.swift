#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    @Suite("POSIX extended attributes")
    struct POSIXExtendedAttributeCopyTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
            try Support.requireExtendedAttributesAvailable(at: workspace.root)
        }

    }

}



extension FileSystemAPITests.CopyTests.POSIXExtendedAttributeCopyTests {

    private static var sampleAttributeName: String {
        #if canImport(Darwin)
        "com.example.posix"
        #elseif os(Linux) || os(Android)
        "user.posix"
        #else
        "posix"
        #endif
    }


    private func setExtendedAttribute(
        _ name: String,
        to value: Data,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var placeholder = 0 as UInt8
        let result = path.withPlatformString { pathPtr in
            value.withUnsafeBytes { valueBuf in
                withUnsafeBytes(of: &placeholder) { emptyPtr in
                    #if canImport(Darwin)
                    setxattr(
                        pathPtr,
                        name,
                        valueBuf.baseAddress ?? emptyPtr.baseAddress!,
                        valueBuf.count,
                        0,
                        XATTR_NOFOLLOW
                    )
                    #elseif os(Linux) || os(Android)
                    lsetxattr(
                        pathPtr,
                        name,
                        valueBuf.baseAddress ?? emptyPtr.baseAddress!,
                        valueBuf.count,
                        0
                    )
                    #elseif os(FreeBSD)
                    Int32(
                        extattr_set_link(
                            pathPtr,
                            EXTATTR_NAMESPACE_USER,
                            name,
                            valueBuf.baseAddress ?? emptyPtr.baseAddress!,
                            valueBuf.count
                        ) == valueBuf.count ? 0 : -1
                    )
                    #endif
                }
            }
        }
        try #require(result == 0, "Failed to set xattr \(name) (errno \(errno))", sourceLocation: sourceLocation)
    }


    private func captureExtendedAttribute(
        _ name: String,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Data? {
        let (size, err): (Int, Int32) = path.withPlatformString { pathPtr in
            #if canImport(Darwin)
            (getxattr(pathPtr, name, nil, 0, 0, XATTR_NOFOLLOW), errno)
            #elseif os(Linux) || os(Android)
            (lgetxattr(pathPtr, name, nil, 0), errno)
            #elseif os(FreeBSD)
            (extattr_get_link(pathPtr, EXTATTR_NAMESPACE_USER, name, nil, 0), errno)
            #endif
        }
        guard size >= 0 else {
            #if canImport(Darwin) || os(FreeBSD)
            try #require(err == ENOATTR, sourceLocation: sourceLocation)
            #else
            try #require(err == ENODATA, sourceLocation: sourceLocation)
            #endif
            return nil
        }
        var data = Data(count: size)
        if size > 0 {
            let bytesRead = data.withUnsafeMutableBytes { buf in
                path.withPlatformString { pathPtr in
                    #if canImport(Darwin)
                    getxattr(pathPtr, name, buf.baseAddress!, buf.count, 0, XATTR_NOFOLLOW)
                    #elseif os(Linux) || os(Android)
                    lgetxattr(pathPtr, name, buf.baseAddress!, buf.count)
                    #elseif os(FreeBSD)
                    extattr_get_link(pathPtr, EXTATTR_NAMESPACE_USER, name, buf.baseAddress!, buf.count)
                    #endif
                }
            }
            try #require(bytesRead == size, sourceLocation: sourceLocation)
        }
        return data
    }


    @Test
    func `Copies an empty extended attribute value`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "contents")
        try setExtendedAttribute(Self.sampleAttributeName, to: Data(), at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try captureExtendedAttribute(Self.sampleAttributeName, at: dst) == Data())

    }


    @Test
    func `Copies extended attributes of a read-only file and preserves its mode`() throws {

        let src = try workspace.makeFile(at: "src.txt", contents: "readonly contents")
        let value = Data("ro value".utf8)
        try setExtendedAttribute(Self.sampleAttributeName, to: value, at: src)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: src.string)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst.txt")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem)
        #expect(try captureExtendedAttribute(Self.sampleAttributeName, at: dst) == value)

    }

}

#endif
