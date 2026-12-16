import PlatformCLib
import CFileSystem
import SystemPackage



extension InternalFS {

    #if !canImport(WinSDK)

    fileprivate static func fdopendir(for handle: consuming UnsafeSystemHandle) throws(LowLevelError) -> OpaquePointer {
        let dirStream = PlatformCLib.fdopendir(handle.unsafeRawHandle)
        guard let dirStream else {
            try LowLevelError.assertError()
        }
        // The directory stream owns the descriptor from now on
        _ = handle.take()
        return .init(UnsafeRawPointer(dirStream))
    }


    fileprivate static func readdir(from dirStream: OpaquePointer) throws(LowLevelError) -> UnsafePointer<dirent>? {

        errno = 0

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        let dirStream = UnsafeMutablePointer<DIR>(dirStream)
        #endif

        guard let dirEntryPtr = PlatformCLib.readdir(dirStream) else {
            try LowLevelError.check()
            return nil
        }

        return .init(dirEntryPtr)

    }


    fileprivate static func closedir(_ dirStream: OpaquePointer) throws(LowLevelError) {

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        let dirStream = UnsafeMutablePointer<DIR>(dirStream)
        #endif 

        try execThrowingCFunction {
            PlatformCLib.closedir(dirStream)
        }

    }


    fileprivate static func dirfd(of dirStream: OpaquePointer) -> CInt {

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        let dirStream = UnsafeMutablePointer<DIR>(dirStream)
        #endif 

        return PlatformCLib.dirfd(dirStream)

    }

    package struct PosixDirectoryStream: ~Copyable {

        package struct RawEntry: ~Escapable {

            /// The entry in the stream's buffer, which the next read or closing the stream reuses.
            package let ptr: UnsafeUnownedPointer<dirent>

            package var name: FilePath.Component {
                // `d_name` is a NUL-terminated array of `CChar`
                .init(platformString: UnsafeRawPointer(ptr.pointer(to: \.d_name).unsafeRawPtr).assumingMemoryBound(to: CChar.self))!
            }

            /// The kind reported by `d_type`, which is `.unknown` on a file system that does not report it.
            package var kind: FileKind {
                switch ptr.pointer(to: \.d_type).pointee {
                    case .init(DT_REG):     .regular
                    case .init(DT_DIR):     .directory
                    case .init(DT_LNK):     .symlink
                    case .init(DT_SOCK):    .socket
                    case .init(DT_BLK):     .block
                    case .init(DT_CHR):     .character
                    case .init(DT_FIFO):    .fifo
                    default:                .unknown
                } as FileKind
            }

        }

        private var dirStream: OpaquePointer

        package init(unsafeSystemHandle: consuming UnsafeSystemHandle) throws(LowLevelError) {
            let rawStream = try fdopendir(for: unsafeSystemHandle)
            self.dirStream = .init(UnsafeRawPointer(rawStream))
        }

        deinit {
            try? closedir(dirStream)
        }

        /// The descriptor the entries are read from, which this stream owns. Its file offset is the enumeration
        /// cursor: listing through the descriptor elsewhere moves the cursor under the stream.
        package var handle: UnsafeUnownedSystemHandle {
            @_lifetime(borrow self) get {
                _overrideLifetime(.init(unsafeRawHandle: dirfd(of: dirStream)), borrowing: self)
            }
        }

        /// Reads the next entry, or returns `nil` at the end of the directory.
        package mutating func next() throws(LowLevelError) -> RawEntry? {
            guard let entryPtr = try readdir(from: dirStream) else { return nil }
            return .init(ptr: .init(unownedPointer: entryPtr))
        }

        package consuming func close() throws(LowLevelError) {
            let rawStream = self.dirStream
            discard self
            try closedir(rawStream)
        }

    }

    #endif

}



extension InternalFS {

    #if canImport(WinSDK)

    package struct WindowsByHandleDirInfoStream: ~Copyable {

        package struct RawEntry: ~Escapable {

            package let ptr: UnsafeUnownedPointer<_FILE_FULL_DIR_INFO>

            package var path: FilePath {
                // The name is not NUL-terminated and `FileNameLength` counts bytes
                let nameLength = Int(ptr.pointer(to: \.FileNameLength).pointee) / MemoryLayout<WCHAR>.size
                return UnsafeRawPointer(ptr.pointer(to: \.FileName).unsafeRawPtr)
                    .withMemoryRebound(to: WCHAR.self, capacity: nameLength) { wcharPtr in
                        withUnsafeTemporaryAllocation(of: WCHAR.self, capacity: nameLength + 1) { buffer in
                            buffer.baseAddress!.initialize(from: wcharPtr, count: nameLength)
                            (buffer.baseAddress! + nameLength).initialize(to: 0)
                            return FilePath(platformString: buffer.baseAddress!)
                        }
                    }
            }

            /// The kind of the entry, or `nil` for a reparse point listed without its tag, which may be a link or a
            /// junction: its kind has to be read from the item itself.
            package var kind: FileKind? {
                let attributes = ptr.pointer(to: \.FileAttributes).pointee
                guard isReparsePoint else { return .init(windowsFileAttributes: attributes, reparseTag: 0) }
                // For a reparse point `EaSize` holds the tag instead (MS-FSCC, FileFullDirectoryInformation),
                // which is what `FindFirstFileW` reports as `dwReserved0`
                let reparseTag = ptr.pointer(to: \.EaSize).pointee
                // The listing comes from the index of the directory, where NTFS can hold 0 for the tag of an item that
                // has one. Some of the links Windows creates for itself are listed like this, such as
                // `C:\Documents and Settings`. So a tag of 0 is taken as unreliable, and the caller has to read the kind
                // from the item itself.
                guard reparseTag != 0 else { return nil }
                return .init(windowsFileAttributes: attributes, reparseTag: reparseTag)
            }

            package var isReparsePoint: Bool {
                let attributes = ptr.pointer(to: \.FileAttributes).pointee
                return attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0
            }

        }

        /// The handle the entries are read from: a synchronous directory handle with `FILE_LIST_DIRECTORY`, such as one
        /// from ``UnsafeSystemHandle/reOpenForDir()``. Its file object holds the enumeration cursor, which this stream
        /// owns: listing through the handle elsewhere moves the cursor under the stream.
        package let handle: UnsafeSystemHandle
        private let buffer: UnsafeOwnedMutableRawBufferPointer = .swiftAllocate(
            byteCount: 64 * 1024, 
            alignment: MemoryLayout<_FILE_FULL_DIR_INFO>.alignment
        )
        private var currentPtr: UnsafeRawPointer? = nil

        package init(unsafeSystemHandle: consuming UnsafeSystemHandle) {
            self.handle = unsafeSystemHandle
        }

        package consuming func close() throws(LowLevelError) {
            try handle.close()
        }


        /// Reads the next entry, or returns `nil` at the end of the directory.
        ///
        /// The entry's name is returned as a relative path. It is a single component, except for a name that `FilePath`
        /// parses otherwise, such as `a:b` written to the volume by another system. `isReparsePoint` is set for every
        /// reparse point, also for one whose tag `kind` does not reflect: a cloud files placeholder directory, for
        /// instance, has the kind of a directory.
        ///
        /// A directory may have no entry at all, not even `.` and `..`: an empty FAT volume root has none.
        package mutating func next() throws(LowLevelError) -> RawEntry? {

            if let currentPtr, case let nextOffset = currentPtr.load(as: ULONG.self), nextOffset > 0 {

                self.currentPtr = currentPtr.advanced(by: Int(nextOffset))

            } else {

                let restarting = currentPtr == nil
                guard GetFileInformationByHandleEx(
                    handle.unsafeRawHandle, 
                    restarting ? FileFullDirectoryRestartInfo : FileFullDirectoryInfo, 
                    buffer.baseAddress!.unsafeRawPtr, 
                    DWORD(buffer.byteCount)
                ) else {
                    let error = GetLastError()
                    // a scan that finds no entry at all reports STATUS_NO_SUCH_FILE rather than STATUS_NO_MORE_FILES
                    if error == ERROR_NO_MORE_FILES || (restarting && error == ERROR_FILE_NOT_FOUND) {
                        return nil
                    }
                    throw LowLevelError(rawSystemCode: error)!
                }

                currentPtr = .init(buffer.baseAddress!.unsafeRawPtr)

            }

            return .init(ptr: .init(unownedPointer: currentPtr!.assumingMemoryBound(to: _FILE_FULL_DIR_INFO.self)))

        }

    }

    #endif 

}
