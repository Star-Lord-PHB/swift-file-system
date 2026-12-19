import Testing
import SwiftFileSystem


private typealias Options = UnsafeSystemHandle.OpenOptions



extension UnsafeSystemHandleAPITests {

    /// Value-level tests for `UnsafeSystemHandle.OpenOptions`: which native bits each option keeps, and how the
    /// native arguments of an open derive from the options.
    ///
    /// The native arguments are computed from the options, so they are observable without opening any file:
    /// `openFlags` on POSIX platforms, and `desiredAccess` / `creationDisposition` / `flagsAndAttributes` /
    /// `securityAttributes` plus the package `estimatedMappedWindowsAccess` on Windows. Behavioral counterparts that
    /// do open files live in the `Open` and platform suites.
    @Suite("OpenOptions")
    struct OpenOptionsTests {}

}



// `Creation` has the same cases on every platform; the platform suites pin its native mapping.
extension UnsafeSystemHandleAPITests.OpenOptionsTests {

    @Test(arguments: [
        (.never, false, .never()),
        (.never, true, .never(truncate: true)),
        (.createIfMissing, false, .createIfMissing()),
        (.createIfMissing, true, .createIfMissing(truncate: true)),
        (.assertMissing, false, .assertMissing),
        (.assertMissing, true, .assertMissing),
    ] as [(FileHandleOpenOptions.Writing.Creation, Bool, Options.Creation)])
    func `Creation from a Writing.Creation keeps truncate except for assertMissing`(
        createFile: FileHandleOpenOptions.Writing.Creation,
        truncate: Bool,
        expected: UnsafeSystemHandle.OpenOptions.Creation
    ) {

        #expect(Options.Creation(createFile, truncate: truncate) == expected)

    }


    @Test(arguments: [
        (.never(), false),
        (.never(truncate: true), true),
        (.createIfMissing(), false),
        (.createIfMissing(truncate: true), true),
        (.assertMissing, false),
    ] as [(Options.Creation, Bool)])
    func `truncate reads the truncation of the creation`(
        creation: UnsafeSystemHandle.OpenOptions.Creation,
        expected: Bool
    ) {

        #expect(creation.truncate == expected)

    }


    @Test(arguments: [false, true])
    func `Setting truncate replaces the truncation and keeps the creation`(truncate: Bool) {

        var never = Options.Creation.never(truncate: !truncate)
        var createIfMissing = Options.Creation.createIfMissing(truncate: !truncate)

        never.truncate = truncate
        createIfMissing.truncate = truncate

        #expect(never == .never(truncate: truncate))
        #expect(createIfMissing == .createIfMissing(truncate: truncate))

    }


    // `assertMissing` only creates a file, so it has no truncation to set.
    @Test
    func `Setting truncate on assertMissing has no effect`() {

        var creation = Options.Creation.assertMissing

        creation.truncate = true

        #expect(creation == .assertMissing)

    }

}
