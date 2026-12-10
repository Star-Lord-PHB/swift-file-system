#if canImport(WinSDK)

import SystemPackage
import Testing
import PlatformCLib
import SwiftFileSystem



extension FileSystemAPITests.RemovalTests {

    /// Names and paths Win32 path parsing does not pass on as they are: names that end with a dot or
    /// a space, and paths longer than MAX_PATH. The entries below the root are removed by their names
    /// relative to their parent directory, where neither applies.
    @Suite("Windows names and paths")
    struct RemovalWindowsNameAndPathTests {

        typealias Support = FileSystemAPITests.Support

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.RemovalTests.RemovalWindowsNameAndPathTests {

    /// An item of a fixture made with native calls.
    private struct NativeItem {
        let path: FilePath
        let isDirectory: Bool
    }


    /// The `\\?\` form of the absolute path `path`, which Win32 passes on as it is: names keep a
    /// trailing dot or space, and the path may be longer than MAX_PATH.
    private func verbatim(_ path: FilePath) -> FilePath {
        FilePath(root: FilePath.Root(#"\\?\"# + path.root!.string), path.components)
    }


    /// Makes `items` in order through their `\\?\` paths, each file with a few bytes of contents.
    private func makeNatively(_ items: [NativeItem], sourceLocation: SourceLocation = #_sourceLocation) throws {
        for item in items {
            if item.isDirectory {
                let created = verbatim(item.path).withPlatformString { CreateDirectoryW($0, nil) }
                let error = GetLastError()
                try #require(created, "CreateDirectoryW failed with error \(error)", sourceLocation: sourceLocation)
            } else {
                let handle = verbatim(item.path).withPlatformString {
                    CreateFileW($0, DWORD(GENERIC_WRITE), 0, nil, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
                }
                let error = GetLastError()
                let file = try #require(
                    handle == INVALID_HANDLE_VALUE ? nil : handle,
                    "CreateFileW failed with error \(error)",
                    sourceLocation: sourceLocation
                )
                defer { CloseHandle(file) }
                var written = DWORD(0)
                let succeeded = Array("contents".utf8).withUnsafeBytes {
                    WriteFile(file, $0.baseAddress, DWORD($0.count), &written, nil)
                }
                let writeError = GetLastError()
                try #require(succeeded, "WriteFile failed with error \(writeError)", sourceLocation: sourceLocation)
            }
        }
    }


    /// Removes whatever is left of `items`, in the reverse of the order they were made in, through their
    /// `\\?\` paths: the workspace's own removal through Foundation cannot reach them. Call it from a
    /// `defer` registered before the items are made.
    private func removeNatively(_ items: [NativeItem]) {
        for item in items.reversed() {
            _ = verbatim(item.path).withPlatformString {
                item.isDirectory ? RemoveDirectoryW($0) : DeleteFileW($0)
            }
        }
    }


    @Test
    func `Removes entries whose names end with a dot or a space`() throws {

        let root = try workspace.makeDirectory(at: "directory")
        let items = [
            NativeItem(path: root.appending("dot."), isDirectory: true),
            NativeItem(path: root.appending("dot.").appending("inner."), isDirectory: false),
            NativeItem(path: root.appending("space "), isDirectory: true),
            NativeItem(path: root.appending("space ").appending("nested"), isDirectory: false),
            NativeItem(path: root.appending("file."), isDirectory: false),
            NativeItem(path: root.appending("file "), isDirectory: false),
        ]
        defer { removeNatively(items) }
        try makeNatively(items)

        try fileSystem.removeItem(at: root)

        try Support.expectItemNotExistNoFollow(at: root)

    }


    @Test
    func `Removes a tree whose nested paths are longer than MAX_PATH`() throws {

        let root = try workspace.makeDirectory(at: "directory")
        var items: [NativeItem] = []
        var directory = root
        for index in 0 ..< 4 {
            directory = directory.appending("d\(index)" + String(repeating: "x", count: 58))
            items.append(NativeItem(path: directory, isDirectory: true))
        }
        let leaf = directory.appending("leaf.txt")
        items.append(NativeItem(path: leaf, isDirectory: false))
        try #require(leaf.length > Int(MAX_PATH))
        defer { removeNatively(items) }
        try makeNatively(items)

        try fileSystem.removeItem(at: root)

        try Support.expectItemNotExistNoFollow(at: root)

    }

}

#endif
