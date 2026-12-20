#if canImport(WinSDK)

import PlatformCLib
import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.WindowsSecurityTests {

    @Suite("ACL traversal")
    struct WindowsAclTraversalTests {

        typealias Support = FileSystemTestSupport

    }

}



extension PlatformTypesAPITests.WindowsSecurityTests.WindowsAclTraversalTests {

    /// Three entries that land in canonical order as deny, allow, allow.
    private static func makeSampleAcl() -> WindowsRawAcl {
        WindowsRawAcl(entries: [
            .init(permission: .readData, accessMode: .grantAccess, trustee: .everyone),
            .init(permission: .writeData, accessMode: .denyAccess, trustee: .system),
            .init(permission: .delete, accessMode: .grantAccess, trustee: .administrators)
        ])
    }


    /// ACEs of different sizes in both ACLs. The DACL has an object entry with two GUIDs, a callback entry with a
    /// condition and SIDs with one to eight sub-authorities. The SACL has an audit entry, a resource attribute, a
    /// label and a scoped policy ID.
    private static let mixedSizeSddl = "D:(A;;FA;;;WD)"
        + "(OA;;CC;bf967aba-0de6-11d0-a285-00aa003049e2;bf967a86-0de6-11d0-a285-00aa003049e2;BA)"
        + "(XA;;FR;;;S-1-5-21-1-2-3-1001;(Member_of {SID(BA)}))"
        + "(D;;FA;;;S-1-5-21-1-2-3-4-5-6-7)"
        + "S:(AU;SA;FA;;;WD)(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))(ML;;NW;;;LW)(SP;;;;;S-1-17-1)"


    /// The bytes of each ACE that the iterator of `acl` returns.
    private static func iteratedAceBytes(of acl: borrowing WindowsRawAcl) -> [[UInt8]] {
        var iterator = acl.makeIterator()
        var aceBytes = [] as [[UInt8]]
        while let ace = iterator.next() {
            aceBytes.append(Array(UnsafeRawBufferPointer(start: ace.pace.unsafeRawPtr, count: ace.size)))
        }
        return aceBytes
    }


    /// The bytes of each ACE that the iterator of `view` returns.
    private static func iteratedAceBytes(of view: WindowsRawAcl.View) -> [[UInt8]] {
        var iterator = view.makeIterator()
        var aceBytes = [] as [[UInt8]]
        while let ace = iterator.next() {
            aceBytes.append(Array(UnsafeRawBufferPointer(start: ace.pace.unsafeRawPtr, count: ace.size)))
        }
        return aceBytes
    }


    @Test
    func `ace(at:) returns the ACEs in index order`() {

        let acl = Self.makeSampleAcl()

        #expect(acl.aceCount == 3)
        #expect(acl.ace(at: 0).type == .accessDenied)
        #expect(acl.ace(at: 0).permission.sid.string == "S-1-5-18")
        #expect(acl.ace(at: 1).type == .accessAllowed)
        #expect(acl.ace(at: 1).permission.sid.string == "S-1-1-0")
        #expect(acl.ace(at: 2).type == .accessAllowed)
        #expect(acl.ace(at: 2).permission.sid.string == "S-1-5-32-544")

    }


    @Test
    func `The iterator returns every ACE in order, then nil on each later call`() {

        let acl = Self.makeSampleAcl()

        var iterator = acl.makeIterator()
        var visitedSidStrings = [] as [String]
        while let ace = iterator.next() {
            visitedSidStrings.append(ace.permission.sid.string)
        }
        let firstCallAfterEndIsNil = iterator.next() == nil
        let secondCallAfterEndIsNil = iterator.next() == nil

        #expect(visitedSidStrings == ["S-1-5-18", "S-1-1-0", "S-1-5-32-544"])
        #expect(firstCallAfterEndIsNil)
        #expect(secondCallAfterEndIsNil)

    }


    @Test
    func `The iterator returns ACEs of different sizes as the native ACL holds them`() throws {

        let dacl = try Support.makeWindowsDacl(fromSddl: Self.mixedSizeSddl)
        let sacl = try Support.makeWindowsSacl(fromSddl: Self.mixedSizeSddl)
        let nativeDacl = try Support.parseWindowsRawAcl(dacl)
        let nativeSacl = try Support.parseWindowsRawAcl(sacl)

        let daclBytes = Self.iteratedAceBytes(of: dacl)
        let saclBytes = Self.iteratedAceBytes(of: sacl)

        #expect(daclBytes == nativeDacl.aces.map(\.bytes))
        #expect(saclBytes == nativeSacl.aces.map(\.bytes))

    }


    @Test
    func `The iterator of a view into a security descriptor returns ACEs of different sizes as the native ACL holds them`() throws {

        let descriptor = try Support.makeWindowsSecurityDescriptor(fromSddl: Self.mixedSizeSddl)
        let native = try Support.parseWindowsSecurityDescriptor(descriptor)

        var daclBytes = nil as [[UInt8]]?
        var saclBytes = nil as [[UInt8]]?
        if let dacl = descriptor.view.dacl.value {
            daclBytes = Self.iteratedAceBytes(of: dacl)
        }
        if let sacl = descriptor.view.sacl.value {
            saclBytes = Self.iteratedAceBytes(of: sacl)
        }

        #expect(daclBytes == native.dacl.aces.map(\.bytes))
        #expect(saclBytes == native.sacl.aces.map(\.bytes))

    }


    // NOTE: the ACL is built by hand so that unused bytes follow its entries, and those bytes hold a
    // copy of the entries. Walking up to `AclSize` instead of stopping after `AceCount` entries would
    // return the copies as extra ACEs.
    @Test
    func `The iterator stops after the ACE count when unused bytes follow the entries`() throws {

        let source = try Support.makeWindowsDacl(fromSddl: "D:(A;;FA;;;WD)(A;;FR;;;BA)")
        let nativeSource = try Support.parseWindowsRawAcl(source)
        let entryBytes = nativeSource.aces.flatMap(\.bytes)
        let aclSize = MemoryLayout<ACL>.size + 2 * entryBytes.count
        let aclPointer = UnsafeMutableRawPointer.allocate(byteCount: aclSize, alignment: MemoryLayout<ACL>.alignment)
            .bindMemory(to: ACL.self, capacity: 1)
        try #require(InitializeAcl(aclPointer, DWORD(aclSize), DWORD(ACL_REVISION)))
        try entryBytes.withUnsafeBytes { entries in
            try #require(
                AddAce(aclPointer, DWORD(ACL_REVISION), DWORD(MAXDWORD), UnsafeMutableRawPointer(mutating: entries.baseAddress), DWORD(entries.count))
            )
            (UnsafeMutableRawPointer(aclPointer) + MemoryLayout<ACL>.size + entries.count)
                .copyMemory(from: entries.baseAddress!, byteCount: entries.count)
        }
        let acl = WindowsRawAcl(unsafeOwningAclPtr: aclPointer, deallocator: { $0.deallocate() })

        let aceBytes = Self.iteratedAceBytes(of: acl)

        #expect(aceBytes == nativeSource.aces.map(\.bytes))

    }


    // NOTE: mostly checked at compile time. An ACE read through a view depends on the ACL the view
    // reads, not on the view itself, so it stays usable after the temporary view is gone.
    @Test
    func `ACEs read through a view stay usable after the view is gone`() {

        let acl = Self.makeSampleAcl()

        let ace = acl.view.first(where: { $0.type == .accessAllowed })

        #expect(ace?.permission.sid.string == "S-1-1-0")

    }


    @Test
    func `forEach and map visit every ACE in order`() {

        let acl = Self.makeSampleAcl()

        var visitedSidStrings = [] as [String]
        acl.forEach { ace in
            visitedSidStrings.append(ace.permission.sid.string)
        }

        #expect(visitedSidStrings == ["S-1-5-18", "S-1-1-0", "S-1-5-32-544"])
        #expect(acl.map { $0.type } == [.accessDenied, .accessAllowed, .accessAllowed])

    }


    @Test
    func `compactMap drops the entries the transform rejects`() {

        let acl = Self.makeSampleAcl()

        let allowedSidStrings = acl.compactMap { ace in
            ace.type == .accessAllowed ? ace.permission.sid.string : nil
        }

        #expect(allowedSidStrings == ["S-1-1-0", "S-1-5-32-544"])

    }


    @Test
    func `reduce accumulates over every ACE`() {

        let acl = Self.makeSampleAcl()

        let combinedMask = acl.reduce(WindowsAccessMask()) { mask, ace in
            mask.union(ace.permission.mask)
        }

        #expect(combinedMask == [.readData, .writeData, .delete])

    }


    @Test
    func `reduce into accumulates over every ACE`() {

        let acl = Self.makeSampleAcl()

        let types = acl.reduce(into: [WindowsACEType]()) { types, ace in
            types.append(ace.type)
        }

        #expect(types == [.accessDenied, .accessAllowed, .accessAllowed])

    }


    @Test
    func `first returns the leading ACE`() {

        let acl = Self.makeSampleAcl()

        #expect(acl.first?.permission.sid.string == "S-1-5-18")

    }


    @Test
    func `first with a predicate returns the earliest matching ACE or nil`() {

        let acl = Self.makeSampleAcl()

        let matchedAce = acl.first(where: { $0.type == .accessAllowed })

        #expect(matchedAce?.permission.sid.string == "S-1-1-0")
        #expect((acl.first(where: { $0.type == .systemAudit }) == nil) == true)

    }


    @Test
    func `contains reports whether an ACE satisfies the predicate`() {

        let acl = Self.makeSampleAcl()

        let containsAdministratorsEntry = acl.contains(where: { $0.permission.sid.string == "S-1-5-32-544" })
        let containsAuditEntry = acl.contains(where: { $0.type == .systemAudit })

        #expect(containsAdministratorsEntry)
        #expect(!containsAuditEntry)

    }


    @Test
    func `Traversal over an empty ACL yields nothing`() {

        let acl = WindowsRawAcl()

        var visitCount = 0
        acl.forEach { _ in visitCount += 1 }
        var iterator = acl.makeIterator()
        let iteratorIsEmpty = iterator.next() == nil
        var viewIterator = acl.view.makeIterator()
        let viewIteratorIsEmpty = viewIterator.next() == nil
        let containsAnyEntry = acl.contains(where: { _ in true })

        #expect(visitCount == 0)
        #expect(acl.map { $0.type }.isEmpty)
        #expect((acl.first == nil) == true)
        #expect(!containsAnyEntry)
        #expect(iteratorIsEmpty)
        #expect(viewIteratorIsEmpty)

    }

}

#endif
