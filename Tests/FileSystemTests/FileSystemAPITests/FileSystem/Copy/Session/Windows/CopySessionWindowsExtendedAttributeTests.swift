#if canImport(WinSDK)

import Foundation
import PlatformCLib
import SystemPackage
import Testing
import FileSystemCore

@testable import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// White-box tests of the Windows copy session for extended attributes: the commit of a
    /// directory opens the copy for writing them only best effort.
    @Suite("Session extended attributes")
    struct CopySessionWindowsExtendedAttributeTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.CopySessionWindowsExtendedAttributeTests {

    @Test
    func `A directory denying FILE_WRITE_EA at commit reports only its extended attributes`() throws {

        let src = try workspace.makeDirectory(at: "src")
        try Support.writeWindowsExtendedAttributes(["ALPHA": Data("value".utf8)], at: src)
        // Writing the extended attributes marked the source for archiving, which nothing does for
        // the copy, as it gets none. HIDDEN in its place and an aged modification time give the
        // commit attributes and times to write.
        try Support.setNativeWindowsAttributes(.windows.isHidden, at: src)
        try Support.ageModificationTime(at: src)
        let srcSnapshot = try Support.ItemSnapshot.capture(at: src)
        let dst = workspace.path("dst")
        var handler = CopyItemHandler(
            srcRootPath: src,
            dstRootPath: dst,
            cancellationToken: .init(),
            errorStrategy: .collectAndReturn
        )

        // Once the copy has created the directory in its first step, a protected DACL denies
        // everyone FILE_WRITE_EA on the directory itself and allows everything else.
        #expect(handler.copyStep() == .paused)
        let dacl = WindowsRawAcl(entries: [
            .init(permission: .writeExtendedAttrs, accessMode: .denyAccess, trustee: .everyone),
            .init(
                permission: .init(rawValue: DWORD(FILE_ALL_ACCESS)),
                inheritance: .allSubItems,
                trustee: .everyone
            ),
        ])
        try Support.setProtectedNativeWindowsDacl(dacl, at: dst, followSymlink: false)
        try Support.requireAccessDenied(.writeExtendedAttrs, at: dst, followSymlink: false)
        try CopyTests.stepToCompletion(&handler)

        try CopyTests.expectReport(
            try handler.reportResult().makeItemErrorReport(),
            srcRoot: src,
            dstRoot: dst,
            errors: [("", .copyExtendedAttributes, .permissionDenied)]
        )
        // The times and the attributes are written; the DACL is the one the test installed.
        try Support.expectItem(at: dst, matches: srcSnapshot, using: .copiedItem.excluding(.permissions))
        #expect(try Support.captureWindowsExtendedAttributes(at: dst) == [:])

    }

}

#endif
