import Testing
import SwiftFileSystem



extension FileInfoAPITests.PlatformFileAttributeTests {

    @Suite("Platform-specific flags")
    struct PlatformSpecificFlagsTests {

        /// Flags that keep the native value on every platform.
        struct NativeFlags: NativePlatformSpecificFlagsProtocol {

            let rawValue: UInt8

            init(rawValue: UInt8) {
                self.rawValue = rawValue
            }

        }

        /// Flags that represent a platform other than the current one.
        struct UnavailableFlags: UnavailablePlatformSpecificFlagsProtocol {

            init() {}

            static var flag: Self { .init() }

        }

        /// Flags backed by `OptionSet` and `PlatformSpecificFlagsProtocol`.
        struct OptionSetFlags: OptionSet, PlatformSpecificFlagsProtocol {

            let rawValue: UInt8

            init(rawValue: UInt8) {
                self.rawValue = rawValue
            }

        }

    }

}



extension FileInfoAPITests.PlatformFileAttributeTests.PlatformSpecificFlagsTests {

    @Test(arguments: [0b000, 0b001, 0b011, 0b110] as [UInt8], [0b000, 0b001, 0b011, 0b110] as [UInt8])
    func `Operations work on the native values`(_ lhs: UInt8, _ rhs: UInt8) {

        let flags = NativeFlags(rawValue: lhs)
        let other = NativeFlags(rawValue: rhs)

        #expect(flags.contains(other) == (lhs & rhs == rhs))
        #expect(flags.contains(anyOf: other) == (lhs & rhs != 0))
        #expect(flags.union(other).rawValue == lhs | rhs)
        #expect(flags.intersection(other).rawValue == lhs & rhs)
        #expect(flags.subtracting(other).rawValue == lhs & ~rhs)
        #expect(([flags, other] as NativeFlags).rawValue == lhs | rhs)

        var formed = flags
        formed.formUnion(other)
        #expect(formed.rawValue == lhs | rhs)

        formed = flags
        formed.subtract(other)
        #expect(formed.rawValue == lhs & ~rhs)

    }


    @Test
    func `An empty array literal has no flags`() {

        #expect(NativeFlags().rawValue == 0)
        #expect(([] as NativeFlags).rawValue == 0)

    }


    @Test(arguments: [0b000, 0b001, 0b011, 0b110] as [UInt8], [0b000, 0b001, 0b011, 0b110] as [UInt8])
    func `contains(anyOf:) matches bit overlap for OptionSet conformers`(_ lhs: UInt8, _ rhs: UInt8) {

        let flags = OptionSetFlags(rawValue: lhs)
        let other = OptionSetFlags(rawValue: rhs)

        #expect(flags.contains(anyOf: other) == (lhs & rhs != 0))

    }


    @Test(arguments: [[], .flag] as [UnavailableFlags], [[], .flag] as [UnavailableFlags])
    func `Queries on unavailable flags return false`(_ set: UnavailableFlags, _ other: UnavailableFlags) {

        #expect(!set.contains(other))
        #expect(!set.contains(anyOf: other))

    }


    @Test
    func `Combining unavailable flags keeps no flags`() {

        var flags = [UnavailableFlags.flag] as UnavailableFlags
        flags.formUnion(.flag)
        flags.subtract(.flag)

        #expect(!flags.union(.flag).contains(.flag))
        #expect(!flags.intersection(.flag).contains(.flag))
        #expect(!flags.subtracting(.flag).contains(.flag))
        #expect(!flags.contains(.flag))
        #expect(!flags.contains(anyOf: .flag))

    }

}
