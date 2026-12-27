import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.ErrorTests {

    @Suite("Low-level error")
    struct LowLevelErrorTests {

        typealias ErrorTests = PlatformTypesAPITests.ErrorTests

    }

}



extension PlatformTypesAPITests.ErrorTests.LowLevelErrorTests {

    @Test
    func `Success code is not an error`() {

        #expect(LowLevelError(systemCode: .success) == nil)
        #expect(LowLevelError(rawSystemCode: LowLevelError.successCode) == nil)

    }


    @Test
    func `Absent system code produces an unknown error`() throws {

        let error = try #require(LowLevelError(systemCode: nil))

        #expect(error.systemCode == nil)
        #expect(error.kind == .unknown)

    }


    @Test
    func `System code maps to its default kind`() throws {

        let error = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode))

        #expect(error.systemCode == ErrorTests.notFoundCode)
        #expect(error.kind == .notFound)

    }


    @Test
    func `Explicit kind overrides the default mapping and preserves the system code`() throws {

        let error = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode, kind: .unsupported))

        #expect(error.systemCode == ErrorTests.notFoundCode)
        #expect(error.kind == .unsupported)

    }


    @Test
    func `Library generated error carries no system code`() {

        let semanticError = LowLevelError(kind: .unsupported)

        #expect(semanticError.systemCode == nil)
        #expect(semanticError.kind == .unsupported)
        #expect(LowLevelError.unknown.systemCode == nil)
        #expect(LowLevelError.unknown.kind == .unknown)

    }


    private static func throwError(_ error: LowLevelError) throws(LowLevelError) {
        throw error
    }


    @Test
    func `Direct kind pattern matches exact kind`() throws {

        let notFound = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode))
        let ambiguous = LowLevelError(kind: .windows.permissionDeniedOrIsADirectory)
        let codedUnknown = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode, kind: .unknown))

        var matchedNotFound = false
        do {
            try Self.throwError(notFound)
        } catch .notFound {
            matchedNotFound = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedNotFound)

        var matchedExactPermissionDenied = false
        var matchedAmbiguousDirectly = false
        do {
            try Self.throwError(ambiguous)
        } catch .permissionDenied {
            matchedExactPermissionDenied = true
        } catch .windows.permissionDeniedOrIsADirectory {
            matchedAmbiguousDirectly = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedExactPermissionDenied == false)
        #expect(matchedAmbiguousDirectly)

        var matchedCodedUnknown = false
        do {
            try Self.throwError(codedUnknown)
        } catch .unknown {
            matchedCodedUnknown = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedCodedUnknown)

    }


    @Test
    func `Matcher matches by kind and system code`() throws {

        let notFound = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode))
        let libraryNotFound = LowLevelError(kind: .notFound)

        var matchedKind = false
        do {
            try Self.throwError(notFound)
        } catch .kind(.notFound) {
            matchedKind = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedKind)

        var matchedCode = false
        do {
            try Self.throwError(notFound)
        } catch .systemCode(ErrorTests.notFoundCode) {
            matchedCode = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedCode)

        var matchedCodeOnCodeFreeError = false
        do {
            try Self.throwError(libraryNotFound)
        } catch .systemCode(ErrorTests.notFoundCode) {
            matchedCodeOnCodeFreeError = true
        } catch {
            // Expected: library-generated errors carry no system code.
        }
        #expect(matchedCodeOnCodeFreeError == false)

        // Explicit Matcher type works in catch, switch, and if case.
        var matchedExplicitCatch = false
        do {
            try Self.throwError(notFound)
        } catch LowLevelError.Matcher.systemCode(ErrorTests.notFoundCode) {
            matchedExplicitCatch = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedExplicitCatch)

        var matchedExplicitSwitch = false
        switch notFound {
            case LowLevelError.Matcher.kind(.notFound): matchedExplicitSwitch = true
            default: break
        }
        #expect(matchedExplicitSwitch)

        var matchedExplicitIfCase = false
        if case LowLevelError.Matcher.systemCode(ErrorTests.notFoundCode) = notFound {
            matchedExplicitIfCase = true
        }
        #expect(matchedExplicitIfCase)

    }


    @Test
    func `Maybe matcher follows PlatformErrorKind maybe semantics`() {

        let ambiguous = LowLevelError(kind: .windows.permissionDeniedOrIsADirectory)
        let permissionDenied = LowLevelError(kind: .permissionDenied)

        #expect(LowLevelError.Matcher.maybe(.permissionDenied) ~= ambiguous)
        #expect(LowLevelError.Matcher.maybe(.isADirectory) ~= ambiguous)
        #expect(LowLevelError.Matcher.maybe(.windows.permissionDeniedOrIsADirectory) ~= ambiguous)
        #expect((LowLevelError.Matcher.maybe(.notFound) ~= ambiguous) == false)

        #expect(LowLevelError.Matcher.maybe(.permissionDenied) ~= permissionDenied)
        #expect((LowLevelError.Matcher.maybe(.windows.permissionDeniedOrIsADirectory) ~= permissionDenied) == false)

        var matchedInCatch = false
        do {
            try Self.throwError(ambiguous)
        } catch .maybe(.permissionDenied) {
            matchedInCatch = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedInCatch)

    }

}
