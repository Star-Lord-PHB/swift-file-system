#if canImport(WinSDK)
import PlatformCLib
#endif
import SystemPackage
import Testing
import SwiftFileSystem



extension RecursiveSequenceAPITests {

    @Suite("Traversal")
    struct TraversalTests {

        typealias Support = RecursiveSequenceAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension RecursiveSequenceAPITests.TraversalTests {

    struct RecursiveContents {

        var entries = Set<DirectoryEntry>()
        var leavingDirectories = Set<FilePath>()

    }


    func entry(
        _ path: FilePath,
        type: FileKind.GeneralType,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> DirectoryEntry {
        try #require(
            DirectoryEntry(path: path, type: type),
            sourceLocation: sourceLocation
        )
    }


    func recursiveContents(
        from elements: [DirectoryEntryRecursiveSequenceElement]
    ) throws -> RecursiveContents {
        var contents = RecursiveContents()

        for element in elements {
            switch element {
            case .entry(let entry):
                contents.entries.insert(entry.withoutTypeDetails)

            case .leavingDir(let path, nil):
                contents.leavingDirectories.insert(path)

            case .leavingDir(_, let error?),
                 .entryError(_, let error),
                 .subTreeError(_, let error):
                throw error
            }
        }

        return contents
    }


    func expectRecursiveDirContents(
        _ contents: RecursiveContents,
        entries expectedEntries: Set<DirectoryEntry>,
        leavingDirectories expectedLeavingDirectories: Set<FilePath>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(contents.entries == expectedEntries, sourceLocation: sourceLocation)
        #expect(
            contents.leavingDirectories == expectedLeavingDirectories,
            sourceLocation: sourceLocation
        )
    }


    func firstIndex(
        ofEntryAt path: FilePath,
        in elements: [DirectoryEntryRecursiveSequenceElement]
    ) -> Int? {
        elements.firstIndex { element in
            if case .entry(let entry) = element { entry.path == path } else { false }
        }
    }


    func firstIndex(
        ofLeavingDirAt path: FilePath,
        in elements: [DirectoryEntryRecursiveSequenceElement]
    ) -> Int? {
        elements.firstIndex { element in
            if case .leavingDir(let dirPath, nil) = element { dirPath == path } else { false }
        }
    }

}



extension RecursiveSequenceAPITests.TraversalTests {

    @Test
    func `Visits the complete tree with leaving-directory markers`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents"),
                "subdir": [
                    "nested": .file(contents: "nested contents"),
                    "nested-dir": [
                        "deep": .file(contents: "deep contents")
                    ]
                ],
                "file-link": .symlink(target: "file"),
                "dir-link": .symlink(target: "subdir"),
                "dangling-link": .symlink(target: "missing")
            ]
        )

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let elements = try sequence.map(\.self)
        let contents = try recursiveContents(from: elements)

        expectRecursiveDirContents(
            contents,
            entries: [
                try entry("file", type: .regular),
                try entry("subdir", type: .directory),
                try entry("subdir/nested", type: .regular),
                try entry("subdir/nested-dir", type: .directory),
                try entry("subdir/nested-dir/deep", type: .regular),
                try entry("file-link", type: .symlink),
                try entry("dir-link", type: .symlink),
                try entry("dangling-link", type: .symlink)
            ],
            leavingDirectories: [
                "subdir",
                "subdir/nested-dir"
            ]
        )

    }


    @Test
    func `Emits a directory before its children and its leaving marker after them`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents"),
                "subdir": [
                    "nested": .file(contents: "nested contents"),
                    "nested-dir": [
                        "deep": .file(contents: "deep contents")
                    ]
                ]
            ]
        )

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let elements = try sequence.map(\.self)

        let subdir = try #require(firstIndex(ofEntryAt: "subdir", in: elements))
        let nested = try #require(firstIndex(ofEntryAt: "subdir/nested", in: elements))
        let nestedDir = try #require(firstIndex(ofEntryAt: "subdir/nested-dir", in: elements))
        let deep = try #require(firstIndex(ofEntryAt: "subdir/nested-dir/deep", in: elements))
        let leavingSubdir = try #require(firstIndex(ofLeavingDirAt: "subdir", in: elements))
        let leavingNestedDir = try #require(
            firstIndex(ofLeavingDirAt: "subdir/nested-dir", in: elements)
        )

        #expect(subdir < nested)
        #expect(subdir < nestedDir)
        #expect(nestedDir < deep)
        #expect(deep < leavingNestedDir)
        #expect(leavingNestedDir < leavingSubdir)

    }


    @Test
    func `Include-dot-entries adds dot entries of every visited directory`() throws {

        let path = try workspace.makeFixture(
            at: "directory",
            [
                "file": .file(contents: "contents"),
                "subdir": [
                    "nested": .file(contents: "nested contents")
                ]
            ]
        )

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path, options: .includeDotEntries)
        let elements = try sequence.map(\.self)
        let contents = try recursiveContents(from: elements)

        expectRecursiveDirContents(
            contents,
            entries: [
                try entry(".", type: .directory),
                try entry("..", type: .directory),
                try entry("file", type: .regular),
                try entry("subdir", type: .directory),
                try entry("subdir/.", type: .directory),
                try entry("subdir/..", type: .directory),
                try entry("subdir/nested", type: .regular)
            ],
            leavingDirectories: [
                "subdir"
            ]
        )

    }


    @Test
    func `Directory symlink root traverses its target`() throws {

        let target = try workspace.makeFixture(
            at: "target",
            [
                "file": .file(contents: "contents"),
                "subdir": [
                    "nested": .file(contents: "nested contents")
                ]
            ]
        )
        let link = try workspace.makeSymlink(at: "link", pointingTo: target)

        let sequence = DirectoryEntryRecursiveSequence(dirAt: link)
        let elements = try sequence.map(\.self)
        let contents = try recursiveContents(from: elements)

        expectRecursiveDirContents(
            contents,
            entries: [
                try entry("file", type: .regular),
                try entry("subdir", type: .directory),
                try entry("subdir/nested", type: .regular)
            ],
            leavingDirectories: [
                "subdir"
            ]
        )

    }


    @Test
    func `Empty directory yields no elements`() throws {

        let path = try workspace.makeDirectory(at: "empty")

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let elements = try sequence.map(\.self)

        #expect(elements.isEmpty)

    }


    // The sibling carries the name a lossy `String` conversion would produce, so descending into
    // it instead of the named directory cannot go unnoticed.
    @Test
    func `Enters a directory whose name is not valid Unicode`() throws {

        try Support.requireNonUnicodeNamesAvailable(in: workspace.root)
        let name = Support.nonUnicodeName("subdir")
        let sibling = Support.nameAfterLossyStringConversion(of: name)
        let path = try workspace.makeFixture(
            at: "directory",
            [
                "staging": ["nested": .file(contents: "nested contents")],
                sibling: ["other": .file(contents: "other contents")],
            ]
        )
        try workspace.renameNatively("directory/staging", to: name)

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let elements = try sequence.map(\.self)
        let contents = try recursiveContents(from: elements)

        let directory = FilePath(root: nil, [name])
        let siblingDirectory = FilePath(root: nil, [sibling])
        expectRecursiveDirContents(
            contents,
            entries: [
                try entry(directory, type: .directory),
                try entry(directory.appending("nested"), type: .regular),
                try entry(siblingDirectory, type: .directory),
                try entry(siblingDirectory.appending("other"), type: .regular)
            ],
            leavingDirectories: [
                directory,
                siblingDirectory
            ]
        )

    }


    // Win32 path parsing drops a trailing dot or space from a name; Windows enters a subdirectory by its name relative
    // to its parent instead of by a path, so the name reaches the file system as listed.
    @Test(arguments: ["dot.", "space "] as [FilePath.Component])
    func `Enters a directory whose name ends with a dot or a space`(name: FilePath.Component) throws {

        let path = try workspace.makeDirectory(at: "directory")
        let directory = path.appending(name)
        let file = directory.appending("inner")

        #if canImport(WinSDK)
        // Through `\\?\` paths, which Win32 passes on as they are; the workspace cannot remove such items itself, so
        // the removal is registered before anything is made
        func verbatim(_ path: FilePath) -> String { #"\\?\"# + path.string }
        defer {
            _ = verbatim(file).withCString(encodedAs: UTF16.self) { DeleteFileW($0) }
            _ = verbatim(directory).withCString(encodedAs: UTF16.self) { RemoveDirectoryW($0) }
        }
        let created = verbatim(directory).withCString(encodedAs: UTF16.self) { CreateDirectoryW($0, nil) }
        try #require(created, "CreateDirectoryW failed with \(GetLastError())")
        let fileHandle = verbatim(file).withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_WRITE), 0, nil, DWORD(CREATE_NEW), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        try #require(fileHandle != INVALID_HANDLE_VALUE, "CreateFileW failed with \(GetLastError())")
        CloseHandle(fileHandle)
        #else
        try workspace.makeDirectory(at: directory)
        try workspace.makeFile(at: file)
        #endif

        let sequence = DirectoryEntryRecursiveSequence(dirAt: path)
        let contents = try recursiveContents(from: sequence.map(\.self))

        let entryPath = FilePath(root: nil, [name])
        expectRecursiveDirContents(
            contents,
            entries: [
                try entry(entryPath, type: .directory),
                try entry(entryPath.appending("inner"), type: .regular)
            ],
            leavingDirectories: [entryPath]
        )

    }

}
