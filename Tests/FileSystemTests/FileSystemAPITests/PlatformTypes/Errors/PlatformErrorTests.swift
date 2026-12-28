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
            operation: .fetchFileInfo("file")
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
    func `Operation names and field labels compare by their text`() {

        let literalName: PlatformError.Operation.Name = "syncVolume"
        let explicitName = PlatformError.Operation.Name("syncVolume")
        let otherName: PlatformError.Operation.Name = "trimVolume"

        #expect(literalName == explicitName)
        #expect(literalName.hashValue == explicitName.hashValue)
        #expect(literalName != otherName)
        #expect(literalName.description == "syncVolume")

        let literalLabel: PlatformError.Operation.FieldLabel = "volumePath"
        let explicitLabel = PlatformError.Operation.FieldLabel("volumePath")
        let otherLabel: PlatformError.Operation.FieldLabel = "devicePath"

        #expect(literalLabel == explicitLabel)
        #expect(literalLabel.hashValue == explicitLabel.hashValue)
        #expect(literalLabel != otherLabel)
        #expect(literalLabel.description == "volumePath")

    }


    @Test
    func `Operation exposes structured fields and typed accessors`() {

        let op = PlatformError.Operation(
            name: "syncVolume",
            fields: [
                .init("volumePath", .path("/Volumes/Data")),
                .init("tag", .string("nightly")),
                .init("offset", .int(-16)),
                .init("size", .uint(4096)),
                .init("force", .bool(true)),
            ]
        )

        #expect(op.name == "syncVolume")
        #expect(op.fields.count == 5)
        #expect(op["volumePath"]?.pathValue == "/Volumes/Data")
        #expect(op["volumePath"]?.stringValue == nil)
        #expect(op["tag"]?.stringValue == "nightly")
        #expect(op["tag"]?.pathValue == nil)
        #expect(op["offset"]?.intValue == -16)
        #expect(op["offset"]?.uintValue == nil)
        #expect(op["size"]?.uintValue == 4096)
        #expect(op["size"]?.intValue == nil)
        #expect(op["force"]?.boolValue == true)
        #expect(op["missing"] == nil)

        let sameOp = PlatformError.Operation(name: "syncVolume", fields: op.fields)
        let reorderedOp = PlatformError.Operation(name: "syncVolume", fields: Array(op.fields.reversed()))
        #expect(op == sameOp)
        #expect(op.hashValue == sameOp.hashValue)
        #expect(op != reorderedOp)

    }


    @Test
    func `Operation formats description according to field shape`() {

        let notesPath = FilePath("/tmp/notes.txt")
        let linkPath = FilePath("/tmp/link")
        let targetPath = FilePath("/tmp/target")

        let noFieldOp = PlatformError.Operation.queryHomeDir
        #expect(noFieldOp.fields.isEmpty)
        #expect(noFieldOp.description == "queryHomeDirectory")

        let singlePathOp = PlatformError.Operation.open(notesPath)
        #expect(singlePathOp[.path]?.pathValue == notesPath)
        #expect(singlePathOp.description == "open(\(notesPath))")

        let handleOp = PlatformError.Operation.readHandle(openedPath: notesPath)
        #expect(handleOp[.openedPath]?.pathValue == notesPath)
        #expect(handleOp.description == "readHandle(openedPath: \(notesPath))")

        let pathlessHandleOp = PlatformError.Operation.readHandle(openedPath: nil)
        #expect(pathlessHandleOp.fields.isEmpty)
        #expect(pathlessHandleOp.description == "readHandle")

        let symlinkOp = PlatformError.Operation.createSymlink(linkPath: linkPath, dstPath: targetPath)
        #expect(symlinkOp[.linkPath]?.pathValue == linkPath)
        #expect(symlinkOp[.destinationPath]?.pathValue == targetPath)
        #expect(symlinkOp.description == "createSymlink(linkPath: \(linkPath), destinationPath: \(targetPath))")

        let attrName = PlatformExtendedAttributeName.user("com.example.tag")
        let xattrOp = PlatformError.Operation.fetchExtendedAttribute(notesPath, attributeName: attrName)
        #expect(xattrOp[.path]?.pathValue == notesPath)
        #expect(xattrOp[.extendedAttributeName]?.stringValue == attrName.description)
        #expect(xattrOp.description == "fetchExtendedAttribute(path: \(notesPath), extendedAttributeName: \(attrName.description))")

        let accountOp = PlatformError.Operation.queryIdentityFromName("alice")
        #expect(accountOp[.accountName]?.stringValue == "alice")
        #expect(accountOp.description == "queryIdentity(accountName: alice)")

    }


    @Test
    func `Built-in operations record rich context fields`() {

        let filePath = FilePath("/tmp/data.bin")

        let seekOp = PlatformError.Operation.seekHandle(openedPath: filePath, offset: -12, origin: .current)
        #expect(seekOp[.openedPath]?.pathValue == filePath)
        #expect(seekOp[.offset]?.intValue == -12)
        #expect(seekOp[.seekOrigin]?.stringValue == "current")
        #expect(seekOp.description == "seekHandle(openedPath: \(filePath), offset: -12, seekOrigin: current)")

        let resizeOp = PlatformError.Operation.resizeHandle(openedPath: filePath, size: 4096)
        #expect(resizeOp[.size]?.intValue == 4096)
        #expect(resizeOp.description == "resizeHandle(openedPath: \(filePath), size: 4096)")

        let positionalReadOp = PlatformError.Operation.readHandle(openedPath: filePath, offset: 64)
        #expect(positionalReadOp[.offset]?.intValue == 64)
        #expect(positionalReadOp.description == "readHandle(openedPath: \(filePath), offset: 64)")

        let streamingWriteOp = PlatformError.Operation.writeHandle(openedPath: filePath)
        #expect(streamingWriteOp[.offset] == nil)

        let accessOp = PlatformError.Operation.checkAccess(filePath, accessMode: [.read, .write], followSymlink: false)
        #expect(accessOp[.path]?.pathValue == filePath)
        #expect(accessOp[.accessCheckMode]?.stringValue == "[read, write]")
        #expect(accessOp[.followSymlink]?.boolValue == false)
        #expect(accessOp.description == "checkAccess(path: \(filePath), accessCheckMode: [read, write], followSymlink: false)")
        #expect(AccessCheckMode([]).description == "[]")

        let openFollowOp = PlatformError.Operation.open(filePath, followSymlink: true)
        #expect(openFollowOp[.followSymlink] == nil)
        #expect(openFollowOp.description == "open(\(filePath))")

        let openNoFollowOp = PlatformError.Operation.open(filePath, followSymlink: false)
        #expect(openNoFollowOp[.followSymlink]?.boolValue == false)
        #expect(openNoFollowOp.description == "open(path: \(filePath), followSymlink: false)")

        let listXattrOp = PlatformError.Operation.listExtendedAttributeNames(filePath, scope: .all, followSymlink: false)
        #expect(listXattrOp[.extendedAttributeScope]?.stringValue == "all")
        #expect(listXattrOp[.followSymlink]?.boolValue == false)

        let currentProcAccessOp = PlatformError.Operation.queryEffectiveAccessMaskForCurrentProcess
        #expect(currentProcAccessOp.name == .queryEffectiveAccessMask)
        #expect(currentProcAccessOp[.forCurrentProcess]?.boolValue == true)
        #expect(currentProcAccessOp.description == "queryEffectiveAccessMask(forCurrentProcess: true)")

        #if canImport(WinSDK)
        let sampleIdentity = PlatformIdentity(rawId: .everyone, platformKind: .wellknownGroup)
        let requestedMembers: WindowsSecurityInfoMembers = [.owner, .dacl, .auditEntries]
        let secOp = PlatformError.Operation.fetchSecurityInfo(
            filePath,
            members: requestedMembers,
            followSymlink: false
        )
        #expect(
            secOp[.securityInfoMembers]?.stringValue
                == "0x\(String(requestedMembers.rawValue, radix: 16)) [owner, dacl, auditEntries]"
        )
        #expect(WindowsSecurityInfoMembers([]).description == "0x0 []")
        #expect(secOp[.followSymlink]?.boolValue == false)
        #else
        let sampleIdentity = PlatformIdentity(rawId: 501, platformKind: .user)
        #endif

        let accountLookupOp = PlatformError.Operation.queryAccountNameFromIdentity(sampleIdentity)
        #expect(accountLookupOp[.identity]?.stringValue == sampleIdentity.description)
        #expect(accountLookupOp.description == "queryAccountName(identity: \(sampleIdentity.description))")

        let effectiveAccessOp = PlatformError.Operation.queryEffectiveAccessMask(for: sampleIdentity)
        #expect(effectiveAccessOp.name == .queryEffectiveAccessMask)
        #expect(effectiveAccessOp[.identity]?.stringValue == sampleIdentity.description)

    }


    @Test
    func `PlatformError description includes system error code text and keeps compact layout`() throws {

        let missingPath = FilePath("/tmp/missing")
        let error = try #require(PlatformError(systemCode: ErrorTests.notFoundCode, operation: .open(missingPath)))

        #expect(error.description.contains("systemCode: \(ErrorTests.notFoundCode.rawValue) (\(ErrorTests.notFoundCode.description))"))
        #expect(error.description.contains("operation: open(\(missingPath))"))
        #expect(error.description.contains("\n") == false)
        #expect(error.description.contains("\r") == false)
        #expect(MemoryLayout<PlatformError>.size <= 24)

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
            operation: .fetchFileInfo("file")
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
