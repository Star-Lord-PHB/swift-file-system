#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("Security descriptor format")
    struct WindowsSecurityDescriptorFormatTests {

        typealias Support = FileSystemTestSupport

        enum Format: CaseIterable {
            case absolute, selfRelative
        }

        enum Member: CaseIterable {
            case dacl, sacl, owner, group
        }

        enum CopyOperation: CaseIterable {
            case copy, makeAbsolute, makeSelfRelative, detach, detachAsAbsolute, detachAsSelfRelative

            func expectedFormat(from source: Format) -> Format {
                switch self {
                    case .copy, .detach: source
                    case .makeAbsolute, .detachAsAbsolute: .absolute
                    case .makeSelfRelative, .detachAsSelfRelative: .selfRelative
                }
            }
        }

        struct Failure: Error {}

    }

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorFormatTests {

    private static let sampleResourceManagerControl = 0x5A as UCHAR


    private static func makeSampleAcl() -> WindowsRawAcl {
        .init(entries: [.init(permission: .readData, trustee: .everyone)])
    }


    /// A descriptor with all four members, each with its defaulted flag set, and a resource manager control byte.
    private static func makeDescriptorWithDefaultedMembers(
        _ format: Format,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsRawSecurityDescriptor {

        var descriptor = WindowsRawSecurityDescriptor(
            control: [.daclProtected, .saclAutoInherited],
            dacl: .acl(makeSampleAcl()),
            // Different from the DACL, so a copy that mixes up the two slots is noticed.
            sacl: .acl(.init(entries: [.init(permission: .readData, trustee: .administrators)])),
            owner: .administrators,
            group: .system
        )

        try descriptor.withUnsafeMutableSdPtr { descriptorPointer in

            var owner = nil as PSID?
            var group = nil as PSID?
            var dacl = nil as PACL?
            var sacl = nil as PACL?
            var present = false as WindowsBool
            var defaulted = false as WindowsBool

            try #require(
                GetSecurityDescriptorOwner(descriptorPointer, &owner, &defaulted),
                sourceLocation: sourceLocation
            )
            try #require(
                GetSecurityDescriptorGroup(descriptorPointer, &group, &defaulted),
                sourceLocation: sourceLocation
            )
            try #require(
                GetSecurityDescriptorDacl(descriptorPointer, &present, &dacl, &defaulted),
                sourceLocation: sourceLocation
            )
            try #require(
                GetSecurityDescriptorSacl(descriptorPointer, &present, &sacl, &defaulted),
                sourceLocation: sourceLocation
            )

            try #require(SetSecurityDescriptorOwner(descriptorPointer, owner, true), sourceLocation: sourceLocation)
            try #require(SetSecurityDescriptorGroup(descriptorPointer, group, true), sourceLocation: sourceLocation)
            try #require(SetSecurityDescriptorDacl(descriptorPointer, true, dacl, true), sourceLocation: sourceLocation)
            try #require(SetSecurityDescriptorSacl(descriptorPointer, true, sacl, true), sourceLocation: sourceLocation)

            var resourceManagerControl = sampleResourceManagerControl
            try #require(
                SetSecurityDescriptorRMControl(descriptorPointer, &resourceManagerControl) == ERROR_SUCCESS,
                sourceLocation: sourceLocation
            )

        }

        if format == .selfRelative {
            return descriptor.makeSelfRelative()
        }
        return descriptor

    }


    private static func expectResourceManagerControlIsSample(
        _ descriptor: borrowing WindowsRawSecurityDescriptor,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(descriptor.control.contains(.rmControlValid), sourceLocation: sourceLocation)
        descriptor.withUnsafeSdPtr { descriptorPointer in
            var resourceManagerControl = 0 as UCHAR
            #expect(
                GetSecurityDescriptorRMControl(descriptorPointer, &resourceManagerControl) == ERROR_SUCCESS,
                sourceLocation: sourceLocation
            )
            #expect(resourceManagerControl == sampleResourceManagerControl, sourceLocation: sourceLocation)
        }
    }


    private static func makeAclState(_ stateCase: WindowsRawAclState.Case) -> WindowsRawAclState {
        switch stateCase {
            case .absent: .absent
            case .null: .null
            case .acl: .acl(makeSampleAcl())
        }
    }

}



// MARK: - Reading

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorFormatTests {

    @Test
    func `Reading the members leaves a self-relative descriptor self-relative`() throws {

        let descriptor = try Self.makeDescriptorWithDefaultedMembers(.selfRelative)

        #expect(descriptor.dacl.value?.aceCount == 1)
        #expect(descriptor.sacl.value?.aceCount == 1)
        #expect(descriptor.owner == WindowsSid.administrators)
        #expect(descriptor.group == WindowsSid.system)
        #expect(descriptor.view.owner?.string == "S-1-5-32-544")
        #expect(descriptor.view.group?.string == "S-1-5-18")
        #expect(descriptor.control.contains(.selfRelative))

        // Reading again shows the lent out ACLs did not take the memory with them.
        #expect(descriptor.dacl.value?.aceCount == 1)
        #expect(descriptor.view.dacl.value?.aceCount == 1)

    }


    @Test(arguments: [.absent, .null, .acl] as [WindowsRawAclState.Case])
    func `A self-relative descriptor reports each ACL state`(stateCase: WindowsRawAclState.Case) {

        let descriptor = WindowsRawSecurityDescriptor(
            dacl: Self.makeAclState(stateCase),
            sacl: Self.makeAclState(stateCase)
        ).makeSelfRelative()

        #expect(descriptor.dacl.case == stateCase)
        #expect(descriptor.sacl.case == stateCase)
        #expect(descriptor.view.dacl.case == stateCase)
        #expect(descriptor.view.sacl.case == stateCase)
        #expect(descriptor.control.contains(.daclPresent) == (stateCase != .absent))
        #expect(descriptor.control.contains(.saclPresent) == (stateCase != .absent))

    }


    @Test(arguments: Format.allCases)
    func `withUnsafeSdPtr hands out the current format`(format: Format) throws {

        let descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        try descriptor.withUnsafeSdPtr { descriptorPointer in
            var control = 0 as SECURITY_DESCRIPTOR_CONTROL
            var revision = 0 as DWORD
            try #require(GetSecurityDescriptorControl(descriptorPointer, &control, &revision))
            #expect((control & SECURITY_DESCRIPTOR_CONTROL(SE_SELF_RELATIVE) != 0) == (format == .selfRelative))
        }

    }

}



// MARK: - Modifying

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorFormatTests {

    @Test(arguments: Format.allCases)
    func `Changing the control flags keeps the format and the other flags`(format: Format) throws {

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        descriptor.control.insert(.daclAutoInherited)
        descriptor.control.remove(.saclAutoInherited)

        let control = descriptor.control

        #expect(control.contains(.daclAutoInherited))
        #expect(control.contains(.saclAutoInherited) == false)
        #expect(control.contains(.daclProtected))
        #expect(control.contains(.ownerDefaulted))
        #expect(control.contains(.groupDefaulted))
        #expect(control.contains(.daclDefaulted))
        #expect(control.contains(.saclDefaulted))
        #expect(control.contains(.selfRelative) == (format == .selfRelative))
        Self.expectResourceManagerControlIsSample(descriptor)

    }


    @Test
    func `Changing the control flags of a descriptor allocated by the system keeps it self-relative`() throws {

        var descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: "D:(A;;FR;;;WD)")

        descriptor.control.insert(.daclProtected)

        #expect(descriptor.control.contains(.daclProtected))
        #expect(descriptor.control.contains(.selfRelative))
        #expect(descriptor.view.dacl.value?.aceCount == 1)

    }


    @Test(arguments: Format.allCases, Member.allCases)
    func `Setting a member leaves the descriptor absolute and clears only the defaulted flag of that member`(
        format: Format,
        member: Member
    ) throws {

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        switch member {
            case .dacl: descriptor.dacl = .null
            case .sacl: descriptor.sacl = .null
            case .owner: descriptor.owner = .everyone
            case .group: descriptor.group = .everyone
        }

        let control = descriptor.control

        #expect(control.contains(.selfRelative) == false)
        #expect(control.contains(.daclDefaulted) == (member != .dacl))
        #expect(control.contains(.saclDefaulted) == (member != .sacl))
        #expect(control.contains(.ownerDefaulted) == (member != .owner))
        #expect(control.contains(.groupDefaulted) == (member != .group))
        #expect(control.contains(.daclProtected))
        #expect(control.contains(.saclAutoInherited))
        Self.expectResourceManagerControlIsSample(descriptor)

        #expect(descriptor.dacl.case == (member == .dacl ? .null : .acl))
        #expect(descriptor.sacl.case == (member == .sacl ? .null : .acl))
        #expect(descriptor.owner == (member == .owner ? WindowsSid.everyone : WindowsSid.administrators))
        #expect(descriptor.group == (member == .group ? WindowsSid.everyone : WindowsSid.system))

    }


    @Test(arguments: Format.allCases)
    func `Clearing a member clears its defaulted flag`(format: Format) throws {

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        descriptor.dacl = .absent
        descriptor.sacl = .absent
        descriptor.removeOwner()
        descriptor.removeGroup()

        let control = descriptor.control

        #expect(control.contains(.daclPresent) == false)
        #expect(control.contains(.saclPresent) == false)
        #expect(control.contains(.daclDefaulted) == false)
        #expect(control.contains(.saclDefaulted) == false)
        #expect(control.contains(.ownerDefaulted) == false)
        #expect(control.contains(.groupDefaulted) == false)
        #expect(descriptor.dacl.isAbsent == true)
        #expect(descriptor.sacl.isAbsent == true)
        #expect(descriptor.owner == nil)
        #expect(descriptor.group == nil)

    }


    @Test(arguments: Format.allCases)
    func `A modifying access that keeps the ACL still leaves the descriptor absolute and clears the defaulted flag`(
        format: Format
    ) throws {

        func leaveUnchanged(_ state: inout WindowsRawAclState) {}

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        leaveUnchanged(&descriptor.dacl)

        #expect(descriptor.control.contains(.selfRelative) == false)
        #expect(descriptor.control.contains(.daclDefaulted) == false)
        #expect(descriptor.control.contains(.saclDefaulted))
        #expect(descriptor.view.dacl.value?.aceCount == 1)

    }


    @Test(arguments: Format.allCases)
    func `Adding entries to the DACL keeps the existing ones`(format: Format) throws {

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        descriptor.dacl.addEntries([.init(permission: .delete, trustee: .administrators)])

        let sidStrings = descriptor.view.dacl.value?.map { $0.permission.sid.string }

        #expect(sidStrings?.count == 2)
        #expect(sidStrings?.contains("S-1-1-0") == true)
        #expect(sidStrings?.contains("S-1-5-32-544") == true)

    }


    @Test(arguments: Format.allCases)
    func `Throwing during a modifying access keeps the change`(format: Format) throws {

        func addEntryThenThrow(_ state: inout WindowsRawAclState) throws(Failure) {
            state.addEntries([.init(permission: .delete, trustee: .administrators)])
            throw Failure()
        }

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(format)

        do throws(Failure) {
            try addEntryThenThrow(&descriptor.dacl)
            Issue.record("The access should have thrown")
        } catch {}

        #expect(descriptor.control.contains(.selfRelative) == false)
        #expect(descriptor.view.dacl.value?.aceCount == 2)
        descriptor.withUnsafeSdPtr { descriptorPointer in
            #expect(IsValidSecurityDescriptor(descriptorPointer))
        }

    }


    @Test
    func `withUnsafeMutableSdPtr hands out an absolute descriptor with the same members`() throws {

        var descriptor = try Self.makeDescriptorWithDefaultedMembers(.selfRelative)

        try descriptor.withUnsafeMutableSdPtr { descriptorPointer in
            var control = 0 as SECURITY_DESCRIPTOR_CONTROL
            var revision = 0 as DWORD
            var owner = nil as PSID?
            var defaulted = false as WindowsBool
            try #require(GetSecurityDescriptorControl(descriptorPointer, &control, &revision))
            #expect(control & SECURITY_DESCRIPTOR_CONTROL(SE_SELF_RELATIVE) == 0)
            try #require(GetSecurityDescriptorOwner(descriptorPointer, &owner, &defaulted))
            #expect(defaulted.boolValue)
            #expect(SetSecurityDescriptorOwner(descriptorPointer, owner, false))
        }

        #expect(descriptor.control.contains(.selfRelative) == false)
        #expect(descriptor.control.contains(.ownerDefaulted) == false)
        #expect(descriptor.owner == WindowsSid.administrators)
        #expect(descriptor.group == WindowsSid.system)
        #expect(descriptor.view.dacl.value?.aceCount == 1)
        #expect(descriptor.view.sacl.value?.aceCount == 1)

    }

}



// MARK: - Copying

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorFormatTests {

    @Test(arguments: Format.allCases, CopyOperation.allCases)
    func `Copies have the expected format and keep the members and the other control bits`(
        source: Format,
        operation: CopyOperation
    ) throws {

        let descriptor = try Self.makeDescriptorWithDefaultedMembers(source)

        let duplicate = switch operation {
            case .copy: descriptor.copy()
            case .makeAbsolute: descriptor.makeAbsolute()
            case .makeSelfRelative: descriptor.makeSelfRelative()
            case .detach: descriptor.view.detach()
            case .detachAsAbsolute: descriptor.view.detachAsAbsolute()
            case .detachAsSelfRelative: descriptor.view.detachAsSelfRelative()
        } as WindowsRawSecurityDescriptor

        let selfRelativeBit = SECURITY_DESCRIPTOR_CONTROL(SE_SELF_RELATIVE)
        let expected = try Self.makeDescriptorWithDefaultedMembers(.absolute).control.rawValue

        #expect(duplicate.control.rawValue & ~selfRelativeBit == expected)
        #expect(duplicate.control.contains(.selfRelative) == (operation.expectedFormat(from: source) == .selfRelative))
        Self.expectResourceManagerControlIsSample(duplicate)

        #expect(duplicate.view.dacl.value?.map { $0.permission.sid.string } == ["S-1-1-0"])
        #expect(duplicate.view.sacl.value?.map { $0.permission.sid.string } == ["S-1-5-32-544"])
        #expect(duplicate.view.owner?.string == "S-1-5-32-544")
        #expect(duplicate.view.group?.string == "S-1-5-18")

        #expect(descriptor.control.contains(.selfRelative) == (source == .selfRelative))

    }


    @Test(arguments: Format.allCases, [.absent, .null, .acl] as [WindowsRawAclState.Case])
    func `Copies keep each ACL state`(source: Format, stateCase: WindowsRawAclState.Case) {

        let absolute = WindowsRawSecurityDescriptor(
            dacl: Self.makeAclState(stateCase),
            sacl: Self.makeAclState(stateCase)
        )
        let descriptor = source == .selfRelative ? absolute.makeSelfRelative() : absolute.copy()

        let duplicate = descriptor.copy()

        #expect(duplicate.dacl.case == stateCase)
        #expect(duplicate.sacl.case == stateCase)
        #expect(duplicate.makeAbsolute().dacl.case == stateCase)
        #expect(duplicate.makeSelfRelative().dacl.case == stateCase)

    }


    @Test(arguments: CopyOperation.allCases)
    func `Copies of a self-relative descriptor with gaps between its members keep the members`(
        operation: CopyOperation
    ) {

        let gap = 16
        let compact = WindowsRawSecurityDescriptor(
            dacl: .acl(Self.makeSampleAcl()),
            owner: .administrators,
            group: .system
        )
        let owner = WindowsSid.administrators
        let group = WindowsSid.system
        let ownerSize = owner.withUnsafePSid { Int(GetLengthSid($0)) }
        let groupSize = group.withUnsafePSid { Int(GetLengthSid($0)) }
        let daclSize = compact.view.dacl.value?.size ?? 0

        let ownerOffset = MemoryLayout<SECURITY_DESCRIPTOR_RELATIVE>.size + gap
        let groupOffset = ownerOffset + ownerSize + gap
        let daclOffset = groupOffset + groupSize + gap
        let byteCount = daclOffset + daclSize

        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: byteCount,
            alignment: MemoryLayout<SECURITY_DESCRIPTOR>.alignment
        )
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)
        buffer.storeBytes(
            of: SECURITY_DESCRIPTOR_RELATIVE(
                Revision: BYTE(SECURITY_DESCRIPTOR_REVISION),
                Sbz1: 0,
                Control: SECURITY_DESCRIPTOR_CONTROL(SE_SELF_RELATIVE) | SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PRESENT),
                Owner: DWORD(ownerOffset),
                Group: DWORD(groupOffset),
                Sacl: 0,
                Dacl: DWORD(daclOffset)
            ),
            as: SECURITY_DESCRIPTOR_RELATIVE.self
        )
        owner.withUnsafePSid { (buffer + ownerOffset).copyMemory(from: $0, byteCount: ownerSize) }
        group.withUnsafePSid { (buffer + groupOffset).copyMemory(from: $0, byteCount: groupSize) }
        compact.view.dacl.value?.withUnsafePACL { (buffer + daclOffset).copyMemory(from: $0, byteCount: daclSize) }

        let descriptor = WindowsRawSecurityDescriptor(unsafeOwningSdPtr: buffer, deallocator: { $0.deallocate() })

        let duplicate = switch operation {
            case .copy: descriptor.copy()
            case .makeAbsolute: descriptor.makeAbsolute()
            case .makeSelfRelative: descriptor.makeSelfRelative()
            case .detach: descriptor.view.detach()
            case .detachAsAbsolute: descriptor.view.detachAsAbsolute()
            case .detachAsSelfRelative: descriptor.view.detachAsSelfRelative()
        } as WindowsRawSecurityDescriptor

        #expect(duplicate.owner == WindowsSid.administrators)
        #expect(duplicate.group == WindowsSid.system)
        #expect(duplicate.view.dacl.value?.map { $0.permission.sid.string } == ["S-1-1-0"])

    }


    @Test(arguments: Format.allCases)
    func `Modifying a copy leaves the source as it was`(format: Format) throws {

        let source = try Self.makeDescriptorWithDefaultedMembers(format)
        var duplicate = source.copy()

        duplicate.dacl.addEntries([.init(permission: .delete, trustee: .administrators)])
        duplicate.owner = .everyone
        duplicate.control.remove(.daclProtected)

        #expect(duplicate.view.dacl.value?.aceCount == 2)
        #expect(source.view.dacl.value?.aceCount == 1)
        #expect(source.owner == WindowsSid.administrators)
        #expect(source.control.contains(.daclProtected))
        #expect(source.control.contains(.ownerDefaulted))
        #expect(source.control.contains(.selfRelative) == (format == .selfRelative))

    }


    @Test(arguments: Format.allCases)
    func `A copy outlives its source`(format: Format) throws {

        let duplicate = try {
            let source = try Self.makeDescriptorWithDefaultedMembers(format)
            return source.copy()
        }()

        #expect(duplicate.view.dacl.value?.aceCount == 1)
        #expect(duplicate.owner == WindowsSid.administrators)

    }

}



// MARK: - Taking over a pointer

extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorFormatTests {

    @Test
    func `A pointer to a self-relative descriptor is taken over without its members`() throws {

        let source = try Self.makeDescriptorWithDefaultedMembers(.selfRelative)
        let byteCount = source.withUnsafeSdPtr { GetSecurityDescriptorLength($0) }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(byteCount),
            alignment: MemoryLayout<SECURITY_DESCRIPTOR>.alignment
        )
        source.withUnsafeSdPtr { buffer.copyMemory(from: $0, byteCount: Int(byteCount)) }

        var descriptor = WindowsRawSecurityDescriptor(unsafeOwningSdPtr: buffer, deallocator: { $0.deallocate() })

        #expect(descriptor.control.contains(.selfRelative))
        #expect(descriptor.owner == WindowsSid.administrators)

        descriptor.dacl = .null

        #expect(descriptor.control.contains(.selfRelative) == false)
        #expect(descriptor.dacl.isNull == true)
        #expect(descriptor.owner == WindowsSid.administrators)

    }


    @Test
    func `A pointer to an absolute descriptor is taken over with its members`() throws {

        let buffer = UnsafeMutablePointer<SECURITY_DESCRIPTOR>.allocate(capacity: 1)
        try #require(InitializeSecurityDescriptor(buffer, DWORD(SECURITY_DESCRIPTOR_REVISION)))

        let dacl = Self.makeSampleAcl()
        let owner = WindowsSid.administrators
        try dacl.withUnsafePACL { pacl in
            try #require(SetSecurityDescriptorDacl(buffer, true, pacl, false))
        }
        try owner.withUnsafePSid { psid in
            try #require(SetSecurityDescriptorOwner(buffer, psid, false))
        }

        let descriptor = WindowsRawSecurityDescriptor(
            unsafeOwningSdPtr: buffer,
            deallocator: { $0.deallocate() },
            dacl: .acl(dacl),
            owner: owner
        )

        #expect(descriptor.control.contains(.selfRelative) == false)
        #expect(descriptor.dacl.value?.aceCount == 1)
        #expect(descriptor.owner == WindowsSid.administrators)

    }

}

#endif
