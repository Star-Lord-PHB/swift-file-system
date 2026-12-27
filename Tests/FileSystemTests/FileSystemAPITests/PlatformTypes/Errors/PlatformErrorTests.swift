import Testing
import SwiftFileSystem



extension PlatformTypesAPITests.ErrorTests {

    @Suite("Platform error")
    struct PlatformErrorTests {

        typealias ErrorTests = PlatformTypesAPITests.ErrorTests

    }

}



extension PlatformTypesAPITests.ErrorTests.PlatformErrorTests {

    private struct SampleUnderlyingError: Error, Equatable {}


    @Test
    func `Success code is not an error`() {

        #expect(PlatformError(systemCode: .success, operation: .open("file")) == nil)

    }


    @Test
    func `Low-level cause exposes its kind and system code`() throws {

        let lowLevelError = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode))

        let error = PlatformError(lowLevelError: lowLevelError, operation: .open("file"))

        #expect(error.kind == .notFound)
        #expect(error.systemCode == ErrorTests.notFoundCode)
        #expect(error.underlyingError as? LowLevelError == lowLevelError)
        #expect(error.operation == .open("file"))

    }


    @Test
    func `Explicit kind overrides the low-level kind and preserves the system code`() throws {

        let lowLevelError = try #require(LowLevelError(systemCode: ErrorTests.notFoundCode))

        let error = PlatformError(
            lowLevelError: lowLevelError,
            kind: .unsupported,
            operation: .open("file")
        )

        #expect(error.kind == .unsupported)
        #expect(error.systemCode == ErrorTests.notFoundCode)

    }


    @Test
    func `Underlying error cause reports no system code`() {

        let error = PlatformError(
            error: SampleUnderlyingError(),
            kind: .unsupported,
            operation: .fetchMeta("file")
        )

        #expect(error.systemCode == nil)
        #expect(error.kind == .unsupported)
        #expect(error.underlyingError as? SampleUnderlyingError == SampleUnderlyingError())

    }


    @Test
    func `Unknown error carries no system code`() {

        let error = PlatformError.unknown(operation: .remove("file"))

        #expect(error.systemCode == nil)
        #expect(error.kind == .unknown)
        #expect(error.operation == .remove("file"))

    }


    @Test
    func `Custom operation names compare by their text`() {

        let literalName: PlatformError.CustomOperationName = "syncVolume"
        let describedName = PlatformError.CustomOperationName(
            name: "syncVolume",
            description: { "Sync the volume" }
        )
        let otherName: PlatformError.CustomOperationName = "trimVolume"

        #expect(literalName == describedName)
        #expect(literalName.hashValue == describedName.hashValue)
        #expect(literalName != otherName)
        #expect(PlatformError.Operation.custom(name: literalName) == .custom(name: describedName))

    }


    private static func throwError(_ error: PlatformError) throws(PlatformError) {
        throw error
    }


    @Test
    func `Direct kind pattern matches exact kind`() throws {

        let notFound = try #require(PlatformError(systemCode: ErrorTests.notFoundCode, operation: .open("file")))
        let ambiguous = PlatformError(
            lowLevelError: .init(kind: .windows.permissionDeniedOrIsADirectory),
            operation: .open("dir")
        )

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

    }


    @Test
    func `Matcher matches by kind and system code`() throws {

        let notFound = try #require(PlatformError(systemCode: ErrorTests.notFoundCode, operation: .open("file")))
        let otherCause = PlatformError(
            error: SampleUnderlyingError(),
            kind: .notFound,
            operation: .fetchMeta("file")
        )

        var matchedKind = false
        do {
            try Self.throwError(otherCause)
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

        var matchedCodeOnOtherCause = false
        do {
            try Self.throwError(otherCause)
        } catch .systemCode(ErrorTests.notFoundCode) {
            matchedCodeOnOtherCause = true
        } catch {
            // Expected: non-low-level causes carry no system code.
        }
        #expect(matchedCodeOnOtherCause == false)

        // Explicit Matcher type works in catch, switch, and if case.
        var matchedExplicitCatch = false
        do {
            try Self.throwError(notFound)
        } catch PlatformError.Matcher.systemCode(ErrorTests.notFoundCode) {
            matchedExplicitCatch = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedExplicitCatch)

        var matchedExplicitSwitch = false
        switch notFound {
            case PlatformError.Matcher.kind(.notFound): matchedExplicitSwitch = true
            default: break
        }
        #expect(matchedExplicitSwitch)

        var matchedExplicitIfCase = false
        if case PlatformError.Matcher.systemCode(ErrorTests.notFoundCode) = notFound {
            matchedExplicitIfCase = true
        }
        #expect(matchedExplicitIfCase)

    }


    @Test
    func `Maybe matcher follows PlatformErrorKind maybe semantics`() {

        let ambiguous = PlatformError(
            lowLevelError: .init(kind: .windows.permissionDeniedOrIsADirectory),
            operation: .open("dir")
        )
        let permissionDenied = PlatformError(
            lowLevelError: .init(kind: .permissionDenied),
            operation: .open("file")
        )

        #expect(PlatformError.Matcher.maybe(.permissionDenied) ~= ambiguous)
        #expect(PlatformError.Matcher.maybe(.isADirectory) ~= ambiguous)
        #expect(PlatformError.Matcher.maybe(.windows.permissionDeniedOrIsADirectory) ~= ambiguous)
        #expect((PlatformError.Matcher.maybe(.notFound) ~= ambiguous) == false)

        #expect(PlatformError.Matcher.maybe(.permissionDenied) ~= permissionDenied)
        #expect((PlatformError.Matcher.maybe(.windows.permissionDeniedOrIsADirectory) ~= permissionDenied) == false)

        var matchedInCatch = false
        do {
            try Self.throwError(ambiguous)
        } catch .maybe(.isADirectory) {
            matchedInCatch = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(matchedInCatch)

    }

}
