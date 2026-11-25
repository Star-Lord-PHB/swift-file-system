import Foundation
import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// Names and paths the copy must keep exactly: names and link targets that are not valid Unicode,
    /// and on Windows names that end with a dot or a space, `\\?\` root paths and paths longer than
    /// MAX_PATH.
    @Suite("Directory names and paths")
    struct DirectoryNameAndPathCopyTests {

        typealias Support = FileSystemAPITests.Support
        typealias CopyTests = FileSystemAPITests.CopyTests

        let fileSystem = FileSystem()
        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension FileSystemAPITests.CopyTests.DirectoryNameAndPathCopyTests {

    // The sibling carries the name a lossy `String` conversion would produce, so copying its
    // contents instead cannot go unnoticed. The snapshot is taken under the plain name the
    // snapshot helpers can reach, before the rename, so only logical contents are compared.
    @Test
    func `Copies a directory whose name is not valid Unicode`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)
        let name = Support.nonUnicodeName("src")
        try workspace.makeFixture(
            at: FilePath(root: nil, [Support.nameAfterLossyStringConversion(of: name)]),
            ["other.txt": .file(contents: "other contents")]
        )
        let staging = try workspace.makeFixture(
            at: "staging",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let srcSnapshot = try Support.TreeSnapshot.capture(at: staging)
        let src = workspace.root.appending(name)
        // Registered before the rename: the workspace cannot remove the renamed source itself on
        // Windows.
        defer { removeNatively(at: src) }
        try workspace.renameNatively("staging", to: name)
        let dst = workspace.path("dst")

        try fileSystem.copyItem(at: src, to: dst)

        try Support.expectTree(at: dst, matches: srcSnapshot, using: .logicalContents)

    }


    // Entries below the root are made relative to their parent directory, under names built from
    // the platform characters of the source entries, temporary names included. Siblings carry the
    // names a lossy `String` conversion would produce, so copying onto them cannot go unnoticed.
    @Test
    func `Copies entries whose names are not valid Unicode under their own names`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)
        let src = workspace.path("src")
        let dst = workspace.path("dst")
        // Registered before anything is made: the workspace cannot remove these names itself.
        defer {
            removeNatively(at: src)
            removeNatively(at: dst)
        }
        let fileName = Support.nonUnicodeName("file")
        let directoryName = Support.nonUnicodeName("sub")
        let nestedName = Support.nonUnicodeName("nested")
        try workspace.makeFixture(
            at: "src",
            [
                "file": .file(contents: "file contents"),
                "sub": [
                    "nested": .file(contents: "nested contents")
                ],
                Support.nameAfterLossyStringConversion(of: fileName): .file(contents: "decoy contents"),
                Support.nameAfterLossyStringConversion(of: directoryName): [
                    Support.nameAfterLossyStringConversion(of: nestedName): .file(contents: "decoy")
                ],
            ]
        )
        try workspace.renameNatively("src/sub/nested", to: nestedName)
        try workspace.renameNatively("src/sub", to: directoryName)
        try workspace.renameNatively("src/file", to: fileName)
        let srcTree = try nativeTree(at: src)
        // The listing holds the names themselves, not their lossy spellings.
        let nested = FilePath(root: nil, [directoryName, nestedName])
        try #require(srcTree[nested] == .file(contents: "nested contents"))

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try nativeTree(at: dst) == srcTree)

    }


    // Each link has a name that is not valid Unicode, points to such a name, sits in a directory with
    // such a name or holds an absolute target ending in one; the copy recreates it from the target
    // data its source stores.
    @Test
    func `Copies links keeping names and targets that are not valid Unicode`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)
        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = workspace.path("src")
        let dst = workspace.path("dst")
        // Registered before anything is made: the workspace cannot remove these names itself.
        defer {
            removeNatively(at: src)
            removeNatively(at: dst)
        }
        let fileName = Support.nonUnicodeName("file")
        let directoryName = Support.nonUnicodeName("sub")
        try workspace.makeFixture(
            at: "src",
            [
                "target.txt": .file(contents: "target contents"),
                "file": .file(contents: "file contents"),
                "sub": [:],
                Support.nameAfterLossyStringConversion(of: fileName): .file(contents: "decoy contents"),
                Support.nameAfterLossyStringConversion(of: directoryName): [:],
            ]
        )
        try workspace.renameNatively("src/sub", to: directoryName)
        try workspace.renameNatively("src/file", to: fileName)
        let innerLink = FilePath(root: nil, [directoryName, Support.nonUnicodeName("up")])
        try makeNativeSymlink(
            at: src.appending(Support.nonUnicodeName("file-link")),
            pointingTo: "target.txt"
        )
        try makeNativeSymlink(
            at: src.appending(Support.nonUnicodeName("dir-link")),
            pointingTo: FilePath(root: nil, [directoryName])
        )
        try makeNativeSymlink(at: src.appending("to-name"), pointingTo: FilePath(root: nil, [fileName]))
        try makeNativeSymlink(at: src.appending(innerLink.components), pointingTo: "../target.txt")
        try makeNativeSymlink(
            at: src.appending(Support.nonUnicodeName("absolute")),
            pointingTo: src.appending(fileName)
        )
        let srcTree = try nativeTree(at: src)
        // The listing holds the names themselves, not their lossy spellings.
        try #require(srcTree[innerLink] != nil)

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try nativeTree(at: dst) == srcTree)

    }

}



// Native access to trees whose names Foundation and the snapshot helpers cannot reach: names that
// are not valid Unicode, names Win32 path parsing would alter, and paths longer than MAX_PATH.
extension FileSystemAPITests.CopyTests.DirectoryNameAndPathCopyTests {

    /// An entry as the platform's own calls list and read it.
    fileprivate enum NativeEntry: Equatable {
        case directory
        case file(contents: String)
        /// A symbolic link (on Windows one to a file) by the target data it stores: the target on
        /// POSIX, the whole reparse data on Windows, which holds the substitute and print names and
        /// the relative flag.
        case symlink(data: [UInt8])
        #if canImport(WinSDK)
        /// A Windows directory symbolic link by its whole reparse data.
        case directorySymlink(data: [UInt8])
        #endif
    }


    /// The entries below the directory at `root`, keyed by their paths relative to it, as native
    /// calls list and read them (through `\\?\` paths on Windows), so every name is exactly the
    /// stored one. Links are not followed.
    private func nativeTree(
        at root: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [FilePath: NativeEntry] {
        #if canImport(WinSDK)
        func open(_ path: FilePath, access: DWORD) throws -> HANDLE {
            let handle = path.withPlatformString {
                CreateFileW(
                    $0,
                    access,
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                    nil,
                    DWORD(OPEN_EXISTING),
                    DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                    nil
                )
            }
            let error = GetLastError()
            return try #require(
                handle == INVALID_HANDLE_VALUE ? nil : handle,
                "Opening \(path) failed with error \(error)",
                sourceLocation: sourceLocation
            )
        }
        #endif
        var tree = [FilePath: NativeEntry]()
        var pendingDirectories = [FilePath()]
        while let directory = pendingDirectories.popLast() {
            let directoryPath = root.appending(directory.components)
            #if canImport(WinSDK)
            var findData = WIN32_FIND_DATAW()
            let findHandle = verbatim(directoryPath).appending("*").withPlatformString {
                FindFirstFileW($0, &findData)
            }
            let findError = GetLastError()
            let search = try #require(
                findHandle == INVALID_HANDLE_VALUE ? nil : findHandle,
                "FindFirstFileW failed with error \(findError)",
                sourceLocation: sourceLocation
            )
            defer { FindClose(search) }
            repeat {
                let name = withUnsafePointer(to: findData.cFileName) {
                    $0.withMemoryRebound(to: WCHAR.self, capacity: Int(MAX_PATH)) {
                        FilePath.Component(platformString: $0)
                    }
                }
                guard let name, name.kind == .regular else { continue }
                let entryPath = verbatim(directoryPath).appending(name)
                let attributes = findData.dwFileAttributes
                let entry: NativeEntry
                if attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
                    try #require(
                        findData.dwReserved0 == DWORD(IO_REPARSE_TAG_SYMLINK),
                        "\(entryPath) is a reparse point other than a symbolic link",
                        sourceLocation: sourceLocation
                    )
                    let handle = try open(entryPath, access: DWORD(FILE_READ_ATTRIBUTES))
                    defer { CloseHandle(handle) }
                    var data = [UInt8](repeating: 0, count: Int(MAXIMUM_REPARSE_DATA_BUFFER_SIZE))
                    var byteCount = DWORD(0)
                    let succeeded = data.withUnsafeMutableBytes {
                        DeviceIoControl(
                            handle,
                            DWORD(FSCTL_GET_REPARSE_POINT),
                            nil,
                            0,
                            $0.baseAddress,
                            DWORD($0.count),
                            &byteCount,
                            nil
                        )
                    }
                    let error = GetLastError()
                    try #require(
                        succeeded,
                        "FSCTL_GET_REPARSE_POINT failed with error \(error)",
                        sourceLocation: sourceLocation
                    )
                    let reparseData = Array(data.prefix(Int(byteCount)))
                    entry = attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
                        ? .directorySymlink(data: reparseData)
                        : .symlink(data: reparseData)
                } else if attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 {
                    entry = .directory
                } else {
                    let handle = try open(entryPath, access: DWORD(GENERIC_READ))
                    defer { CloseHandle(handle) }
                    var contents = [UInt8]()
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while true {
                        var bytesRead = DWORD(0)
                        let succeeded = buffer.withUnsafeMutableBytes {
                            ReadFile(handle, $0.baseAddress, DWORD($0.count), &bytesRead, nil)
                        }
                        let error = GetLastError()
                        try #require(
                            succeeded,
                            "ReadFile failed with error \(error)",
                            sourceLocation: sourceLocation
                        )
                        if bytesRead == 0 { break }
                        contents += buffer[..<Int(bytesRead)]
                    }
                    entry = .file(contents: String(decoding: contents, as: UTF8.self))
                }
                tree[directory.appending(name)] = entry
                if entry == .directory { pendingDirectories.append(directory.appending(name)) }
            } while FindNextFileW(search, &findData)
            #else
            let stream = try #require(
                directoryPath.withPlatformString { opendir($0) },
                "opendir failed with errno \(errno)",
                sourceLocation: sourceLocation
            )
            defer { closedir(stream) }
            while let directoryEntry = readdir(stream) {
                let name = withUnsafePointer(to: directoryEntry.pointee.d_name) {
                    $0.withMemoryRebound(
                        to: CChar.self,
                        capacity: MemoryLayout.size(ofValue: directoryEntry.pointee.d_name)
                    ) { FilePath.Component(platformString: $0) }
                }
                guard let name, name.kind == .regular else { continue }
                let entryPath = directoryPath.appending(name)
                var status = stat()
                let statResult = entryPath.withPlatformString { lstat($0, &status) }
                try #require(
                    statResult == 0,
                    "lstat failed with errno \(errno)",
                    sourceLocation: sourceLocation
                )
                let entry: NativeEntry
                switch status.st_mode & S_IFMT {
                    case S_IFDIR:
                        entry = .directory
                    case S_IFLNK:
                        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
                        let count = entryPath.withPlatformString { pathPointer in
                            buffer.withUnsafeMutableBufferPointer {
                                readlink(pathPointer, $0.baseAddress!, $0.count)
                            }
                        }
                        try #require(
                            count >= 0,
                            "readlink failed with errno \(errno)",
                            sourceLocation: sourceLocation
                        )
                        entry = .symlink(data: buffer[..<count].map { UInt8(bitPattern: $0) })
                    default:
                        let descriptor = entryPath.withPlatformString { open($0, O_RDONLY) }
                        try #require(
                            descriptor >= 0,
                            "open failed with errno \(errno)",
                            sourceLocation: sourceLocation
                        )
                        defer { close(descriptor) }
                        var contents = [UInt8]()
                        var buffer = [UInt8](repeating: 0, count: 4096)
                        while true {
                            let count = buffer.withUnsafeMutableBytes {
                                read(descriptor, $0.baseAddress, $0.count)
                            }
                            try #require(
                                count >= 0,
                                "read failed with errno \(errno)",
                                sourceLocation: sourceLocation
                            )
                            if count == 0 { break }
                            contents += buffer[..<count]
                        }
                        entry = .file(contents: String(decoding: contents, as: UTF8.self))
                }
                tree[directory.appending(name)] = entry
                if entry == .directory { pendingDirectories.append(directory.appending(name)) }
            }
            #endif
        }
        return tree
    }


    /// Makes a symbolic link at `link` to `target` with a native call, so both keep their exact
    /// characters. On Windows it is a directory link when `target` resolves to a directory, as the
    /// fixtures decide.
    private func makeNativeSymlink(
        at link: FilePath,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let resolvedTarget = target.isAbsolute
            ? target
            : link.removingLastComponent().pushing(target).lexicallyNormalized()
        let attributes = verbatim(resolvedTarget).withPlatformString { GetFileAttributesW($0) }
        let targetIsDirectory = attributes != INVALID_FILE_ATTRIBUTES
            && attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
        let flags = DWORD(SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE)
            | (targetIsDirectory ? DWORD(SYMBOLIC_LINK_FLAG_DIRECTORY) : 0)
        let created = verbatim(link).withPlatformString { linkPointer in
            target.withPlatformString { CreateSymbolicLinkW(linkPointer, $0, flags) }
        }
        let error = GetLastError()
        try #require(
            created != 0,
            "CreateSymbolicLinkW failed with error \(error)",
            sourceLocation: sourceLocation
        )
        #else
        let result = link.withPlatformString { linkPointer in
            target.withPlatformString { symlink($0, linkPointer) }
        }
        try #require(result == 0, "symlink failed with errno \(errno)", sourceLocation: sourceLocation)
        #endif
    }


    /// Removes the directory at `path` and everything below it with native calls, which reach the
    /// names the workspace's own removal through Foundation cannot; does nothing when there is no
    /// item. Call it from a `defer` registered before the items the workspace cannot remove are
    /// made.
    private func removeNatively(at path: FilePath) {
        #if canImport(WinSDK)
        let nativePath = verbatim(path)
        #else
        let nativePath = path
        #endif
        guard
            (try? Support.itemExistsNoFollow(at: nativePath)) == true,
            let tree = try? nativeTree(at: path)
        else { return }
        let deepestFirst = tree.sorted { $0.key.components.count > $1.key.components.count }
        for (relativePath, entry) in deepestFirst + [(FilePath(), .directory)] {
            let entryPath = nativePath.appending(relativePath.components)
            #if canImport(WinSDK)
            _ = entryPath.withPlatformString {
                switch entry {
                    case .directory, .directorySymlink: RemoveDirectoryW($0)
                    case .file, .symlink: DeleteFileW($0)
                }
            }
            #else
            _ = entryPath.withPlatformString { entry == .directory ? rmdir($0) : unlink($0) }
            #endif
        }
    }

}



#if canImport(WinSDK)
extension FileSystemAPITests.CopyTests.DirectoryNameAndPathCopyTests {

    /// The `\\?\` form of the absolute path `path`, which Win32 passes on as it is: names keep a
    /// trailing dot or space, and the path may be longer than MAX_PATH.
    private func verbatim(_ path: FilePath) -> FilePath {
        FilePath(root: FilePath.Root(#"\\?\"# + path.root!.string), path.components)
    }


    private func makeNativeDirectory(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let created = verbatim(path).withPlatformString { CreateDirectoryW($0, nil) }
        let error = GetLastError()
        try #require(
            created,
            "CreateDirectoryW failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }


    private func makeNativeFile(
        at path: FilePath,
        contents: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let handle = verbatim(path).withPlatformString {
            CreateFileW(
                $0,
                DWORD(GENERIC_WRITE),
                0,
                nil,
                DWORD(CREATE_NEW),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        let error = GetLastError()
        let file = try #require(
            handle == INVALID_HANDLE_VALUE ? nil : handle,
            "CreateFileW failed with error \(error)",
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(file) }
        var written = DWORD(0)
        let succeeded = Array(contents.utf8).withUnsafeBytes {
            WriteFile(file, $0.baseAddress, DWORD($0.count), &written, nil)
        }
        let writeError = GetLastError()
        try #require(
            succeeded,
            "WriteFile failed with error \(writeError)",
            sourceLocation: sourceLocation
        )
        try #require(written == DWORD(contents.utf8.count), sourceLocation: sourceLocation)
    }


    // Win32 path parsing drops a trailing dot or space from a name, so the fixtures are made and the
    // trees read through `\\?\` paths; the copy makes the entries below the root relative to their
    // parent directory, where a name reaches the file system as listed.
    @Test
    func `Copies entries whose names end with a dot or a space under their own names`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let dst = workspace.path("dst")
        // Registered before such names are made: the workspace cannot remove them itself.
        defer {
            removeNatively(at: src)
            removeNatively(at: dst)
        }
        try makeNativeDirectory(at: src.appending("dot."))
        try makeNativeFile(at: src.appending("dot.").appending("inner."), contents: "inner contents")
        try makeNativeDirectory(at: src.appending("space "))
        try makeNativeFile(at: src.appending("space ").appending("nested"), contents: "nested contents")
        try makeNativeFile(at: src.appending("file."), contents: "file dot contents")
        try makeNativeFile(at: src.appending("file "), contents: "file space contents")
        try Support.writeWindowsAlternateDataStream(
            "data",
            contents: Data("stream contents".utf8),
            at: verbatim(src.appending("dot."))
        )
        let srcTree = try nativeTree(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try nativeTree(at: dst) == srcTree)
        #expect(
            try Support.captureWindowsAlternateDataStreams(at: verbatim(dst.appending("dot.")))
                == ["data": Data("stream contents".utf8)]
        )

    }


    @Test
    func `Copies links whose names end with a dot or a space under their own names`() throws {

        try Support.requireSymlinkCopyAvailable(in: workspace)
        let src = try workspace.makeFixture(
            at: "src",
            [
                "target.txt": .file(contents: "target contents"),
                "dir": [:],
            ]
        )
        let dst = workspace.path("dst")
        // Registered before such names are made: the workspace cannot remove them itself.
        defer {
            removeNatively(at: src)
            removeNatively(at: dst)
        }
        try makeNativeSymlink(at: src.appending("file-link."), pointingTo: "target.txt")
        try makeNativeSymlink(at: src.appending("dir-link "), pointingTo: "dir")
        let srcTree = try nativeTree(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try nativeTree(at: dst) == srcTree)

    }


    // A new destination root is made through an NT path and an existing one opened by its path; the
    // entries below either are reached relative to their parent directory.
    @Test(arguments: [false, true])
    func `Copies a tree between extended-length root paths`(destinationExists: Bool) throws {

        let src = try workspace.makeFixture(
            at: "src",
            [
                "file.txt": .file(contents: "file contents"),
                "sub": [
                    "nested.txt": .file(contents: "nested contents")
                ],
            ]
        )
        let dst = workspace.path("dst")
        if destinationExists {
            try workspace.makeFixture(at: "dst", ["sub": [:]])
        }
        let srcSnapshot = try Support.TreeSnapshot.capture(at: src)

        try fileSystem.copyItem(
            at: verbatim(src),
            to: verbatim(dst),
            options: .init(existingTarget: .overwrite)
        )

        var expectation = Support.TreeExpectation(matching: srcSnapshot, using: .copiedItem)
        if destinationExists {
            try expectation.updatePolicies([
                "": CopyTests.overwrittenExistingDirPolicy,
                "sub": CopyTests.overwrittenExistingDirPolicy,
            ])
        }
        try Support.expectTree(at: dst, matches: expectation)

    }


    // Win32 takes a plain path longer than MAX_PATH only where the process has long paths enabled;
    // the library leaves path forms to the platform, so such roots are given in the `\\?\` form.
    @Test
    func `Copies a tree between extended-length root paths longer than MAX_PATH`() throws {

        let outermost = workspace.root.appending(String(repeating: "a", count: 80))
        // Registered before anything is made: the workspace cannot reach paths this long.
        defer { removeNatively(at: outermost) }
        let middle = outermost.appending(String(repeating: "b", count: 80))
        let container = middle.appending(String(repeating: "c", count: 80))
        let src = container.appending("src")
        let dst = container.appending("dst")
        try makeNativeDirectory(at: outermost)
        try makeNativeDirectory(at: middle)
        try makeNativeDirectory(at: container)
        try makeNativeDirectory(at: src)
        try makeNativeFile(at: src.appending("file.txt"), contents: "file contents")
        try makeNativeDirectory(at: src.appending("sub"))
        try makeNativeFile(at: src.appending("sub").appending("nested.txt"), contents: "nested contents")
        try #require(src.length > Int(MAX_PATH))
        let srcTree = try nativeTree(at: src)

        try fileSystem.copyItem(at: verbatim(src), to: verbatim(dst))

        #expect(try nativeTree(at: dst) == srcTree)

    }


    // Below the root every entry is reached relative to its parent directory, however long its full
    // path is.
    @Test
    func `Copies a tree whose nested paths are longer than MAX_PATH`() throws {

        let src = try workspace.makeDirectory(at: "src")
        let dst = workspace.path("dst")
        // Registered before the nested items are made: the workspace cannot reach paths this long.
        defer {
            removeNatively(at: src)
            removeNatively(at: dst)
        }
        var directory = src
        for index in 0 ..< 4 {
            directory = directory.appending("d\(index)" + String(repeating: "x", count: 58))
            try makeNativeDirectory(at: directory)
        }
        let leaf = directory.appending("leaf.txt")
        try makeNativeFile(at: leaf, contents: "leaf contents")
        try #require(dst.length + leaf.length - src.length > Int(MAX_PATH))
        let srcTree = try nativeTree(at: src)

        try fileSystem.copyItem(at: src, to: dst)

        #expect(try nativeTree(at: dst) == srcTree)

    }

}
#endif
