import Testing
import SwiftFileSystem



extension FileInfoAPITests {

    @Suite("Platform file attributes")
    struct PlatformFileAttributeTests {}

}



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Test(.enabled(if: ~PlatformFileAttributes.all.rawValue != 0))
    func `Raw value initializer preserves unknown bits`() {

        let unknownBit = (~PlatformFileAttributes.all.rawValue) & (PlatformFileAttributes.all.rawValue &+ 1)

        let attributes = PlatformFileAttributes(unsafeRawValue: unknownBit)

        #expect(attributes.rawValue == unknownBit)

    }


    @Test(
        arguments: [0b000, 0b001, 0b011, 0b110] as [PlatformFileAttributes.RawValue],
        [0b000, 0b001, 0b011, 0b110] as [PlatformFileAttributes.RawValue]
    )
    func `Set operations work on the raw values`(
        _ lhs: PlatformFileAttributes.RawValue,
        _ rhs: PlatformFileAttributes.RawValue
    ) {

        let attributes = PlatformFileAttributes(unsafeRawValue: lhs)
        let other = PlatformFileAttributes(unsafeRawValue: rhs)

        #expect(attributes.contains(other) == (lhs & rhs == rhs))
        #expect(attributes.union(other).rawValue == lhs | rhs)
        #expect(attributes.intersection(other).rawValue == lhs & rhs)
        #expect(attributes.symmetricDifference(other).rawValue == lhs ^ rhs)
        #expect(attributes.subtracting(other).rawValue == lhs & ~rhs)
        #expect(attributes.isEmpty == (lhs == 0))
        #expect(attributes.isSubset(of: other) == (lhs & rhs == lhs))
        #expect(attributes.isDisjoint(with: other) == (lhs & rhs == 0))
        #expect((attributes == other) == (lhs == rhs))

        var formed = attributes
        formed.formUnion(other)
        #expect(formed.rawValue == lhs | rhs)

        formed = attributes
        formed.formIntersection(other)
        #expect(formed.rawValue == lhs & rhs)

        formed = attributes
        formed.formSymmetricDifference(other)
        #expect(formed.rawValue == lhs ^ rhs)

    }


    @Test(
        arguments: [
            (0b001, 0b010, true, 0b011),
            (0b001, 0b011, true, 0b011),
            (0b011, 0b001, false, 0b011),
            (0b001, 0b000, false, 0b001)
        ] as [(
            PlatformFileAttributes.RawValue, PlatformFileAttributes.RawValue, Bool, PlatformFileAttributes.RawValue
        )]
    )
    func `Insert reports whether anything was missing`(
        _ initial: PlatformFileAttributes.RawValue,
        _ member: PlatformFileAttributes.RawValue,
        _ expectedInserted: Bool,
        _ expected: PlatformFileAttributes.RawValue
    ) {

        var attributes = PlatformFileAttributes(unsafeRawValue: initial)

        let (inserted, memberAfterInsert) = attributes.insert(.init(unsafeRawValue: member))

        #expect(inserted == expectedInserted)
        #expect(memberAfterInsert.rawValue == member)
        #expect(attributes.rawValue == expected)

    }


    @Test(
        arguments: [
            (0b001, 0b010, nil),
            (0b001, 0b011, 0b001),
            (0b011, 0b001, 0b001),
            (0b001, 0b000, nil)
        ] as [(
            PlatformFileAttributes.RawValue, PlatformFileAttributes.RawValue, PlatformFileAttributes.RawValue?
        )]
    )
    func `Remove and update return the members that were present`(
        _ initial: PlatformFileAttributes.RawValue,
        _ member: PlatformFileAttributes.RawValue,
        _ expectedPresent: PlatformFileAttributes.RawValue?
    ) {

        var attributes = PlatformFileAttributes(unsafeRawValue: initial)
        #expect(attributes.remove(.init(unsafeRawValue: member))?.rawValue == expectedPresent)
        #expect(attributes.rawValue == initial & ~member)

        attributes = .init(unsafeRawValue: initial)
        #expect(attributes.update(with: .init(unsafeRawValue: member))?.rawValue == expectedPresent)
        #expect(attributes.rawValue == initial | member)

    }

}
