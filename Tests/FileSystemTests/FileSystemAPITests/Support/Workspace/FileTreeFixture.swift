import Foundation
import PlatformCLib
import SystemPackage
import Testing

/// A declarative fixture used to create a file or an entire directory tree.
extension FileSystemTestSupport {

    indirect enum Fixture: ExpressibleByDictionaryLiteral {

        case file(contents: Data = Data())
        case symlink(target: FilePath)
        case directory([FilePath.Component: Fixture])

        init(dictionaryLiteral elements: (FilePath.Component, Fixture)...) {
            self = .directory(Dictionary(uniqueKeysWithValues: elements))
        }

        static func file(contents: String) -> Fixture {
            .file(contents: Data(contents.utf8))
        }

    }

}

// Every item these APIs make gets its creation and modification time from the workspace clock
// (see `nextItemTimes()`); so do missing parent directories they make along the way. A directory
// that already existed keeps its access, modification and creation time when it gains an entry.
// The APIs fail instead of replacing or reusing an existing item.
extension FileSystemTestSupport.Workspace {

    @discardableResult
    func makeFile(
        at itemPath: FilePath,
        contents: Data = Data(),
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let absolutePath = path(itemPath)
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            try contents.write(to: URL(filePath: absolutePath.string))
        }
        return absolutePath
    }

    @discardableResult
    func makeFile(
        at itemPath: String,
        contents: Data = Data(),
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeFile(at: FilePath(itemPath), contents: contents, sourceLocation: sourceLocation)
    }

    @discardableResult
    func makeFile(
        at itemPath: FilePath,
        contents: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeFile(at: itemPath, contents: Data(contents.utf8), sourceLocation: sourceLocation)
    }

    @discardableResult
    func makeFile(
        at itemPath: String,
        contents: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeFile(at: FilePath(itemPath), contents: Data(contents.utf8), sourceLocation: sourceLocation)
    }

    @discardableResult
    func makeDirectory(
        at itemPath: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let absolutePath = path(itemPath)
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            try FileManager.default.createDirectory(
                at: URL(filePath: absolutePath.string),
                withIntermediateDirectories: false
            )
        }
        return absolutePath
    }

    @discardableResult
    func makeDirectory(
        at itemPath: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeDirectory(at: FilePath(itemPath), sourceLocation: sourceLocation)
    }

    @discardableResult
    func makeSymlink(
        at itemPath: FilePath,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let absolutePath = path(itemPath)
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            #if canImport(WinSDK)
            try Self.createWindowsSymlink(at: absolutePath, pointingTo: target, sourceLocation: sourceLocation)
            #else
            try FileManager.default.createSymbolicLink(
                atPath: absolutePath.string,
                withDestinationPath: target.string
            )
            #endif
        }
        return absolutePath
    }

    #if canImport(WinSDK)
    /// Foundation (Swift 6.4 and later) stores absolute targets with a `\\?\` prefix, so the
    /// link is created with native APIs to keep `target` verbatim, with the flags Foundation passes.
    private static func createWindowsSymlink(
        at link: FilePath,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation
    ) throws {
        let resolvedTarget = target.isAbsolute ? target : link.removingLastComponent().pushing(target)
        let attributes = resolvedTarget.withPlatformString { GetFileAttributesW($0) }
        let targetIsDirectory = attributes != INVALID_FILE_ATTRIBUTES
            && attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
        let flags = DWORD(SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE)
            | (targetIsDirectory ? DWORD(SYMBOLIC_LINK_FLAG_DIRECTORY) : 0)
        let created = link.withPlatformString { linkPointer in
            target.withPlatformString { targetPointer in
                CreateSymbolicLinkW(linkPointer, targetPointer, flags)
            }
        }
        let error = GetLastError()
        try #require(created != 0, "CreateSymbolicLinkW failed with \(error)", sourceLocation: sourceLocation)
    }
    #endif

    @discardableResult
    func makeSymlink(
        at itemPath: String,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeSymlink(at: FilePath(itemPath), pointingTo: target, sourceLocation: sourceLocation)
    }

    #if !canImport(WinSDK)
    /// Makes a FIFO, or cancels the test where the environment does not allow one there: EACCES
    /// and EPERM (Android's SELinux policy denies the adb shell domain creating FIFOs under
    /// `/data/local/tmp`).
    @discardableResult
    func makeFifo(
        at itemPath: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let absolutePath = path(itemPath)
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            guard absolutePath.withPlatformString({ mkfifo($0, 0o644) }) != 0 else { return }
            let error = errno
            try #require(
                error == EACCES || error == EPERM,
                "mkfifo failed with errno \(error)",
                sourceLocation: sourceLocation
            )
            try Test.cancel(
                "Creating a FIFO is not permitted here (errno \(error))",
                sourceLocation: sourceLocation
            )
        }
        return absolutePath
    }
    #endif

    #if os(Linux) || os(Android)
    /// Makes a Unix domain socket item by binding a socket to the path and closing it, which leaves the item with no
    /// listener. Cancels the test where the path does not fit in `sun_path`, or where the environment does not allow
    /// binding there: EACCES and EPERM.
    @discardableResult
    func makeUnixSocket(
        at itemPath: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let absolutePath = path(itemPath)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = absolutePath.string.utf8CString
        let fits = withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            guard pathBytes.count <= buffer.count else { return false }
            pathBytes.withUnsafeBytes { buffer.copyMemory(from: $0) }
            return true
        }
        if !fits {
            try Test.cancel(
                "The socket path does not fit in sun_path: \(absolutePath)",
                sourceLocation: sourceLocation
            )
        }
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            #if canImport(Glibc)
            let socketType = Int32(SOCK_STREAM.rawValue)
            #else
            // Musl and Bionic define SOCK_STREAM as a plain integer macro.
            let socketType = SOCK_STREAM
            #endif
            let descriptor = socket(AF_UNIX, socketType, 0)
            try #require(descriptor >= 0, "socket failed with errno \(errno)", sourceLocation: sourceLocation)
            defer { close(descriptor) }
            let result = withUnsafePointer(to: address) { addressPointer in
                addressPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result != 0 else { return }
            let error = errno
            try #require(
                error == EACCES || error == EPERM,
                "bind failed with errno \(error)",
                sourceLocation: sourceLocation
            )
            try Test.cancel(
                "Binding a Unix domain socket is not permitted here (errno \(error))",
                sourceLocation: sourceLocation
            )
        }
        return absolutePath
    }
    #endif

    #if canImport(WinSDK)
    /// Makes a junction to `target` with `FileSystemTestSupport.makeWindowsJunction`.
    @discardableResult
    func makeJunction(
        at itemPath: FilePath,
        pointingTo target: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        let absolutePath = path(itemPath)
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            try FileSystemTestSupport.makeWindowsJunction(
                at: absolutePath,
                pointingTo: target,
                sourceLocation: sourceLocation
            )
        }
        return absolutePath
    }
    #endif

    /// Makes the fixture's files and directories in name order, then its symbolic links, so that a
    /// link on Windows is made after its target and takes the target's kind.
    @discardableResult
    func makeFixture(
        at itemPath: FilePath,
        _ fixture: FileSystemTestSupport.Fixture,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        var symlinks: [(at: FilePath, target: FilePath)] = []
        try createFixture(at: itemPath, fixture, deferringSymlinksTo: &symlinks, sourceLocation: sourceLocation)
        for symlink in symlinks {
            try makeSymlink(at: symlink.at, pointingTo: symlink.target, sourceLocation: sourceLocation)
        }
        return path(itemPath)
    }

    @discardableResult
    func makeFixture(
        at itemPath: String,
        _ fixture: FileSystemTestSupport.Fixture,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeFixture(at: FilePath(itemPath), fixture, sourceLocation: sourceLocation)
    }

    private func createFixture(
        at itemPath: FilePath,
        _ fixture: FileSystemTestSupport.Fixture,
        deferringSymlinksTo symlinks: inout [(at: FilePath, target: FilePath)],
        sourceLocation: SourceLocation
    ) throws {
        switch fixture {
        case .file(let contents):
            try makeFile(at: itemPath, contents: contents, sourceLocation: sourceLocation)

        case .symlink(let target):
            symlinks.append((itemPath, target))

        case .directory(let entries):
            try makeDirectory(at: itemPath, sourceLocation: sourceLocation)
            // Sorted, so that the clock gives siblings the same times on every run.
            for (name, child) in entries.sorted(by: { $0.key.string < $1.key.string }) {
                try createFixture(
                    at: itemPath.appending(name),
                    child,
                    deferringSymlinksTo: &symlinks,
                    sourceLocation: sourceLocation
                )
            }
        }
    }

    /// Runs `create` to make the item at `absolutePath`, after making its missing parent
    /// directories, and gives each new item the next workspace clock times.
    ///
    /// Adding an entry pushes a directory's modification time (and on Windows its access time) to
    /// the present, so the existing directory that gains the first new entry gets its access and
    /// modification time back afterwards.
    private func createItem(
        at absolutePath: FilePath,
        sourceLocation: SourceLocation,
        _ create: () throws -> Void
    ) throws {
        let exists = try FileSystemTestSupport.itemExistsNoFollow(at: absolutePath)
        try #require(!exists, "An item already exists at \(absolutePath)", sourceLocation: sourceLocation)
        var newDirectories: [FilePath] = []
        var container = absolutePath.removingLastComponent()
        while try !FileSystemTestSupport.itemExistsNoFollow(at: container) {
            newDirectories.insert(container, at: 0)
            container.removeLastComponent()
        }
        let containerTimes = try FileSystemTestSupport.ItemMetadata.Times.capture(
            at: container,
            sourceLocation: sourceLocation
        )

        if let innermost = newDirectories.last {
            try FileManager.default.createDirectory(
                at: URL(filePath: innermost.string),
                withIntermediateDirectories: true
            )
        }
        try create()

        for directory in newDirectories {
            let times = nextItemTimes()
            try FileSystemTestSupport.writeTimes(
                creation: times.creation,
                access: nil,
                modification: times.modification,
                at: directory,
                sourceLocation: sourceLocation
            )
        }
        let times = nextItemTimes()
        try FileSystemTestSupport.writeTimes(
            creation: times.creation,
            access: nil,
            modification: times.modification,
            at: absolutePath,
            sourceLocation: sourceLocation
        )
        try FileSystemTestSupport.writeTimes(
            creation: nil,
            access: containerTimes.access,
            modification: containerTimes.modification,
            at: container,
            sourceLocation: sourceLocation
        )
    }

}

extension FileSystemTestSupport.Workspace {

    /// Creates a file of exactly `byteCount` bytes whose contents differ from block to block.
    ///
    /// The file is written in `largeFileBlockSize` blocks. Each block has its own fill byte and
    /// every 4 KiB page starts with its page index, so a copy that drops, repeats or reorders a
    /// block, or stops short of the end, differs from the source in a byte-for-byte comparison.
    @discardableResult
    func makeLargeFile(
        at itemPath: FilePath,
        byteCount: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        precondition(byteCount >= 0)
        let absolutePath = path(itemPath)
        try createItem(at: absolutePath, sourceLocation: sourceLocation) {
            let url = URL(filePath: absolutePath.string)
            try Data().write(to: url)
            let handle = try FileHandle(forWritingTo: url)
            var offset = 0
            while offset < byteCount {
                let blockIndex = offset / Self.largeFileBlockSize
                let length = min(Self.largeFileBlockSize, byteCount - offset)
                try handle.write(contentsOf: Self.largeFileBlock(index: blockIndex, length: length))
                offset += length
            }
            try handle.close()
        }
        return absolutePath
    }

    @discardableResult
    func makeLargeFile(
        at itemPath: String,
        byteCount: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        try makeLargeFile(at: FilePath(itemPath), byteCount: byteCount, sourceLocation: sourceLocation)
    }

    static let largeFileBlockSize = 1 << 20

    /// The contents of block `index` of a large file, truncated to `length` bytes.
    static func largeFileBlock(index: Int, length: Int) -> Data {
        precondition(length >= 0 && length <= largeFileBlockSize)
        // An odd multiplier keeps the fill bytes of the first 256 blocks distinct, and the offset
        // keeps block 0 away from all zeros.
        var block = Data(repeating: UInt8(truncatingIfNeeded: index &* 37 &+ 11), count: length)
        let pageSize = 4096
        let firstPageIndex = index * (largeFileBlockSize / pageSize)
        for pageOffset in stride(from: 0, to: length, by: pageSize) {
            let pageIndex = firstPageIndex + pageOffset / pageSize
            for byteIndex in 0 ..< min(4, length - pageOffset) {
                block[pageOffset + byteIndex] = UInt8(truncatingIfNeeded: pageIndex >> (8 * byteIndex))
            }
        }
        return block
    }

}
