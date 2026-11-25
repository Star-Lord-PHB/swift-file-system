#if canImport(WinSDK)

import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



// DACL fixtures for the existing directories a copy merges into, shared by "Windows existing directory access" and
// "Session directory DACL".
extension FileSystemAPITests.CopyTests {

    /// A DACL for an existing directory of the target. In the SDDL below `U` is the current user and `G`
    /// `windowsFixtureObjectType`; `0x46` is FILE_ADD_FILE, FILE_ADD_SUBDIRECTORY and FILE_DELETE_CHILD.
    ///
    /// The two protected fixtures replace the DACL. Each of the others is one entry put first in the DACL, before the
    /// entries the directory inherits, which grant the current user full control in a workspace that
    /// `grantWindowsFullControlToCurrentUser(at:)` prepared; the directory stays auto-inherited.
    enum ExistingDirectoryDaclFixture: String {
        /// `D:P(A;OICI;0x1200a9;;;WD)`: everyone may only read and traverse the directory and what is created in it.
        case readOnly
        /// `D:P(A;OICI;<Modify>;;;U)`: the current user gets Modify, without FILE_DELETE_CHILD, there and below.
        case modifyOnly
        /// `(D;;0x46;;;U)`: for the directory itself only.
        case plainDenySelf
        /// `(OD;;0x46;G;;U)`: a deny object entry naming an object type, which the kernel applies to the whole
        /// directory and Authz skips.
        case objDenySelf
        /// `(OD;OICI;0x46;G;;U)`: as `objDenySelf`, and passed on to what is created in the directory.
        case objDenyInheritable
        /// `(OD;OICIIO;0x46;G;;U)`: as `objDenySelf`, for what is created in the directory only.
        case objDenyInheritOnly
        /// `(XD;;DCLCDT;;;U;(Exists @Resource.Foo))`, with the resource attribute `Foo` in the SACL: a conditional
        /// deny entry that applies, which Authz does not see without the resource attributes.
        case condDenyRA
        /// `(D;;0x100;;;U)`: denies FILE_WRITE_ATTRIBUTES.
        case denyWA
        /// `(D;;0x10;;;U)`: denies FILE_WRITE_EA.
        case denyWEA
        /// An `ACCESS_ALLOWED_CALLBACK_ACE` granting everyone read and traverse of the directory itself, with the
        /// application data `01 02 03 04`. SDDL cannot express it.
        case callbackAllowSelf
    }


    /// The object type the deny object entries of the fixtures name: the Active Directory class `user`, which means
    /// nothing to a file system.
    static let windowsFixtureObjectType = "bf967aba-0de6-11d0-a285-00aa003049e2"


    /// Installs `fixture` on the directory at `path`. Restore with `restoreEveryoneFullAccess(at:)`, on the
    /// directory and on each existing directory in it, which the inheritable fixtures reach as well.
    ///
    /// The kernel of a Docker container does not apply conditional entries: `condDenyRA` cancels the test unless the
    /// directory then denies the current user FILE_ADD_FILE, FILE_ADD_SUBDIRECTORY and FILE_DELETE_CHILD.
    static func installExistingDirectoryDaclFixture(
        _ fixture: ExistingDirectoryDaclFixture,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let user = try FileSystemTestSupport.currentUserIdentity(sourceLocation: sourceLocation).rawId.string
        let objectType = windowsFixtureObjectType

        func installProtected(_ sddl: String) throws {
            try FileSystemTestSupport.setProtectedNativeWindowsDacl(
                try FileSystemTestSupport.makeWindowsDacl(fromSddl: sddl, sourceLocation: sourceLocation),
                at: path,
                followSymlink: false,
                sourceLocation: sourceLocation
            )
        }

        // The propagating write keeps the inherited entries after the explicit one.
        func prepend(_ entry: String) throws {
            try FileSystemTestSupport.writeWindowsDaclPropagating(
                try FileSystemTestSupport.makeWindowsDacl(fromSddl: "D:" + entry, sourceLocation: sourceLocation),
                at: path,
                sourceLocation: sourceLocation
            )
        }

        switch fixture {
            case .readOnly:
                try installProtected("D:P(A;OICI;0x1200a9;;;WD)")
            case .modifyOnly:
                try installProtected("D:P(A;OICI;\(windowsModifyRights);;;\(user))")
            case .plainDenySelf:
                try prepend("(D;;0x46;;;\(user))")
            case .objDenySelf:
                try prepend("(OD;;0x46;\(objectType);;\(user))")
            case .objDenyInheritable:
                try prepend("(OD;OICI;0x46;\(objectType);;\(user))")
            case .objDenyInheritOnly:
                try prepend("(OD;OICIIO;0x46;\(objectType);;\(user))")
            case .condDenyRA:
                try prepend("(XD;;DCLCDT;;;\(user);(Exists @Resource.Foo))")
                try FileSystemTestSupport.setNativeWindowsSacl(
                    fromSddl: #"S:(RA;;;;;WD;("Foo",TS,0x0,"bar"))"#,
                    members: .resourceAttributes,
                    at: path,
                    sourceLocation: sourceLocation
                )
                try FileSystemTestSupport.requireAccessDenied(
                    [.addFile, .addSubdirectory, .deleteChild],
                    at: path,
                    followSymlink: false,
                    sourceLocation: sourceLocation
                )
            case .denyWA:
                try prepend("(D;;0x100;;;\(user))")
            case .denyWEA:
                try prepend("(D;;0x10;;;\(user))")
            case .callbackAllowSelf:
                try prependCallbackAllowEntry(toDaclAt: path, sourceLocation: sourceLocation)
        }
    }


    /// Puts the entry of `callbackAllowSelf` first in the DACL of the directory at `path`. The DACL is written alone
    /// through `SetKernelObjectSecurity` with the auto-inheritance request, so the directory keeps its inherited
    /// entries and stays auto-inherited.
    private static func prependCallbackAllowEntry(
        toDaclAt path: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        let everyone = WindowsSid.everyone.withUnsafePSid { sidPointer in
            Array(UnsafeRawBufferPointer(start: sidPointer, count: Int(GetLengthSid(sidPointer))))
        }
        let applicationData = [1, 2, 3, 4] as [UInt8]
        // Header, mask, SID, application data.
        let entrySize = 8 + everyone.count + applicationData.count
        var entry = [
            UInt8(ACCESS_ALLOWED_CALLBACK_ACE_TYPE),
            0,
            UInt8(truncatingIfNeeded: entrySize),
            UInt8(truncatingIfNeeded: entrySize >> 8),
        ]
        withUnsafeBytes(of: UInt32(0x1200a9).littleEndian) { entry += $0 }
        entry += everyone + applicationData

        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(READ_CONTROL) | DWORD(WRITE_DAC),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }

        var descriptor = nil as PSECURITY_DESCRIPTOR?
        var currentDacl = nil as PACL?
        let queryResult = GetSecurityInfo(
            handle,
            SE_FILE_OBJECT,
            DWORD(DACL_SECURITY_INFORMATION),
            nil,
            nil,
            &currentDacl,
            nil,
            &descriptor
        )
        try #require(queryResult == ERROR_SUCCESS, sourceLocation: sourceLocation)
        defer { LocalFree(descriptor) }
        let dacl = try #require(currentDacl, sourceLocation: sourceLocation)
        var sizeInformation = ACL_SIZE_INFORMATION()
        try #require(
            GetAclInformation(
                dacl,
                &sizeInformation,
                DWORD(MemoryLayout<ACL_SIZE_INFORMATION>.size),
                AclSizeInformation
            ),
            sourceLocation: sourceLocation
        )

        let aclSize = Int(sizeInformation.AclBytesInUse) + entry.count
        let aclBuffer = UnsafeMutableRawPointer.allocate(byteCount: aclSize, alignment: MemoryLayout<ACL>.alignment)
        defer { aclBuffer.deallocate() }
        let newDacl = aclBuffer.bindMemory(to: ACL.self, capacity: 1)
        try #require(InitializeAcl(newDacl, DWORD(aclSize), DWORD(ACL_REVISION)), sourceLocation: sourceLocation)
        let added = entry.withUnsafeMutableBytes { entryBytes in
            AddAce(newDacl, DWORD(ACL_REVISION), 0, entryBytes.baseAddress, DWORD(entryBytes.count))
        }
        try #require(added, "AddAce failed with error \(GetLastError())", sourceLocation: sourceLocation)
        for index in 0 ..< sizeInformation.AceCount {
            var currentEntry = nil as LPVOID?
            try #require(GetAce(dacl, index, &currentEntry), sourceLocation: sourceLocation)
            let header = try #require(currentEntry, sourceLocation: sourceLocation)
                .assumingMemoryBound(to: ACE_HEADER.self).pointee
            try #require(
                AddAce(newDacl, DWORD(ACL_REVISION), DWORD.max, currentEntry, DWORD(header.AceSize)),
                "AddAce failed with error \(GetLastError())",
                sourceLocation: sourceLocation
            )
        }

        var newDescriptor = SECURITY_DESCRIPTOR()
        try #require(
            InitializeSecurityDescriptor(&newDescriptor, DWORD(SECURITY_DESCRIPTOR_REVISION)),
            sourceLocation: sourceLocation
        )
        try #require(SetSecurityDescriptorDacl(&newDescriptor, true, newDacl, false), sourceLocation: sourceLocation)
        let autoInheritance = SECURITY_DESCRIPTOR_CONTROL(SE_DACL_AUTO_INHERIT_REQ)
            | SECURITY_DESCRIPTOR_CONTROL(SE_DACL_AUTO_INHERITED)
        try #require(
            SetSecurityDescriptorControl(&newDescriptor, autoInheritance, autoInheritance),
            sourceLocation: sourceLocation
        )
        try #require(
            SetKernelObjectSecurity(handle, DWORD(DACL_SECURITY_INFORMATION), &newDescriptor),
            "SetKernelObjectSecurity failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
    }

}

#endif
