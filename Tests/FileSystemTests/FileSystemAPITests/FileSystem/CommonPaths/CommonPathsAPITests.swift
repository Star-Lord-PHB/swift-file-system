import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests {

    @Suite("Common paths")
    struct CommonPathsTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()

    }

}



extension FileSystemAPITests.CommonPathsTests {

    private func expectEquivalentPath(
        _ actual: FilePath,
        expected expectedURL: URL,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try expectEquivalentPath(
            actual, 
            expected: expectedURL.path, 
            sourceLocation: sourceLocation
        )
    }


    private func expectEquivalentPath(
        _ actual: FilePath,
        expected: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let expected = FilePath(expected)
        let comment = "Expected \(actual) to be equivalent to \(expected)" as Comment

        #expect(!actual.isRelative, comment, sourceLocation: sourceLocation)
        #expect(!expected.isRelative, comment, sourceLocation: sourceLocation)

        let standardizedActual = standardizedPath(actual)
        let standardizedExpected = standardizedPath(expected)
        guard standardizedActual != standardizedExpected else { return }

        guard
            FileManager.default.fileExists(atPath: actual.string),
            FileManager.default.fileExists(atPath: expected.string)
        else {
            #expect(
                standardizedActual == standardizedExpected,
                comment, sourceLocation: sourceLocation
            )
            return
        }

        let actualID = try Support.ItemMetadata.captureIdentifier(
            at: actual,
            followSymlink: true,
            sourceLocation: sourceLocation
        )
        let expectedID = try Support.ItemMetadata.captureIdentifier(
            at: expected,
            followSymlink: true,
            sourceLocation: sourceLocation
        )
        #expect(actualID == expectedID, comment, sourceLocation: sourceLocation)
    }


    private func standardizedPath(_ path: FilePath) -> FilePath {
        .init(URL(filePath: path.string).standardizedFileURL.path(percentEncoded: false))
    }


    @Test
    func `Current working dir matches Foundation`() throws {

        let path = try fileSystem.currentWorkingDirectoryPath()
        let expected = FileManager.default.currentDirectoryPath

        try expectEquivalentPath(path, expected: expected)

    }


    @Test
    func `Executable path matches the main bundle`() throws {

        let path = try fileSystem.executablePath()
        let expected = try #require(Bundle.main.executableURL)

        try expectEquivalentPath(path, expected: expected)

    }


    #if canImport(Darwin) || canImport(WinSDK)
    @Test
    func `Home dir matches Foundation`() throws {

        let path = try fileSystem.homeDirectoryPath()
        #if os(macOS) || canImport(WinSDK)
        let expected = FileManager.default.homeDirectoryForCurrentUser
        #else
        // `homeDirectoryForCurrentUser` is macOS-only among the Darwin platforms.
        let expected = NSHomeDirectory()
        #endif

        try expectEquivalentPath(path, expected: expected)

    }
    #else
    @Test
    func `Home dir matches Unix convention`() throws {

        // The Unix convention takes HOME when it is an absolute path and falls back to the
        // passwd entry; Foundation consults HOME only when the passwd lookup fails.
        let path = try fileSystem.homeDirectoryPath()
        let expected = if let home = ProcessInfo.processInfo.environment["HOME"], home.hasPrefix("/") {
            home
        } else {
            String(cString: try #require(getpwuid(getuid())?.pointee.pw_dir))
        }

        try expectEquivalentPath(path, expected: expected)

    }
    #endif


    @Test
    func `Temp dir matches Foundation`() throws {

        let path = try fileSystem.tempDirectoryPath()
        let expected = FileManager.default.temporaryDirectory

        try expectEquivalentPath(path, expected: expected)

    }


    @Test
    func `Cache dir matches Foundation`() throws {

        let path = try fileSystem.cacheDirectoryPath()

        #if canImport(WinSDK)
        let fileManagerSearchDir = FileManager.SearchPathDirectory.applicationSupportDirectory
        #else
        let fileManagerSearchDir = FileManager.SearchPathDirectory.cachesDirectory
        #endif
        
        let expected = try FileManager.default.url(
            for: fileManagerSearchDir,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )

        try expectEquivalentPath(path, expected: expected)

    }

}



// The environment belongs to the whole process, so these tests change it in the child process of an exit test.
#if canImport(WinSDK)
extension FileSystemAPITests.CommonPathsTests {

    @Test
    func `Cache dir is AppData Local in the home dir when LOCALAPPDATA is not set`() async {
        await #expect(processExitsWith: .success) {
            do {
                try Self.setLocalAppData(to: nil)
                try #require(ProcessInfo.processInfo.environment["LOCALAPPDATA"] == nil)
                let fileSystem = FileSystem()
                let expected = try fileSystem.homeDirectoryPath().appending("AppData").appending("Local")
                #expect(try fileSystem.cacheDirectoryPath() == expected)
            } catch is ExpectationFailedError {
                // The failed `#require` has recorded its issue already.
            } catch {
                Issue.record(error)
            }
        }
    }


    @Test
    func `Cache dir is AppData Local in the home dir when LOCALAPPDATA is set to nothing`() async {
        await #expect(processExitsWith: .success) {
            do {
                try Self.setLocalAppData(to: "")
                try #require(ProcessInfo.processInfo.environment["LOCALAPPDATA"] == "")
                let fileSystem = FileSystem()
                let expected = try fileSystem.homeDirectoryPath().appending("AppData").appending("Local")
                #expect(try fileSystem.cacheDirectoryPath() == expected)
            } catch is ExpectationFailedError {
                // The failed `#require` has recorded its issue already.
            } catch {
                Issue.record(error)
            }
        }
    }


    @Test
    func `Cache dir is LOCALAPPDATA as it is when it is longer than MAX_PATH`() async {
        await #expect(processExitsWith: .success) {
            do {
                let value = #"C:\"# + Array(repeating: String(repeating: "x", count: 50), count: 6).joined(separator: #"\"#)
                try #require(value.utf16.count > Int(MAX_PATH))
                try Self.setLocalAppData(to: value)
                #expect(try FileSystem().cacheDirectoryPath() == FilePath(value))
            } catch is ExpectationFailedError {
                // The failed `#require` has recorded its issue already.
            } catch {
                Issue.record(error)
            }
        }
    }


    private static func setLocalAppData(to value: String?) throws {
        let succeeded = "LOCALAPPDATA".withCString(encodedAs: UTF16.self) { name in
            if let value {
                value.withCString(encodedAs: UTF16.self) { SetEnvironmentVariableW(name, $0) }
            } else {
                SetEnvironmentVariableW(name, nil)
            }
        }
        let error = GetLastError()
        try #require(succeeded, "SetEnvironmentVariableW failed with error \(error)")
    }

}
#endif
