import Testing
import SwiftFileSystem



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Suite("Platform-specific flags")
    struct PlatformSpecificFlagsTests {

        /// Flags that keep the native value on every platform.
        struct NativeFlags: PlatformSpecificFlagsProtocol {

            let unsafeRawValue: UInt8?

            init(unsafeRawValue: UInt8?) {
                self.unsafeRawValue = unsafeRawValue
            }

        }

    }

}



extension FileInfoAPITests.PlatformFileAttributeTests.PlatformSpecificFlagsTests {

    @Test(arguments: [0b000, 0b001, 0b011, 0b110] as [UInt8], [0b000, 0b001, 0b011, 0b110] as [UInt8])
    func `Operations work on the native values`(_ lhs: UInt8, _ rhs: UInt8) {

        let flags = NativeFlags(unsafeRawValue: lhs)
        let other = NativeFlags(unsafeRawValue: rhs)

        #expect(flags.contains(other) == (lhs & rhs == rhs))
        #expect(flags.contains(anyOf: other) == (lhs & rhs != 0))
        #expect(flags.union(other).unsafeRawValue == lhs | rhs)
        #expect(flags.intersection(other).unsafeRawValue == lhs & rhs)
        #expect(flags.subtracting(other).unsafeRawValue == lhs & ~rhs)
        #expect(([flags, other] as NativeFlags).unsafeRawValue == lhs | rhs)

        var formed = flags
        formed.formUnion(other)
        #expect(formed.unsafeRawValue == lhs | rhs)

        formed = flags
        formed.subtract(other)
        #expect(formed.unsafeRawValue == lhs & ~rhs)

    }


    @Test
    func `An empty array literal has no flags`() {

        #expect(([] as NativeFlags).unsafeRawValue == 0)

    }


    @Test
    func `Queries with a set that has no native value return false`() {

        let none = NativeFlags(unsafeRawValue: nil)
        let empty = NativeFlags(unsafeRawValue: 0)
        let flags = NativeFlags(unsafeRawValue: 0b01)

        for (set, other) in [(none, none), (none, empty), (none, flags), (flags, none)] {
            #expect(!set.contains(other))
            #expect(!set.contains(anyOf: other))
        }

    }


    @Test
    func `A set that has no native value adds and removes no flags`() {

        let none = NativeFlags(unsafeRawValue: nil)
        let flags = NativeFlags(unsafeRawValue: 0b01)

        #expect(none.union(flags).unsafeRawValue == 0b01)
        #expect(flags.union(none).unsafeRawValue == 0b01)
        #expect(flags.subtracting(none).unsafeRawValue == 0b01)

    }

}
