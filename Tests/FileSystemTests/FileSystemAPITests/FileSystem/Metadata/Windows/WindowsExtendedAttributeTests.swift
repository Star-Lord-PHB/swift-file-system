#if canImport(WinSDK)

import Foundation
import PlatformCLib
import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    @Suite("Windows extended attributes")
    struct WindowsExtendedAttributeTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsExtendedAttributeTests {

    private static var alphaName: PlatformExtendedAttributeName { .user("sfs.alpha") }
    private static var betaName: PlatformExtendedAttributeName { .user("sfs.beta") }


    private func denyWindowsAccess(
        _ right: WindowsAccessMask,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let entries = [
            WindowsExplicitAccess(
                permission: right,
                accessMode: .denyAccess,
                trustee: .everyone
            ),
            WindowsExplicitAccess(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ]
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(entries)),
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
        try Support.requireAccessDenied(
            right,
            at: path,
            followSymlink: false,
            sourceLocation: sourceLocation
        )
    }


    @Test
    func `Dictionary keys match case-insensitively after NTFS uppercase normalization`() throws {

        let path = try workspace.makeFile(at: "win-case")
        try Support.requireExtendedAttributesAvailable(at: path)

        let mixedName = PlatformExtendedAttributeName.user("sfs.MixedCase")
        let upperName = PlatformExtendedAttributeName.user("SFS.MIXEDCASE")
        let value = ByteBuffer(Array("case-test".utf8))

        try fileSystem.setExtendedAttribute(forItemAt: path, name: mixedName, value: value)

        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: mixedName) == value)
        #expect(try fileSystem.extendedAttribute(ofItemAt: path, name: upperName) == value)

        let all = try fileSystem.extendedAttributes(ofItemAt: path)
        #expect(all[mixedName] == value)
        #expect(all[upperName] == value)

        let batch = try fileSystem.extendedAttributes(ofItemAt: path, names: [mixedName])
        #expect(batch[mixedName] == value)
        #expect(batch[upperName] == value)

        let names = try fileSystem.extendedAttributeNames(ofItemAt: path)
        #expect(names.contains(mixedName))
        #expect(names.contains(upperName))

    }


    @Test
    func `Attribute names exceeding 255 bytes fail with invalidInput`() throws {

        let path = try workspace.makeFile(at: "long-name")
        try Support.requireExtendedAttributesAvailable(at: path)

        let tooLong = PlatformExtendedAttributeName.user(String(repeating: "a", count: 256))

        let getErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(ofItemAt: path, name: tooLong)
        }
        #expect(getErr?.kind == .invalidInput)
        #expect(getErr?.systemCode == nil)

        var withBodyCalled = false
        let withErr = #expect(throws: PlatformError.self) {
            try fileSystem.withExtendedAttribute(ofItemAt: path, name: tooLong) { _ in
                withBodyCalled = true
            }
        }
        #expect(withErr?.kind == .invalidInput)
        #expect(withErr?.systemCode == nil)
        #expect(!withBodyCalled)

        let setErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(forItemAt: path, name: tooLong, value: ByteBuffer([1]))
        }
        #expect(setErr?.kind == .invalidInput)
        #expect(setErr?.systemCode == nil)

        let removeErr = #expect(throws: PlatformError.self) {
            try fileSystem.removeExtendedAttribute(forItemAt: path, name: tooLong)
        }
        #expect(removeErr?.kind == .invalidInput)
        #expect(removeErr?.systemCode == nil)

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: path, names: [tooLong])
        }
        #expect(batchErr?.kind == .invalidInput)
        #expect(batchErr?.systemCode == nil)

    }


    @Test
    func `Junction followSymlink targets either the junction itself or its target directory`() throws {

        let targetDir = try workspace.makeDirectory(at: "junction-target")
        try Support.requireExtendedAttributesAvailable(at: targetDir)
        let junction = try workspace.makeJunction(at: "junction", pointingTo: targetDir)

        let targetVal = ByteBuffer(Array("target-dir-ea".utf8))
        let junctionVal = ByteBuffer(Array("junction-own-ea".utf8))

        try fileSystem.setExtendedAttribute(
            forItemAt: junction,
            name: Self.alphaName,
            value: targetVal,
            followSymlink: true
        )
        try fileSystem.setExtendedAttribute(
            forItemAt: junction,
            name: Self.betaName,
            value: junctionVal,
            followSymlink: false
        )

        #expect(
            try Support.captureWindowsExtendedAttributes(at: targetDir)
                == ["SFS.ALPHA": Data("target-dir-ea".utf8)]
        )
        #expect(
            try Support.captureWindowsExtendedAttributes(at: junction)
                == ["SFS.BETA": Data("junction-own-ea".utf8)]
        )

        #expect(
            try fileSystem.extendedAttribute(
                ofItemAt: junction,
                name: Self.alphaName,
                followSymlink: true
            ) == targetVal
        )
        #expect(
            try fileSystem.extendedAttribute(
                ofItemAt: junction,
                name: Self.betaName,
                followSymlink: true
            ) == nil
        )
        #expect(
            try fileSystem.extendedAttribute(
                ofItemAt: junction,
                name: Self.betaName,
                followSymlink: false
            ) == junctionVal
        )
        #expect(
            try fileSystem.extendedAttribute(
                ofItemAt: junction,
                name: Self.alphaName,
                followSymlink: false
            ) == nil
        )
        #expect(
            try fileSystem.extendedAttributeNames(ofItemAt: junction, followSymlink: true)
                == [Self.alphaName]
        )
        #expect(
            try fileSystem.extendedAttributeNames(ofItemAt: junction, followSymlink: false)
                == [Self.betaName]
        )

    }


    @Test
    func `Denying FILE_READ_EA blocks reads while writes and removals still succeed`() throws {

        let path = try workspace.makeFile(at: "deny-read-ea")
        try Support.requireExtendedAttributesAvailable(at: path)
        try Support.writeWindowsExtendedAttributes(["SFS.ALPHA": Data("seed".utf8)], at: path)
        try denyWindowsAccess(.readExtendedAttrs, at: path)

        let getErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttribute(
                ofItemAt: path,
                name: Self.alphaName,
                followSymlink: false
            )
        }
        #expect(getErr?.kind == .permissionDenied)

        var withBodyCalled = false
        let withErr = #expect(throws: PlatformError.self) {
            try fileSystem.withExtendedAttribute(
                ofItemAt: path,
                name: Self.alphaName,
                followSymlink: false
            ) { _ in
                withBodyCalled = true
            }
        }
        #expect(withErr?.kind == .permissionDenied)
        #expect(!withBodyCalled)

        let listErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributeNames(ofItemAt: path, followSymlink: false)
        }
        #expect(listErr?.kind == .permissionDenied)

        let allErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(ofItemAt: path, followSymlink: false)
        }
        #expect(allErr?.kind == .permissionDenied)

        let batchErr = #expect(throws: PlatformError.self) {
            _ = try fileSystem.extendedAttributes(
                ofItemAt: path,
                names: [Self.alphaName],
                followSymlink: false
            )
        }
        #expect(batchErr?.kind == .permissionDenied)

        // Writes and removals only request FILE_WRITE_EA and must still succeed.
        try fileSystem.setExtendedAttribute(
            forItemAt: path,
            name: Self.betaName,
            value: ByteBuffer(Array("written".utf8)),
            followSymlink: false
        )
        try fileSystem.removeExtendedAttribute(
            forItemAt: path,
            name: Self.alphaName,
            followSymlink: false
        )

        // Restore full access so the native oracle can verify the mutations took effect.
        let fullAccess = [
            WindowsExplicitAccess(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ]
        try Support.setProtectedNativeWindowsDacl(
            WindowsRawAcl(entries: .init(fullAccess)),
            at: path,
            followSymlink: false
        )
        #expect(
            try Support.captureWindowsExtendedAttributes(at: path)
                == ["SFS.BETA": Data("written".utf8)]
        )

    }


    @Test
    func `Denying FILE_WRITE_EA blocks writes and removals while reads still succeed`() throws {

        let path = try workspace.makeFile(at: "deny-write-ea")
        try Support.requireExtendedAttributesAvailable(at: path)
        let seedValue = ByteBuffer(Array("seed".utf8))
        try Support.writeWindowsExtendedAttributes(["SFS.ALPHA": Data("seed".utf8)], at: path)
        try denyWindowsAccess(.writeExtendedAttrs, at: path)

        // Reads only request FILE_READ_EA and must still succeed.
        #expect(
            try fileSystem.extendedAttribute(
                ofItemAt: path,
                name: Self.alphaName,
                followSymlink: false
            ) == seedValue
        )
        let withValue = try fileSystem.withExtendedAttribute(
            ofItemAt: path,
            name: Self.alphaName,
            followSymlink: false
        ) { span in
            if let span { ByteBuffer(span) } else { nil }
        } as ByteBuffer?
        #expect(withValue == seedValue)
        #expect(
            try fileSystem.extendedAttributeNames(ofItemAt: path, followSymlink: false)
                == [Self.alphaName]
        )
        #expect(
            try fileSystem.extendedAttributes(ofItemAt: path, followSymlink: false)
                == [Self.alphaName: seedValue]
        )
        #expect(
            try fileSystem.extendedAttributes(
                ofItemAt: path,
                names: [Self.alphaName],
                followSymlink: false
            ) == [Self.alphaName: seedValue]
        )

        let setErr = #expect(throws: PlatformError.self) {
            try fileSystem.setExtendedAttribute(
                forItemAt: path,
                name: Self.betaName,
                value: ByteBuffer([1]),
                followSymlink: false
            )
        }
        #expect(setErr?.kind == .permissionDenied)

        let removeErr = #expect(throws: PlatformError.self) {
            try fileSystem.removeExtendedAttribute(
                forItemAt: path,
                name: Self.alphaName,
                followSymlink: false
            )
        }
        #expect(removeErr?.kind == .permissionDenied)

    }

}

#endif
