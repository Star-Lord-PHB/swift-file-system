import PlatformCLib
import CFileSystem
import SystemPackage

import BasicContainers



package struct DirectoryEntryRecursiveEnumerator: ~Copyable {

    package enum Element {
        case entry(DirectoryEntry)
        case leavingDir(FilePath, LowLevelError?)
        case entryError(FilePath, LowLevelError)
        case subTreeError(FilePath, LowLevelError)

        package var path: FilePath {
            switch self {
                case .entry(let entry):          entry.path
                case .leavingDir(let path, _):   path
                case .entryError(let path, _):   path
                case .subTreeError(let path, _): path
            }
        }
    }

    #if canImport(WinSDK)

    private typealias DirStream = InternalFS.WindowsByHandleDirInfoStream
    private var dirStreamStack: UniqueArray<DirStream> = .init()
    private var relativePathStack: FilePath = .init("")
    /// Whether the entry of the directory about to be entered, the last component of `relativePathStack`, was a
    /// reparse point: one whose tag is not a name surrogate, such as a cloud files placeholder, which `FileKind`
    /// classifies as a directory.
    private var enteringDirIsReparsePoint: Bool = false

    #else

    package typealias SystemEntryDataType = dirent
    private typealias DirStream = InternalFS.PosixDirectoryStream
    private var entryStreamStack: UniqueArray<DirStream> = .init()
    private var relativePathStack: FilePath = .init("")

    #endif

    package let rootPath: FilePath
    package let options: FileOperationOptions.DirectoryTraversalOption

    package private(set) var ended: Bool = false

    package var currentDirRelativePath: FilePath { relativePathStack }


    /// The handle of the directory on top of the stack of opened directories, or `nil` before the first call to
    /// ``next(skipCurrentDir:skipDescendants:)`` and after the enumeration has ended.
    ///
    /// The directory on top of the stack is the one that contains the item named by the element last returned: the
    /// entry itself for `.entry` and `.entryError`, the directory left or failed to enter for `.leavingDir` and
    /// `.subTreeError`. A subdirectory just returned as an entry is opened by the next call, so until then this is
    /// still the handle of its parent, while ``currentDirRelativePath`` already ends with its name. A path relative to
    /// this handle therefore names the item of the last element by its name alone, except for the `.` and `..` entries
    /// of `.includeDotEntries`, which a relative open does not resolve on Windows.
    ///
    /// The handle belongs to the enumerator, which reads the directory's entries through it: use it to open items
    /// relative to the directory or to read the directory's metadata, but do not close it or list entries through it,
    /// which would move the enumeration cursor. On Windows it is a synchronous handle with `FILE_LIST_DIRECTORY`,
    /// `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE`; on POSIX it is the descriptor of the directory stream.
    package var stackTopDirHandle: UnsafeUnownedSystemHandle? {
        @_lifetime(borrow self) get {
            // The stream on top is passed to a function rather than chained through the subscript, which Swift 6.2
            // rejects with a spurious exclusivity error
            #if canImport(WinSDK)
            @_lifetime(borrow stream)
            func handle(of stream: borrowing InternalFS.WindowsByHandleDirInfoStream) -> UnsafeUnownedSystemHandle {
                stream.handle.unownedHandle()
            }
            guard !dirStreamStack.isEmpty else { return nil }
            return _overrideLifetime(handle(of: dirStreamStack[dirStreamStack.count - 1]), borrowing: self)
            #else
            func fileDescriptor(of stream: borrowing InternalFS.PosixDirectoryStream) -> CInt {
                stream.fileDescriptor
            }
            guard !entryStreamStack.isEmpty else { return nil }
            let descriptor = fileDescriptor(of: entryStreamStack[entryStreamStack.count - 1])
            return _overrideLifetime(UnsafeUnownedSystemHandle(unsafeRawHandle: descriptor), borrowing: self)
            #endif
        }
    }


    package init(path: FilePath, options: FileOperationOptions.DirectoryTraversalOption = []) {
        self.rootPath = path
        self.options = options
    }


    deinit {
        #if canImport(WinSDK)
        var dirStreamStack = dirStreamStack
        while let stream = dirStreamStack.popLast() {
            try? stream.close()
        }
        #else 
        var entryStreamStack = entryStreamStack
        while let stream = entryStreamStack.popLast() {
            try? stream.close()
        }
        #endif 
    }


    package mutating func next(skipCurrentDir: Bool = false, skipDescendants: Bool = false) throws(LowLevelError) -> Element? {

        guard !ended else { return nil }
    
        do {
            if let entry = try _next(skipCurrentDir: skipCurrentDir, skipDescendants: skipDescendants) {
                return entry
            } else {
                try endIter()
                return nil
            }
        } catch {
            try? endIter()
            throw error
        }

    }


    private mutating func _next(skipCurrentDir: Bool = false, skipDescendants: Bool = false) throws(LowLevelError) -> Element? {

        guard !ended else { return nil }

        var skipCurrentDir = skipCurrentDir
        var skipDescendants = skipDescendants
    
        #if canImport(WinSDK)

        while true {

            let entryName: FilePath
            let entryType: FileKind
            let entryIsReparsePoint: Bool

            if dirStreamStack.count == relativePathStack.components.count + 1 {

                // On Windows, `dirStreamStack` maintains a stack of dir streams corresponding to the current opened directories.
                // Besides the root dir, each opened subdir has its name stored in `relativePathStack`, while the root dir is represented
                // by the `rootPath`. So ideally, the num of opened dir streams should be 1 larger than the num of file names in `relativePathStack`.
                // In this case, the top stream in `dirStreamStack` is the current dir we are traversing.

                // We are not entering a new subdir, so this option is not useful
                skipDescendants = false

                // temporarily pop the stream on stack top for reading the next entry
                guard var dirStream = dirStreamStack.popLast() else { return nil }

                if skipCurrentDir {
                    // Skipping a dir that is already being read means leaving it early, so a `leavingDir` element
                    // is still emitted. (Skipping before the dir is entered at all is a different request and
                    // deliberately emits nothing; see the other branch below.)
                    // Skipping the root ends the whole enumeration: it is never emitted as an entry and its
                    // relative path is empty, so it cannot be named by a `leavingDir` element either.
                    skipCurrentDir = false
                    return try leaveDir(closing: dirStream)
                }

                do {
                    if let nextEntry = try dirStream.next() {
                        entryName = nextEntry.path
                        entryType = nextEntry.kind
                        entryIsReparsePoint = nextEntry.isReparsePoint
                    } else {
                        // Return back to the parent directory
                        return try leaveDir(closing: dirStream)
                    }
                    dirStreamStack.append(dirStream)        // Push it back
                } catch {
                    // if any error occurs, we need to stop traversing this dir and return back to the parent dir
                    // since this is an early return due to error, we also need to include the error in the `leavingDir` element
                    if relativePathStack.isEmpty {
                        // The root dir is never emitted as an entry and its relative path is empty, so it cannot be
                        // named by a `leavingDir` element; failing to read it fails the whole enumeration instead
                        // (the same rule applies on both platforms).
                        throw error
                    }
                    let leavingDirPath = FilePath(root: nil, relativePathStack.components)
                    relativePathStack.removeLastComponent()
                    return .leavingDir(leavingDirPath, error)
                }

            } else {

                assert(
                    dirStreamStack.count == relativePathStack.components.count, 
                    "The number of dir streams and dir names in the stack should be equal when entering a new subdir"
                )

                // However, if the num of opened dir streams is equal to the num of file names in `relativePathStack`, the iterator is trying to
                // enter a new subdir, whose file name is the top file name in `relativePathStack`, but the corresponding dir stream has not been
                // opened yet. In this case, we open a new dir stream for this subdir and push it onto `dirStreamStack`.

                if skipCurrentDir || skipDescendants {
                    // Skipping a dir before its contents have been accessed at all means "do not enter it", so
                    // no `leavingDir` element is emitted for it (unlike the early-leave case in the branch above).
                    if relativePathStack.isEmpty { return nil }
                    relativePathStack.removeLastComponent()
                    skipDescendants = false
                    continue
                }

                do throws(LowLevelError) {
                    let newDirStream: InternalFS.WindowsByHandleDirInfoStream
                    if let dirName = relativePathStack.lastComponent {
                        // A subdirectory is opened by its name relative to its parent.
                        var openOptions = [.directoryFile, .synchronousIONonAlert, .openForBackupIntent] as WindowsNtOpenFlags
                        // A plain directory is opened itself without resolving a reparse point: it is entered because its entry
                        // was listed as a directory, and a link or junction that has replaced it since then lists its own entries
                        // instead of being followed out of the tree.
                        // A reparse point that is still classified as a directory is followed and left to the filter that owns its tag.
                        if !enteringDirIsReparsePoint { openOptions.insert(.openReparsePoint) }
                        let newDirHandle = try dirStreamStack[dirStreamStack.count - 1].handle.reOpen(
                            at: .init(root: nil, CollectionOfOne(dirName)), 
                            withAccess: [.listDirectory, .readAttributes, .synchronize],
                            openOptions: openOptions
                        )
                        newDirStream = .init(unsafeSystemHandle: newDirHandle)
                    } else {
                        // The root is opened by its path, so a link at the root is followed, and then reopened as a
                        // listing handle, which fails a non-directory root with `ERROR_DIRECTORY`
                        let rootHandle = try UnsafeSystemHandle.open(
                            at: rootPath,
                            openOptions: .init(access: .none, platformOpenFlagsDiff: .inserted([.windows.backupSemantics]))
                        )
                        newDirStream = .init(unsafeSystemHandle: try rootHandle.reOpenForDir())
                    }
                    dirStreamStack.append(newDirStream)
                } catch {
                    // fail to enter the subdir
                    if relativePathStack.isEmpty {
                        // the current dir is the root dir, in this case we just stop and fail the entire enumeration
                        throw error
                    }
                    let failedDirPath = FilePath(root: nil, relativePathStack.components)
                    relativePathStack.removeLastComponent()
                    return .subTreeError(failedDirPath, error)
                }

                continue

            }

            guard entryName.root == nil, entryName.components.count == 1, let name = entryName.lastComponent else {
                // a name `FilePath` cannot hold as one component, such as `a:b` written by another system
                preconditionFailure("Directory entry name \(entryName) is not a single path component")
            }
            let path = FilePath(root: nil, relativePathStack.components + CollectionOfOne(name))

            if !options.contains(.includeDotEntries) && name.kind != .regular {
                // '.' and '..' are dropped anyway (kept symmetric with the POSIX branch, where returning
                // early also avoids resolving their type)
                continue
            }

            if entryType == .directory && (name.kind == .regular) {
                // Entering a subdirectory.
                // Push only the name of the subdir onto the `relativePathStack`, then in the next iteration, the corresponding dir
                // stream will be opened
                relativePathStack.append(name)
                enteringDirIsReparsePoint = entryIsReparsePoint
            }

            return DirectoryEntry(path: path, type: entryType).map { .entry($0) }

        }

        #else

        while true {

            errno = 0

            var dirent = dirent()

            if entryStreamStack.count == relativePathStack.components.count + 1 {

                // We are not entering a new subdir, so this option is not useful
                skipDescendants = false

                guard var entryStream = entryStreamStack.popLast() else { return nil }

                if skipCurrentDir {
                    // Skipping a dir that is already being read means leaving it early, so a `leavingDir` element
                    // is still emitted. (Skipping before the dir is entered at all is a different request and
                    // deliberately emits nothing; see the other branch below.)
                    // Skipping the root ends the whole enumeration: it is never emitted as an entry and its
                    // relative path is empty, so it cannot be named by a `leavingDir` element either.
                    skipCurrentDir = false
                    return try leaveDir(closing: entryStream)
                }

                do {
                    if let entry = try entryStream.next() {
                        dirent = entry
                        entryStreamStack.append(entryStream)    // Push it back
                    } else {
                        // Return back to the parent directory
                        return try leaveDir(closing: entryStream)
                    }
                } catch {
                    // if any error occurs, we need to stop traversing this dir and return back to the parent dir
                    // since this is an early return due to error, we also need to include the error in the `leavingDir` element
                    if relativePathStack.isEmpty {
                        // The root dir is never emitted as an entry and its relative path is empty, so it cannot be
                        // named by a `leavingDir` element; failing to read it fails the whole enumeration instead
                        // (the same rule applies on both platforms).
                        throw error
                    }
                    let leavingDirPath = FilePath(root: nil, relativePathStack.components)
                    relativePathStack.removeLastComponent()
                    return .leavingDir(leavingDirPath, error)
                }

            } else {

                // Entering a new subdir

                if skipCurrentDir || skipDescendants {
                    // Skipping a dir before its contents have been accessed at all means "do not enter it", so
                    // no `leavingDir` element is emitted for it (unlike the early-leave case in the branch above).
                    if relativePathStack.isEmpty { return nil }
                    relativePathStack.removeLastComponent()
                    skipDescendants = false
                    continue
                }

                let pathToOpen = rootPath.appending(relativePathStack.components)
                do {
                    entryStreamStack.append(try InternalFS.PosixDirectoryStream(unsafeSystemHandle: .openDir(at: pathToOpen)))
                } catch {
                    // fail to enter the subdir
                    if relativePathStack.isEmpty {
                        // the current dir is the root dir, in this case we just stop and fail the entire enumeration
                        throw error
                    }
                    let failedDirPath = FilePath(root: nil, relativePathStack.components)
                    relativePathStack.removeLastComponent()
                    return .subTreeError(failedDirPath, error)
                }

                continue

            }

            let path = extractPath(from: dirent)
            let name = path.lastComponent!

            if !options.contains(.includeDotEntries) && name.kind != .regular {
                // '.' and '..' are dropped anyway; returning early also avoids resolving their type below
                continue
            }

            var type = extractEntryType(from: dirent)

            if type == .unknown {
                // `d_type` is optional in POSIX: some file systems always report `DT_UNKNOWN`.
                // Fall back to an explicit no-follow stat of the entry itself, otherwise subdirectories
                // would never be recognized and therefore never entered.
                do {
                    type = try InternalFS.type(ofItemAt: rootPath.appending(path.components))
                } catch {
                    // a single unresolvable entry must not fail the whole enumeration
                    return .entryError(path, error)
                }
            }

            if type == .directory && (name.kind == .regular) {
                // Entering a subdirectory.
                // Push only the name of the subdir onto the `relativePathStack`, then in the next iteration, the corresponding dir
                // stream will be opened
                relativePathStack.append(name)
            }
            return DirectoryEntry(path: path, type: type).map { .entry($0) }

        }

        return nil

        #endif

    }


    #if !canImport(WinSDK)

    private func extractPath(from systemEntry: borrowing SystemEntryDataType) -> FilePath {
        let nameLen = withUnsafeBytes(of: systemEntry.d_name) { $0.count }
        let name = withUnsafePointer(to: systemEntry.d_name) { originalPtr in 
            originalPtr.withMemoryRebound(to: CChar.self, capacity: nameLen) { pointer in
                FilePath.Component(platformString: pointer)!
            }
        }
        return FilePath(root: nil, relativePathStack.components + CollectionOfOne(name))
    }


    private func extractEntryType(from systemEntry: borrowing SystemEntryDataType) -> FileKind {
        return switch systemEntry.d_type {
            case .init(DT_REG):     .regular
            case .init(DT_DIR):     .directory
            case .init(DT_LNK):     .symlink
            case .init(DT_SOCK):    .socket
            case .init(DT_BLK):     .block
            case .init(DT_CHR):     .character
            case .init(DT_FIFO):    .fifo
            case .init(DT_UNKNOWN): .unknown
            default:                .unknown
        }
    }
    
    #endif 


    /// Leaves the directory named by `relativePathStack`, whose stream has been popped off the stack: closes the stream
    /// and returns the `.leavingDir` element, carrying the failure to close it if any. Leaving the root ends the
    /// enumeration instead, and a failure to close its stream is thrown.
    private mutating func leaveDir(closing stream: consuming DirStream) throws(LowLevelError) -> Element? {
        let closeError: LowLevelError?
        do {
            try stream.close()
            closeError = nil
        } catch {
            closeError = error
        }
        if relativePathStack.isEmpty {
            if let closeError { throw closeError }
            return nil
        }
        let leavingDirPath = FilePath(root: nil, relativePathStack.components)
        relativePathStack.removeLastComponent()
        return .leavingDir(leavingDirPath, closeError)
    }


    private mutating func _clean() throws(LowLevelError) {

        guard !ended else { return }

        #if canImport(WinSDK)
        
        defer {
            // if any error occurs during closing the dir streams, we still need to continue closing the remaining ones,
            // and in this case, we ignore any further errors
            while let stream = dirStreamStack.popLast() {
                try? stream.close()
            }
        }
        while let stream = dirStreamStack.popLast() {
            try stream.close()
        }

        #else

        defer {
            // if any error occurs during closing the dir streams, we still need to continue closing the remaining ones,
            // and in this case, we ignore any further errors
            while let stream = entryStreamStack.popLast() {
                try? stream.close()
            }
        }
        while let stream = entryStreamStack.popLast() {
            try stream.close()
        }

        #endif

    }


    private mutating func endIter() throws(LowLevelError) {
        #if canImport(WinSDK)
        defer {
            dirStreamStack.removeAll()
        }
        #endif
        defer {
            ended = true
        }
        try _clean()
    }

}
