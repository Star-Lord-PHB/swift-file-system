import PlatformCLib
import SystemPackage 



package struct DirectoryEntryDirectEnumerator: ~Copyable {

    #if canImport(WinSDK)
    private var dirStream: InternalFS.WindowsByHandleDirInfoStream?
    package let rootPath: FilePath
    #else
    private var dirStream: InternalFS.PosixDirectoryStream?
    package let rootPath: FilePath
    #endif


    package private(set) var ended: Bool = false
    package let options: FileOperationOptions.DirectoryTraversalOption


    package init(
        unsafeSystemHandle: consuming UnsafeSystemHandle, 
        path: FilePath, 
        options: FileOperationOptions.DirectoryTraversalOption
    ) throws(LowLevelError) {

        self.options = options

        #if canImport(WinSDK)
        self.rootPath = path
        self.dirStream = .init(unsafeSystemHandle: unsafeSystemHandle)
        #else
        self.rootPath = path
        self.dirStream = try .init(unsafeSystemHandle: unsafeSystemHandle)
        #endif

    }


    package mutating func next() throws(LowLevelError) -> DirectoryEntry? {
        
        guard !ended else { return nil }
    
        do {
            if let entry = try _next() {
                return entry
            } else {
                try endEnumeration()
                return nil
            }
        } catch {
            try? endEnumeration()
            throw error
        }

    }


    private mutating func _next() throws(LowLevelError) -> DirectoryEntry? {
        #if canImport(WinSDK)
        while true {
            let entryPath: FilePath
            var entryType: FileKind
            do {
                // The entry borrows the stream, so it is read out before the stream's handle is used
                guard let entry = try dirStream?.next() else { return nil }
                entryPath = entry.path
                entryType = entry.kind
            }
            let isDotEntry = entryPath.lastComponent?.kind != .regular
            if isDotEntry && !options.contains(.includeDotEntries) { continue }
            if entryType.windowsReparseTag?.rawValue == 0 {
                // The listing comes from the index of the directory, where NTFS can hold 0 for the tag of an item that has
                // one. So a tag of 0 is taken as unreliable, and the kind is read from the item itself.
                if isDotEntry {
                    // A relative open does not resolve `.` and `..`, which are directories
                    entryType = .init(.directory)
                } else if let dirHandle = dirStream?.handle.unownedHandle() {
                    entryType = (try? InternalFS.getInfo(forDescendantAt: entryPath, inDir: dirHandle, followSymlink: false).type) ?? entryType
                }
            }
            return .init(path: entryPath, type: entryType)
        }
        #else
        while true {
            let entryName: FilePath
            var entryType: FileKind
            do {
                // The entry borrows the stream, so it is read out before the stream's descriptor is used
                guard let entry = try dirStream?.next() else { return nil }
                entryName = .init(root: nil, components: entry.name)
                entryType = entry.kind
            }
            if entryType == .unknown, let dirHandle = dirStream?.handle {
                entryType = (try? InternalFS.getInfo(forDescendantAt: entryName, inDir: dirHandle, followSymlink: false).type) ?? .init(.unknown)
            }
            if !options.contains(.includeDotEntries) && entryName.lastComponent?.kind != .regular { continue }
            return .init(path: entryName, type: entryType)
        }
        #endif
    }


    private mutating func _clean() throws(LowLevelError) {

        guard !ended else { return }

        #if canImport(WinSDK)
        
        try dirStream.take()?.close()

        #else

        try dirStream.take()?.close()

        #endif

    }


    private mutating func endEnumeration() throws(LowLevelError) {
        defer {
            ended = true
        }
        try _clean()
    }

}
