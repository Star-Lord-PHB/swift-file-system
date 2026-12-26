#if !canImport(WinSDK) && !os(OpenBSD)

import Testing
import SwiftFileSystem



extension FileSystemAPITests.MetadataTests {

    @Suite("POSIX extended attributes")
    struct POSIXExtendedAttributeTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.MetadataTests.POSIXExtendedAttributeTests {

    private static var alphaName: PlatformExtendedAttributeName { .user("sfs.alpha") }


    @Test(arguments: [false, true])
    func `Path-based extended attribute calls on a FIFO without a writer do not block`(
        followSymlink: Bool
    ) throws {

        let fifo = try workspace.makeFifo(at: "fifo")

        // Path-based syscalls don't open the FIFO, so they must return immediately instead of blocking.
        let listResult = Result { () throws(PlatformError) in
            try fileSystem.extendedAttributeNames(ofItemAt: fifo, followSymlink: followSymlink)
        }
        switch listResult {
            case .success:
                break
            case .failure(let error):
                #expect(error.kind == .unsupported || error.kind == .permissionDenied)
        }

        let getResult = Result { () throws(PlatformError) in
            try fileSystem.extendedAttribute(
                ofItemAt: fifo,
                name: Self.alphaName,
                followSymlink: followSymlink
            )
        }
        switch getResult {
            case .success(let value):
                #expect(value == nil)
            case .failure(let error):
                #expect(error.kind == .unsupported || error.kind == .permissionDenied)
        }

    }

}

#endif
