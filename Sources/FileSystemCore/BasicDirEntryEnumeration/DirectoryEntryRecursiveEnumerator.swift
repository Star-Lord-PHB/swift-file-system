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

    package struct DirEntering {
        package let name: FilePath.Component?
        #if canImport(WinSDK)
        package let isReparsePoint: Bool
        #endif
    }

    #if canImport(WinSDK)

    private typealias DirStream = InternalFS.WindowsByHandleDirInfoStream
    private var dirStreamStack: UniqueArray<DirStream> = .init()
    private var relativePathStack: FilePath = .init("")

    #else

    private typealias DirStream = InternalFS.PosixDirectoryStream
    private var dirStreamStack: UniqueArray<DirStream> = .init()
    private var relativePathStack: FilePath = .init("")

    #endif

    package let rootPath: FilePath
    package let options: FileOperationOptions.DirectoryTraversalOption
    package let delayStreamClose: Bool

    package private(set) var ended: Bool = false

    package private(set) var dirEntering: DirEntering? = nil

    private var _delayedStream: DirStream? = nil
    package var delayedStreamHandle: UnsafeUnownedSystemHandle? {
        @_lifetime(borrow self) get {
            #if canImport(WinSDK)
            return switch _delayedStream {
                case .some(let stream): stream.handle.unownedHandle()
                case .none: nil
            }
            #else
            return switch _delayedStream {
                case .some(let stream): stream.handle
                case .none: nil
            }
            #endif
        }
    }

    package var currentDirRelativePath: FilePath { relativePathStack }
    package var currentDepth: Int { dirStreamStack.count }


    /// The handle of the directory on top of the stack of opened directories, or `nil` before the first call to
    /// ``next(skipCurrentDir:skipDescendants:)`` and after the enumeration has ended.
    ///
    /// The directory on top of the stack is the one that contains the item named by the element last returned: the
    /// entry itself for `.entry` and `.entryError`, the directory left or failed to enter for `.leavingDir` and
    /// `.subTreeError`. A subdirectory just returned as an entry is opened by the next call, so until then this is
    /// still the handle of its parent, as ``currentDirRelativePath`` is still the path of its parent (``dirEntering``
    /// names it). A path relative to this handle therefore names the item of the last element by its name alone,
    /// except for the `.` and `..` entries of `.includeDotEntries`, which a relative open does not resolve on Windows.
    ///
    /// The handle belongs to the enumerator, which reads the directory's entries through it: use it to open items
    /// relative to the directory or to read the directory's metadata, but do not close it or list entries through it,
    /// which would move the enumeration cursor. On Windows it is a synchronous handle with `FILE_LIST_DIRECTORY`,
    /// `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE`; on POSIX it is the descriptor of the directory stream.
    package var stackTopDirHandle: UnsafeUnownedSystemHandle? {
        @_lifetime(borrow self) get {
            #if canImport(WinSDK)
            @_lifetime(borrow stream)
            func handle(of stream: borrowing InternalFS.WindowsByHandleDirInfoStream) -> UnsafeUnownedSystemHandle {
                stream.handle.unownedHandle()
            }
            guard !dirStreamStack.isEmpty else { return nil }
            return _overrideLifetime(handle(of: dirStreamStack[dirStreamStack.count - 1]), borrowing: self)
            #else
            @_lifetime(borrow stream)
            func handle(of stream: borrowing InternalFS.PosixDirectoryStream) -> UnsafeUnownedSystemHandle {
                stream.handle
            }
            guard !dirStreamStack.isEmpty else { return nil }
            return _overrideLifetime(handle(of: dirStreamStack[dirStreamStack.count - 1]), borrowing: self)
            #endif
        }
    }


    package init(path: FilePath, options: FileOperationOptions.DirectoryTraversalOption = [], delayStreamClose: Bool = false) {
        self.rootPath = path
        self.options = options
        self.delayStreamClose = delayStreamClose
        #if canImport(WinSDK)
        self.dirEntering = .init(name: nil, isReparsePoint: true)
        #else
        self.dirEntering = .init(name: nil)
        #endif
    }


    deinit {
        #if canImport(WinSDK)
        var dirStreamStack = dirStreamStack
        while let stream = dirStreamStack.popLast() {
            try? stream.close()
        }
        #else 
        var dirStreamStack = dirStreamStack
        while let stream = dirStreamStack.popLast() {
            try? stream.close()
        }
        #endif 
    }


    #if canImport(WinSDK)

    private func openDir(name: FilePath.Component?, isReparsePoint: Bool) throws(LowLevelError) -> UnsafeSystemHandle {
        if let name {
            // A subdirectory is opened by its name relative to its parent.
            var openOptions = [.directoryFile, .synchronousIONonAlert, .openForBackupIntent] as WindowsNtOpenFlags
            // A plain directory is opened itself without resolving a reparse point: it is entered because its entry
            // was listed as a directory, and a link or junction that has replaced it since then lists its own entries
            // instead of being followed out of the tree.
            // A reparse point that is still classified as a directory is followed and left to the filter that owns its tag,
            // unless it was listed without its tag: that one is entered itself as well.
            if !isReparsePoint { openOptions.insert(.openReparsePoint) }
            return try stackTopDirHandle!.reOpen(
                at: .init(root: nil, components: name), 
                withAccess: [.listDirectory, .readAttributes, .synchronize],
                openOptions: openOptions
            )
        } else {
            // The root is opened by its path, so a link at the root is followed, and then reopened as a
            // listing handle, which fails a non-directory root with `ERROR_DIRECTORY`
            return try UnsafeSystemHandle.open(
                at: rootPath,
                openOptions: .init(access: .minimal, flags: .windows.backupSemantics)
            )
            .reOpenForDir()
        }
    }

    private mutating func registerDirToEnter(name: FilePath.Component?, isReparsePoint: Bool) {
        dirEntering = .init(name: name, isReparsePoint: isReparsePoint)
    }

    #else
    
    private func openDir(name: FilePath.Component?) throws(LowLevelError) -> UnsafeSystemHandle {
        if let dirName = name {
            // A subdirectory is opened by its name relative to its parent, without following a symbolic
            // link: it is entered because its entry was listed as a directory, and a link that has replaced it
            // since then fails to open instead of being followed out of the tree.
            return try self.stackTopDirHandle!.openDescendant(
                at: .init(root: nil, components: dirName),
                options: .init(access: .readOnly, flags: [.posix.directory, .posix.noFollow])
            )
        } else {
            // The root is opened by its path, so a link at the root is followed
            return try UnsafeSystemHandle.openDir(at: rootPath)
        }
    }

    private mutating func registerDirToEnter(name: FilePath.Component?) {
        dirEntering = .init(name: name)
    }

    #endif


    private mutating func enterDir() throws(LowLevelError) {
        guard let dir = dirEntering.take() else {
            preconditionFailure("No dir to enter")
        }
        let dirName = dir.name
        #if canImport(WinSDK)
        try dirStreamStack.append(.init(unsafeSystemHandle: openDir(name: dirName, isReparsePoint: dir.isReparsePoint)))
        #else
        try dirStreamStack.append(.init(unsafeSystemHandle: openDir(name: dirName)))
        #endif
        if let dirName {
            relativePathStack.append(dirName)
        }
    }


    package mutating func closeDelayedClosingStream() throws(LowLevelError) {
        guard let stream = _delayedStream.take() else { return }
        try stream.close()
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

        _delayedStream = nil

        guard !ended else { return nil }

        var skipCurrentDir = skipCurrentDir
        var skipDescendants = skipDescendants
    
        #if canImport(WinSDK)

        while true {

            let entryName: FilePath
            var entryType: FileKind

            if dirEntering == nil {

                // On Windows, `dirStreamStack` maintains a stack of dir streams corresponding to the current opened directories.
                // Besides the root dir, each opened subdir has its name stored in `relativePathStack`, so the num of opened dir
                // streams is 1 larger than the num of file names in `relativePathStack`, and the top stream in `dirStreamStack`
                // is the current dir we are traversing.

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

                var nextEntryName: FilePath? = nil
                var nextEntryType: FileKind? = nil
                do {
                    if let nextEntry = try dirStream.next() {
                        nextEntryName = nextEntry.path
                        nextEntryType = nextEntry.kind
                    }
                } catch {
                    // if any error occurs, we need to stop traversing this dir and return back to the parent dir
                    // since this is an early return due to error, we also need to include the error in the `leavingDir` element
                    if delayStreamClose {
                        _delayedStream = .some(dirStream)
                    }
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

                if let nextEntryName, let nextEntryType {
                    entryName = nextEntryName
                    entryType = nextEntryType
                    dirStreamStack.append(dirStream)        // Push it back
                } else {
                    // Return back to the parent directory
                    return try leaveDir(closing: dirStream)
                }

            } else {

                // The dir registered in `dirEntering` is entered: its dir stream is opened (the root dir, which has no name, by
                // its path, a subdir relative to the top stream) and pushed onto `dirStreamStack`, and a subdir's name onto
                // `relativePathStack`.

                let dirNameEntering = switch dirEntering {
                    case .some(let dir): dir.name
                    case .none: preconditionFailure("No dir to enter")
                }

                if skipCurrentDir || skipDescendants {
                    // Skipping a dir before its contents have been accessed at all means "do not enter it", so
                    // no `leavingDir` element is emitted for it (unlike the early-leave case in the branch above).
                    dirEntering = nil
                    if dirNameEntering == nil { return nil }
                    skipDescendants = false
                    continue
                }

                do throws(LowLevelError) {
                    try enterDir()
                } catch {
                    // fail to enter the subdir
                    guard let dirNameEntering else {
                        precondition(self.relativePathStack.isEmpty, "current relative path stack should be empty when entering root dir")
                        // the current dir is the root dir, in this case we just stop and fail the entire enumeration
                        throw error
                    }
                    return .subTreeError(relativePathStack.appending(dirNameEntering), error)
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

            var entryIsReparsePoint = entryType.windowsReparseTag != nil

            if entryType.windowsReparseTag?.rawValue == 0 {
                // The listing comes from the index of the directory, where NTFS can hold 0 for the tag of an item that has
                // one. So a tag of 0 is taken as unreliable, and the kind is read from the item itself: it may be a link
                // or a junction, which must not be followed, or a directory to enter.
                if name.kind == .regular {
                    do {
                        entryType = try InternalFS.getInfo(
                            forDescendantAt: entryName, 
                            inDir: stackTopDirHandle!, 
                            followSymlink: false
                        ).type
                    } catch {
                        // a single unresolvable entry must not fail the whole enumeration
                        return .entryError(path, error)
                    }
                } else {
                    // A relative open does not resolve `.` and `..`, which are directories
                    entryType = .init(.directory)
                }
                // If it is a directory after all, it is entered itself, like a plain directory, so that it is never followed
                entryIsReparsePoint = false
            }

            if entryType == .directory && (name.kind == .regular) {
                // Entering a subdirectory.
                registerDirToEnter(name: name, isReparsePoint: entryIsReparsePoint)
            }

            return DirectoryEntry(path: path, type: entryType).map { .entry($0) }

        }

        #else

        while true {

            let entryName: FilePath.Component
            var entryType: FileKind

            if dirEntering == nil {

                // We are not entering a new subdir, so this option is not useful
                skipDescendants = false

                guard var entryStream = dirStreamStack.popLast() else { return nil }

                if skipCurrentDir {
                    // Skipping a dir that is already being read means leaving it early, so a `leavingDir` element
                    // is still emitted. (Skipping before the dir is entered at all is a different request and
                    // deliberately emits nothing; see the other branch below.)
                    // Skipping the root ends the whole enumeration: it is never emitted as an entry and its
                    // relative path is empty, so it cannot be named by a `leavingDir` element either.
                    skipCurrentDir = false
                    return try leaveDir(closing: entryStream)
                }

                var nextEntryName: FilePath.Component? = nil
                var nextEntryType: FileKind? = nil
                do {
                    if let nextEntry = try entryStream.next() {
                        nextEntryName = nextEntry.name
                        nextEntryType = nextEntry.kind
                    }
                } catch {
                    // if any error occurs, we need to stop traversing this dir and return back to the parent dir
                    // since this is an early return due to error, we also need to include the error in the `leavingDir` element
                    if delayStreamClose {
                        _delayedStream = .some(entryStream)
                    }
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

                if let nextEntryName, let nextEntryType {
                    entryName = nextEntryName
                    entryType = nextEntryType
                    dirStreamStack.append(entryStream)        // Push it back
                } else {
                    // Return back to the parent directory
                    return try leaveDir(closing: entryStream)
                }

            } else {

                // Entering a new subdir

                let dirNameEntering = switch dirEntering {
                    case .some(let dir): dir.name
                    case .none: preconditionFailure("No dir to enter")
                }

                if skipCurrentDir || skipDescendants {
                    // Skipping a dir before its contents have been accessed at all means "do not enter it", so
                    // no `leavingDir` element is emitted for it (unlike the early-leave case in the branch above).
                    dirEntering = nil
                    if dirNameEntering == nil { return nil }
                    skipDescendants = false
                    continue
                }

                do throws(LowLevelError) {
                    try enterDir()
                } catch {
                    // fail to enter the subdir
                    guard let dirNameEntering else {
                        precondition(self.relativePathStack.isEmpty, "current relative path stack should be empty when entering root dir")
                        // the current dir is the root dir, in this case we just stop and fail the entire enumeration
                        throw error
                    }
                    return .subTreeError(relativePathStack.appending(dirNameEntering), error)
                }

                continue

            }

            let path = FilePath(root: nil, relativePathStack.components + CollectionOfOne(entryName))

            if !options.contains(.includeDotEntries) && entryName.kind != .regular {
                // '.' and '..' are dropped anyway; returning early also avoids resolving their type below
                continue
            }

            if entryType == .unknown {
                // `d_type` is optional in POSIX: some file systems always report `DT_UNKNOWN`.
                // Fall back to an explicit no-follow stat of the entry itself, otherwise subdirectories
                // would never be recognized and therefore never entered.
                do {
                    entryType = try InternalFS.getInfo(
                        forDescendantAt: .init(root: nil, components: entryName), 
                        inDir: stackTopDirHandle!, 
                        followSymlink: false
                    ).type
                } catch {
                    // a single unresolvable entry must not fail the whole enumeration
                    return .entryError(path, error)
                }
            }

            if entryType == .directory && (entryName.kind == .regular) {
                // Entering a subdirectory.
                // Only register the subdir in `dirEntering`: the next call opens its dir stream and pushes its name onto
                // `relativePathStack`, unless it is skipped first
                registerDirToEnter(name: entryName)
            }
            return DirectoryEntry(path: path, type: entryType).map { .entry($0) }

        }

        return nil

        #endif

    }


    /// Leaves the directory named by `relativePathStack`, whose stream has been popped off the stack: closes the stream,
    /// or keeps it for ``closeDelayedClosingStream()`` with `delayStreamClose`, and returns the `.leavingDir` element,
    /// carrying the failure to close it if any. Leaving the root ends the enumeration instead, and a failure to close
    /// its stream is thrown.
    private mutating func leaveDir(closing stream: consuming DirStream) throws(LowLevelError) -> Element? {
        let closeError: LowLevelError?
        do {
            if delayStreamClose {
                _delayedStream = .some(stream)
            } else {
                try stream.close()
            }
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
            while let stream = dirStreamStack.popLast() {
                try? stream.close()
            }
        }
        while let stream = dirStreamStack.popLast() {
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
