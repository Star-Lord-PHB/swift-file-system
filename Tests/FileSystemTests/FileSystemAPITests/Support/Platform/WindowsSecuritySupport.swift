#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension FileSystemTestSupport {

    enum WindowsAclState: Equatable, Sendable {
        case absent
        case null
        case acl
    }


    struct WindowsAceSnapshot: Equatable, Sendable {
        let type: BYTE
        let flags: BYTE
        let size: WORD
        let bytes: [UInt8]
    }


    struct WindowsAclSnapshot: Equatable, Sendable {
        let state: WindowsAclState
        let defaulted: Bool?
        let revision: BYTE?
        let aces: [WindowsAceSnapshot]
    }


    struct WindowsSecuritySnapshot: Equatable, Sendable {
        let revision: DWORD
        let control: SECURITY_DESCRIPTOR_CONTROL
        let owner: WindowsSid?
        let ownerDefaulted: Bool?
        let group: WindowsSid?
        let groupDefaulted: Bool?
        let dacl: WindowsAclSnapshot
        let sacl: WindowsAclSnapshot
    }

}



extension FileSystemTestSupport {

    static func captureWindowsSecuritySnapshot(
        at path: FilePath,
        querying members: FileOperationOptions.WindowsSecurityInfoMembers = .allExceptAuditEntries,
        followSymlink: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsSecuritySnapshot {
        var desiredAccess = DWORD(READ_CONTROL)
        if members.contains(.auditEntries) {
            desiredAccess |= DWORD(ACCESS_SYSTEM_SECURITY)
        }

        let noFollowFlag = followSymlink
            ? DWORD(0)
            : DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
        let openFlags = DWORD(FILE_FLAG_BACKUP_SEMANTICS) | noFollowFlag
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                desiredAccess,
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                openFlags,
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }

        var descriptor = nil as PSECURITY_DESCRIPTOR?
        let result = GetSecurityInfo(
            handle,
            SE_FILE_OBJECT,
            members.rawValue,
            nil,
            nil,
            nil,
            nil,
            &descriptor
        )
        try #require(result == ERROR_SUCCESS, sourceLocation: sourceLocation)
        try #require(descriptor != nil, sourceLocation: sourceLocation)
        defer { LocalFree(descriptor) }

        return try parseWindowsSecurityDescriptor(
            descriptor!,
            sourceLocation: sourceLocation
        )
    }


    static func parseWindowsSecurityDescriptor(
        _ descriptor: borrowing WindowsSelfRelativeSecurityDescriptor,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsSecuritySnapshot {
        try descriptor.withUnsafeSdPtr { descriptorPointer in
            try parseWindowsSecurityDescriptor(
                descriptorPointer,
                sourceLocation: sourceLocation
            )
        }
    }


    static func parseWindowsRawAcl(
        _ acl: borrowing WindowsRawAcl,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsAclSnapshot {
        try acl.withUnsafePACL { aclPointer in
            try capturePresentWindowsAcl(
                aclPointer,
                defaulted: false,
                sourceLocation: sourceLocation
            )
        }
    }


    static func setProtectedNativeWindowsDacl(
        _ dacl: borrowing WindowsRawAcl,
        at path: FilePath,
        followSymlink: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let noFollowFlag = followSymlink
            ? DWORD(0)
            : DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
        let openFlags = DWORD(FILE_FLAG_BACKUP_SEMANTICS) | noFollowFlag
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                DWORD(READ_CONTROL) | DWORD(WRITE_DAC),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                openFlags,
                nil
            )
        }
        try #require(handle != INVALID_HANDLE_VALUE, sourceLocation: sourceLocation)
        defer { CloseHandle(handle) }

        let securityInformation = DWORD(DACL_SECURITY_INFORMATION)
            | DWORD(PROTECTED_DACL_SECURITY_INFORMATION)
        let result = dacl.withUnsafePACL { daclPointer in
            SetSecurityInfo(
                handle,
                SE_FILE_OBJECT,
                securityInformation,
                nil,
                nil,
                daclPointer,
                nil
            )
        }
        try #require(result == ERROR_SUCCESS, sourceLocation: sourceLocation)
    }

}



/// Security descriptor fixtures. Entries are parsed from SDDL and installed through Win32; the DACL and
/// SACL builders take the parsed ACL out through the library's absolute descriptor, and
/// ``grantWindowsFullControlToCurrentUser(at:sourceLocation:)`` merges its entry through
/// ``addWindowsDaclEntry(_:at:sourceLocation:)``, which reads the DACL with the library.
extension FileSystemTestSupport {

    /// Parses `sddl` into a security descriptor, for entries that have no `WindowsExplicitAccess`
    /// form.
    static func makeWindowsSecurityDescriptor(
        fromSddl sddl: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsSelfRelativeSecurityDescriptor {
        var descriptorPointer = nil as PSECURITY_DESCRIPTOR?
        let converted = sddl.withCString(encodedAs: UTF16.self) { sddlPointer in
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                sddlPointer,
                DWORD(SDDL_REVISION_1),
                &descriptorPointer,
                nil
            )
        }
        try #require(converted, "Invalid SDDL \(sddl)", sourceLocation: sourceLocation)
        return WindowsSelfRelativeSecurityDescriptor(
            unsafeOwningSdPtr: try #require(descriptorPointer, sourceLocation: sourceLocation),
            allocator: .localAlloc
        )
    }


    /// The DACL of `sddl`.
    static func makeWindowsDacl(
        fromSddl sddl: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsRawAcl {
        var descriptor = try makeWindowsSecurityDescriptor(
            fromSddl: sddl,
            sourceLocation: sourceLocation
        ).makeAbsolute()
        guard let acl = descriptor.dacl.take(leaving: .absent) else {
            try #require(Bool(false), "The SDDL has no DACL", sourceLocation: sourceLocation)
            fatalError("Unreachable")
        }
        return acl
    }


    /// The SACL of `sddl`.
    static func makeWindowsSacl(
        fromSddl sddl: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsRawAcl {
        var descriptor = try makeWindowsSecurityDescriptor(
            fromSddl: sddl,
            sourceLocation: sourceLocation
        ).makeAbsolute()
        guard let acl = descriptor.sacl.take(leaving: .absent) else {
            try #require(Bool(false), "The SDDL has no SACL", sourceLocation: sourceLocation)
            fatalError("Unreachable")
        }
        return acl
    }


    /// Grants the current user full control of the directory at `path` and of every item later
    /// created in it, through an inheritable entry merged into its DACL with the propagating API,
    /// so tests that write the owner, group or mandatory label do not depend on the rights the
    /// workspace inherits; the DACL also ends up auto-inherited.
    static func grantWindowsFullControlToCurrentUser(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let user = try currentUserIdentity(sourceLocation: sourceLocation).rawId
        try addWindowsDaclEntry(
            .init(
                permission: .init(rawValue: FILE_ALL_ACCESS),
                inheritance: .allSubItems,
                trustee: .init(sid: user, type: .user)
            ),
            at: path,
            sourceLocation: sourceLocation
        )
    }


    /// The SACL of `sddl`, parsed into a snapshot.
    static func windowsSaclSnapshot(
        fromSddl sddl: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsAclSnapshot {
        let descriptor = try makeWindowsSecurityDescriptor(
            fromSddl: sddl,
            sourceLocation: sourceLocation
        )
        return try parseWindowsSecurityDescriptor(descriptor, sourceLocation: sourceLocation).sacl
    }


    /// Writes the entries of the kinds in `members` from the SACL of `sddl` through the propagating
    /// `SetNamedSecurityInfoW`, which needs no privilege for the mandatory label and the resource
    /// attributes. Returns the Win32 error.
    static func writeNativeWindowsSacl(
        fromSddl sddl: String,
        members: FileOperationOptions.WindowsSecurityInfoMembers,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> DWORD {
        let descriptor = try makeWindowsSecurityDescriptor(
            fromSddl: sddl,
            sourceLocation: sourceLocation
        )
        let (located, result) = descriptor.withUnsafeSdPtr { descriptorPointer in
            var saclPresent = false as WindowsBool
            var saclDefaulted = false as WindowsBool
            var sacl = nil as PACL?
            let located = GetSecurityDescriptorSacl(
                descriptorPointer,
                &saclPresent,
                &sacl,
                &saclDefaulted
            )
            let result = path.withPlatformString { pathPointer in
                SetNamedSecurityInfoW(
                    UnsafeMutablePointer(mutating: pathPointer),
                    SE_FILE_OBJECT,
                    members.rawValue,
                    nil,
                    nil,
                    nil,
                    sacl
                )
            }
            return (located, result)
        }
        try #require(located, sourceLocation: sourceLocation)
        return result
    }


    /// Installs the entries of the kinds in `members` from the SACL of `sddl`, as
    /// ``writeNativeWindowsSacl(fromSddl:members:at:sourceLocation:)`` does.
    static func setNativeWindowsSacl(
        fromSddl sddl: String,
        members: FileOperationOptions.WindowsSecurityInfoMembers,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let result = try writeNativeWindowsSacl(
            fromSddl: sddl,
            members: members,
            at: path,
            sourceLocation: sourceLocation
        )
        try #require(
            result == ERROR_SUCCESS,
            "SetNamedSecurityInfoW failed with error \(result)",
            sourceLocation: sourceLocation
        )
    }


    /// A SACL holding only the mandatory label ACE that `AddMandatoryAce` builds for the RID
    /// `level`, the mask `policy` and the ACE flags `flags`.
    static func makeNativeWindowsLabelAcl(
        level: DWORD,
        policy: DWORD,
        flags: DWORD,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsAclSnapshot {
        var authority = SID_IDENTIFIER_AUTHORITY(Value: (0, 0, 0, 0, 0, 16))
        var sid = nil as PSID?
        try #require(
            AllocateAndInitializeSid(&authority, 1, level, 0, 0, 0, 0, 0, 0, 0, &sid),
            sourceLocation: sourceLocation
        )
        defer { FreeSid(sid) }

        let aclSize = MemoryLayout<ACL>.size + 64
        let aclBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: aclSize,
            alignment: MemoryLayout<ACL>.alignment
        )
        defer { aclBuffer.deallocate() }
        let acl = aclBuffer.bindMemory(to: ACL.self, capacity: 1)
        try #require(
            InitializeAcl(acl, DWORD(aclSize), DWORD(ACL_REVISION)),
            sourceLocation: sourceLocation
        )
        try #require(
            AddMandatoryAce(acl, DWORD(ACL_REVISION), flags, policy, sid),
            "AddMandatoryAce failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
        return try capturePresentWindowsAcl(acl, defaulted: false, sourceLocation: sourceLocation)
    }


    /// A DACL whose OWNER RIGHTS entry grants the owner exactly `ownerRights`, in place of the
    /// READ_CONTROL and WRITE_DAC the owner otherwise has implicitly, with a second entry granting
    /// the current user `currentUserRights`. Neither entry is inheritable.
    static func makeWindowsOwnerRightsDacl(
        ownerRights: WindowsAccessMask,
        currentUserRights: WindowsAccessMask,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsRawAcl {
        let user = try currentUserIdentity(sourceLocation: sourceLocation).rawId.string
        let ownerMask = String(ownerRights.rawValue, radix: 16)
        let userMask = String(currentUserRights.rawValue, radix: 16)
        return try makeWindowsDacl(
            fromSddl: "D:(A;;0x\(ownerMask);;;OW)(A;;0x\(userMask);;;\(user))",
            sourceLocation: sourceLocation
        )
    }

}



extension FileSystemTestSupport {

    /// Windows may return members that were not requested (a DACL-only query also carries
    /// the owner and group when the DACL is not auto-inherited), so every member is compared
    /// with `expected`, which callers capture through the same query. A queried owner, group
    /// or DACL must also be present; a queried SACL may be absent, as most files have none.
    static func expectWindowsSecurity(
        _ actual: WindowsSecuritySnapshot,
        matches expected: WindowsSecuritySnapshot,
        comparing members: FileOperationOptions.WindowsSecurityInfoMembers = .allExceptAuditEntries,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(actual.revision == expected.revision, sourceLocation: sourceLocation)
        #expect(actual.control == expected.control, sourceLocation: sourceLocation)

        #expect(actual.owner == expected.owner, sourceLocation: sourceLocation)
        #expect(
            actual.ownerDefaulted == expected.ownerDefaulted,
            sourceLocation: sourceLocation
        )
        if members.contains(.owner) {
            #expect(actual.owner != nil, sourceLocation: sourceLocation)
        }

        #expect(actual.group == expected.group, sourceLocation: sourceLocation)
        #expect(
            actual.groupDefaulted == expected.groupDefaulted,
            sourceLocation: sourceLocation
        )
        if members.contains(.group) {
            #expect(actual.group != nil, sourceLocation: sourceLocation)
        }

        expectWindowsAcl(
            actual.dacl,
            matches: expected.dacl,
            sourceLocation: sourceLocation
        )
        if members.contains(.dacl) {
            #expect(actual.dacl.state != .absent, sourceLocation: sourceLocation)
        }

        expectWindowsAcl(
            actual.sacl,
            matches: expected.sacl,
            sourceLocation: sourceLocation
        )
    }


    static func expectWindowsSecurity(
        _ actual: ItemMetadata.Security,
        matches expected: ItemMetadata.Security,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectWindowsSecurity(
            actual.windowsSnapshot,
            matches: expected.windowsSnapshot,
            sourceLocation: sourceLocation
        )
    }


    static func expectWindowsAcl(
        _ actual: WindowsAclSnapshot,
        matches expected: WindowsAclSnapshot,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(actual.state == expected.state, sourceLocation: sourceLocation)
        #expect(actual.defaulted == expected.defaulted, sourceLocation: sourceLocation)
        #expect(actual.revision == expected.revision, sourceLocation: sourceLocation)
        #expect(actual.aces.count == expected.aces.count, sourceLocation: sourceLocation)

        let aceCount = min(actual.aces.count, expected.aces.count)
        for index in 0 ..< aceCount {
            let actualAce = actual.aces[index]
            let expectedAce = expected.aces[index]
            let comment = "ACE at index \(index)" as Comment
            #expect(
                actualAce.type == expectedAce.type,
                comment,
                sourceLocation: sourceLocation
            )
            #expect(
                actualAce.flags == expectedAce.flags,
                comment,
                sourceLocation: sourceLocation
            )
            #expect(
                actualAce.size == expectedAce.size,
                comment,
                sourceLocation: sourceLocation
            )
            #expect(
                actualAce.bytes == expectedAce.bytes,
                comment,
                sourceLocation: sourceLocation
            )
        }
    }

}



extension FileSystemTestSupport {

    private enum RawWindowsAclType {
        case dacl
        case sacl
    }


    private static func parseWindowsSecurityDescriptor(
        _ descriptor: PSECURITY_DESCRIPTOR,
        sourceLocation: SourceLocation
    ) throws -> WindowsSecuritySnapshot {
        try #require(
            IsValidSecurityDescriptor(descriptor),
            sourceLocation: sourceLocation
        )

        var control = 0 as SECURITY_DESCRIPTOR_CONTROL
        var revision = DWORD(0)
        try #require(
            GetSecurityDescriptorControl(descriptor, &control, &revision),
            sourceLocation: sourceLocation
        )

        var ownerPointer = nil as PSID?
        var ownerDefaulted = false as WindowsBool
        try #require(
            GetSecurityDescriptorOwner(
                descriptor,
                &ownerPointer,
                &ownerDefaulted
            ),
            sourceLocation: sourceLocation
        )
        let owner = try ownerPointer.map { ownerPointer in
            try copyWindowsSid(ownerPointer, sourceLocation: sourceLocation)
        }

        var groupPointer = nil as PSID?
        var groupDefaulted = false as WindowsBool
        try #require(
            GetSecurityDescriptorGroup(
                descriptor,
                &groupPointer,
                &groupDefaulted
            ),
            sourceLocation: sourceLocation
        )
        let group = try groupPointer.map { groupPointer in
            try copyWindowsSid(groupPointer, sourceLocation: sourceLocation)
        }

        return WindowsSecuritySnapshot(
            revision: revision,
            control: control,
            owner: owner,
            ownerDefaulted: owner == nil ? nil : ownerDefaulted.boolValue,
            group: group,
            groupDefaulted: group == nil ? nil : groupDefaulted.boolValue,
            dacl: try captureWindowsAcl(
                fromRawDescriptor: descriptor,
                type: .dacl,
                sourceLocation: sourceLocation
            ),
            sacl: try captureWindowsAcl(
                fromRawDescriptor: descriptor,
                type: .sacl,
                sourceLocation: sourceLocation
            )
        )
    }


    private static func captureWindowsAcl(
        fromRawDescriptor descriptor: PSECURITY_DESCRIPTOR,
        type: RawWindowsAclType,
        sourceLocation: SourceLocation
    ) throws -> WindowsAclSnapshot {
        var aclPointer = nil as PACL?
        var aclPresent = false as WindowsBool
        var aclDefaulted = false as WindowsBool

        switch type {
            case .dacl:
                try #require(
                    GetSecurityDescriptorDacl(
                        descriptor,
                        &aclPresent,
                        &aclPointer,
                        &aclDefaulted
                    ),
                    sourceLocation: sourceLocation
                )
            case .sacl:
                try #require(
                    GetSecurityDescriptorSacl(
                        descriptor,
                        &aclPresent,
                        &aclPointer,
                        &aclDefaulted
                    ),
                    sourceLocation: sourceLocation
                )
        }

        guard aclPresent.boolValue else {
            return WindowsAclSnapshot(
                state: .absent,
                defaulted: nil,
                revision: nil,
                aces: []
            )
        }
        guard let aclPointer else {
            return WindowsAclSnapshot(
                state: .null,
                defaulted: aclDefaulted.boolValue,
                revision: nil,
                aces: []
            )
        }
        return try capturePresentWindowsAcl(
            aclPointer,
            defaulted: aclDefaulted.boolValue,
            sourceLocation: sourceLocation
        )
    }


    private static func capturePresentWindowsAcl(
        _ aclPointer: PACL,
        defaulted: Bool,
        sourceLocation: SourceLocation
    ) throws -> WindowsAclSnapshot {
        try #require(IsValidAcl(aclPointer), sourceLocation: sourceLocation)

        var information = ACL_SIZE_INFORMATION()
        try #require(
            GetAclInformation(
                aclPointer,
                &information,
                DWORD(MemoryLayout<ACL_SIZE_INFORMATION>.size),
                AclSizeInformation
            ),
            sourceLocation: sourceLocation
        )

        var aces = [WindowsAceSnapshot]()
        aces.reserveCapacity(Int(information.AceCount))
        for index in 0 ..< information.AceCount {
            var acePointer = nil as LPVOID?
            try #require(
                GetAce(aclPointer, index, &acePointer),
                sourceLocation: sourceLocation
            )
            try #require(acePointer != nil, sourceLocation: sourceLocation)
            let header = acePointer!.assumingMemoryBound(to: ACE_HEADER.self).pointee
            let bytes = Array(
                UnsafeRawBufferPointer(
                    start: acePointer,
                    count: Int(header.AceSize)
                )
            )
            aces.append(
                WindowsAceSnapshot(
                    type: header.AceType,
                    flags: header.AceFlags,
                    size: header.AceSize,
                    bytes: bytes
                )
            )
        }

        return WindowsAclSnapshot(
            state: .acl,
            defaulted: defaulted,
            revision: aclPointer.pointee.AclRevision,
            aces: aces
        )
    }

}

#endif
