import PlatformCLib
import SystemPackage
import FileSystemCore



extension FileSystem {

    public func removeItem(at path: FilePath) throws(PlatformError) {

        var handler = RecursiveRemoveItemHandler(path: path)
        while handler.next() == .paused {}

        if let firstError = handler.firstError {
            throw firstError
        }

    }

}



/// Removes the item at a path and, for a directory, everything under it, a step at a time.
///
/// The root is removed by its path: it is tried first as a file or an empty directory, listed by its path when it is
/// a directory that is not empty, and removed by its path again once its contents are gone. Everything under it is
/// removed by its name relative to its parent directory, through the handle the enumerator holds for that directory,
/// so the path of the root is not resolved again for each entry.
package struct RecursiveRemoveItemHandler: ~Copyable {

    package enum StepResult: Equatable, Sendable {
        case completed, paused
    }


    package let rootPath: FilePath
    var enumerator: DirectoryEntryRecursiveEnumerator? = nil
    var notDeletableDepth: Int = -1
    var currentDepth: Int = 0
    package let cancellationToken: CancellationToken
    package private(set) var firstError: PlatformError? = nil
    package private(set) var completed: Bool = false
    #if canImport(WinSDK)
    /// Whether the volume deletes with POSIX semantics, read when the first entry is deleted.
    var volumeSupportsPosixDelete: Bool? = nil
    #endif

    package init(path: FilePath, cancellationToken: CancellationToken = .init()) {
        self.rootPath = path
        self.cancellationToken = cancellationToken
    }


    package mutating func next() -> StepResult {

        defer {
            precondition(notDeletableDepth <= currentDepth, "notDeletableDepth should never be greater than currentDepth") 
        }

        guard !completed else { return .completed }

        if cancellationToken.isCancelled {
            completed = true
            firstError = .init(error: firstError ?? CancellationError(), kind: .cancelled, operation: .remove(rootPath))
            return .completed
        }

        do throws(PlatformError) {

            if enumerator == nil {

                do {
                    try InternalFS.remove(itemAt: rootPath)
                    completed = true
                    return .completed
                } catch let error where error.kind != .notEmptyDirectory {
                    completed = true
                    throw PlatformError(lowLevelError: error, operation: .remove(rootPath))
                } catch {
                    // do nothing
                }
                
                self.enumerator = DirectoryEntryRecursiveEnumerator(path: rootPath)

            }

            let enumerationResult = Result { () throws(LowLevelError) in 
                try enumerator!.next() 
            }

            let enumerationElement: DirectoryEntryRecursiveEnumerator.Element

            switch enumerationResult {
                case .failure(let err):
                    completed = true
                    throw .init(lowLevelError: err, operation: .remove(rootPath))
                case .success(.none):
                    completed = true
                    if notDeletableDepth < 0 {
                        do {
                            try InternalFS.rmdir(at: rootPath)
                        } catch let error where error.kind == .notFound {
                            // do nothing
                        } catch {
                            throw .init(lowLevelError: error, operation: .remove(rootPath))
                        }
                    }
                    return .completed
                case .success(.some(let e)):
                    enumerationElement = e
            }

            switch enumerationElement {
                case .entry(let entry) where entry.type == .directory:
                    currentDepth += 1
                case .entry(let entry):
                    try remove(entryAt: entry.path, kind: entry.type.generalType, enumerationError: nil)
                case .entryError(let path, let error):
                    try remove(entryAt: path, kind: nil, enumerationError: error)
                case .leavingDir(let path, let enumerationErr), .subTreeError(let path, let enumerationErr as LowLevelError?):
                    currentDepth -= 1
                    defer {
                        notDeletableDepth = min(notDeletableDepth, currentDepth)
                    }
                    if currentDepth + 1 > notDeletableDepth {
                        try remove(entryAt: path, kind: .directory, enumerationError: enumerationErr)
                    }
            }

        } catch {
            if firstError == nil {
                firstError = error
            }
        }

        return completed ? .completed : .paused

    }


    /// Removes the entry the enumerator returned last, at `relativePath` under the root, by its name in the directory
    /// on top of the enumerator's stack, which contains it. An entry that is gone already is not an error.
    ///
    /// `kind` is the kind the entry was listed with, `.directory` for a directory the enumeration has left or failed to
    /// enter, and `nil` for an entry whose kind could not be read.
    fileprivate mutating func remove(
        entryAt relativePath: FilePath, 
        kind: FileKind.GeneralType?, 
        enumerationError: LowLevelError?
    ) throws(PlatformError) {
        guard let name = relativePath.lastComponent else {
            preconditionFailure("An entry under the root has a name")
        }
        do throws(LowLevelError) {
            switch enumerator {
                case .some(let enumerator):
                    #if canImport(WinSDK)
                    try Self.removeEntry(
                        named: name, 
                        kind: kind, 
                        in: enumerator.stackTopDirHandle!, 
                        volumeSupportsPosixDelete: &volumeSupportsPosixDelete
                    )
                    #else
                    try Self.removeEntry(named: name, kind: kind, in: enumerator.stackTopDirHandle!)
                    #endif
                case .none:
                    preconditionFailure("An entry is removed only while the enumeration is running")
            }
        } catch let error where error.kind == .notFound {
            // do nothing
        } catch {
            notDeletableDepth = currentDepth
            throw .init(lowLevelError: enumerationError ?? error, operation: .remove(rootPath.appending(relativePath.components)))
        }
    }


    #if canImport(WinSDK)

    /// Deletes the entry `name` of the directory `dirHandle` through a handle of its own. The entry itself is opened,
    /// a link or junction included, and an entry whose reparse point is not a name surrogate, such as a cloud files
    /// placeholder, is handed to the filter that owns its tag, or deleted as it is when no filter handles the tag, as
    /// `DeleteFileW` and `RemoveDirectoryW` do. Where the two functions close the first handle and open the entry by
    /// its name again, this reopens it from the first handle, and deletes through the first handle when no filter
    /// handles the tag. The entry is deleted with POSIX semantics where the volume supports them, so that its name is
    /// gone once the handle is closed even while other handles to it stay open. The READONLY attribute still fails the
    /// deletion with `ERROR_ACCESS_DENIED`, as it fails the two functions.
    ///
    /// Unlike `RemoveDirectoryW`, a volume mount point is deleted without removing the mount point through the
    /// mount manager first, which leaves the count of mount points the mount manager keeps for the volume too high
    /// until a query for the volume's paths finds this one missing.
    private static func removeEntry(
        named name: FilePath.Component,
        kind: FileKind.GeneralType?,
        in dirHandle: UnsafeUnownedSystemHandle,
        volumeSupportsPosixDelete: inout Bool?
    ) throws(LowLevelError) {

        // `.openForBackupIntent` is consistent with `DeleteFileW` and `RemoveDirectoryW`, which open the entry with it.
        var openOptions = [.openReparsePoint, .openForBackupIntent] as WindowsNtOpenFlags
        if kind == .directory { openOptions.insert(.directoryFile) }
        var handle = try dirHandle.reOpen(
            at: FilePath(root: nil, components: name), 
            withAccess: [.delete, .readAttributes], 
            openOptions: openOptions
        )

        // FAT volumes cannot report the tag (`ERROR_INVALID_PARAMETER`) and have no reparse points, so an entry whose
        // tag cannot be read is deleted through this handle.
        var tagInfo = _FILE_ATTRIBUTE_TAG_INFO()
        let tagRead = GetFileInformationByHandleEx(
            handle.unsafeRawHandle, FileAttributeTagInfo, &tagInfo, DWORD(MemoryLayout<_FILE_ATTRIBUTE_TAG_INFO>.size)
        )
        if tagRead,
            let tag = FileKind(windowsFileAttributes: tagInfo.FileAttributes, reparseTag: tagInfo.ReparseTag).windowsReparseTag,
            !tag.isNameSurrogate {
            do {
                handle = try handle.reOpen(withAccess: .delete, openOptions: openOptions.subtracting(.openReparsePoint))
            } catch where error.systemCode?.rawValue == DWORD(ERROR_CANT_ACCESS_FILE) {
                // No filter handles the tag, so the entry is deleted through the handle already open.
            }
        }

        if volumeSupportsPosixDelete == nil {
            volumeSupportsPosixDelete = handle.volumeSupportPosixUnlinkRename()
        }

        if volumeSupportsPosixDelete == true {
            try handle.posixSemanticUnlink(ignoringReadOnlyAttribute: false)
        } else {
            try handle.unlink()
        }

        try handle.close()

    }

    #else

    /// Removes the entry `name` of the directory `dirHandle` with `unlinkat(2)`. An entry of unknown kind (`nil`) is
    /// removed as a non-directory, then, when the system answers that it is a directory, as an empty directory,
    /// keeping the first error when it is not a directory after all, as `remove(3)` removes a path on Linux.
    private static func removeEntry(
        named name: FilePath.Component,
        kind: FileKind.GeneralType?,
        in dirHandle: UnsafeUnownedSystemHandle
    ) throws(LowLevelError) {

        let relativePath = FilePath(root: nil, components: name)

        switch kind {
            case .directory?:
                try InternalFS.unlinkat(dir: dirHandle, relativePath: relativePath, removeDir: true)
            case .some:
                try InternalFS.unlinkat(dir: dirHandle, relativePath: relativePath)
            case nil:
                do {
                    try InternalFS.unlinkat(dir: dirHandle, relativePath: relativePath)
                } catch let unlinkError where unlinkError.systemCode == .isADirectory || unlinkError.systemCode == .operationNotPermitted {
                    // Linux answers `EISDIR` for a directory, Darwin and the BSDs `EPERM`.
                    do {
                        try InternalFS.unlinkat(dir: dirHandle, relativePath: relativePath, removeDir: true)
                    } catch let rmdirError where rmdirError.kind == .notADirectory {
                        throw unlinkError
                    }
                }
        }

    }

    #endif

}
