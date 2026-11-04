#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("Security descriptor conversion")
    struct WindowsSecurityDescriptorConversionTests {}

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsSecurityDescriptorConversionTests {

    private static func makeSampleDescriptor() -> WindowsRawSecurityDescriptor {
        .init(
            control: [.daclProtected],
            dacl: .acl(.init(entries: [.init(permission: .readData, trustee: .everyone)])),
            owner: .administrators,
            group: .system
        )
    }


    @Test
    func `makeSelfRelative sets the self-relative bit and keeps the members`() {

        let selfRelativeDescriptor = Self.makeSampleDescriptor().makeSelfRelative()
        let control = selfRelativeDescriptor.control
        let revision = selfRelativeDescriptor.revision

        #expect(control.contains(.selfRelative))
        #expect(control.contains(.daclProtected))
        #expect(revision == DWORD(SECURITY_DESCRIPTOR_REVISION))

        let ownerSidString = selfRelativeDescriptor.owner?.string
        let groupSidString = selfRelativeDescriptor.group?.string

        #expect(ownerSidString == "S-1-5-32-544")
        #expect(groupSidString == "S-1-5-18")

        selfRelativeDescriptor.withUnsafeSdPtr { descriptorPointer in
            #expect(IsValidSecurityDescriptor(descriptorPointer))
        }

    }


    @Test
    func `Round trip through self-relative preserves the descriptor`() {

        let roundTripped = Self.makeSampleDescriptor().makeSelfRelative().makeAbsolute()

        #expect(roundTripped.control.contains(.daclProtected))
        #expect(roundTripped.control.contains(.selfRelative) == false)
        #expect(roundTripped.owner == WindowsSid.administrators)
        #expect(roundTripped.group == WindowsSid.system)

        let sidStrings = roundTripped.view.dacl.value?.map { $0.permission.sid.string }

        #expect(sidStrings == ["S-1-1-0"])

    }


    @Test
    func `DACL state survives the absolute round trip`() {

        let aclRoundTrip = Self.makeSampleDescriptor().makeSelfRelative().makeAbsolute()

        #expect(aclRoundTrip.dacl.case == .acl)

        let nullRoundTrip = WindowsRawSecurityDescriptor(dacl: .null).makeSelfRelative().makeAbsolute()

        #expect(nullRoundTrip.dacl.isNull == true)
        #expect(nullRoundTrip.control.contains(.daclPresent))

        let absentRoundTrip = WindowsRawSecurityDescriptor(dacl: .absent).makeSelfRelative().makeAbsolute()

        #expect(absentRoundTrip.dacl.isAbsent == true)
        #expect(absentRoundTrip.control.contains(.daclPresent) == false)

    }


    @Test
    func `View reports the same members as its descriptor`() {

        let descriptor = Self.makeSampleDescriptor()
        let view = descriptor.view

        #expect(view.revision == descriptor.revision)
        #expect(view.control == descriptor.control)

        #expect(view.owner?.string == "S-1-5-32-544")
        #expect(view.dacl.value?.aceCount == 1)
        #expect(view.sacl.isAbsent == true)

    }

}

#endif
