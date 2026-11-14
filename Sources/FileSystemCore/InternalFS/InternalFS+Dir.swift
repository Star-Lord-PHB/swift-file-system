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


    fileprivate static func readdir(from dirStream: OpaquePointer) throws(LowLevelError) -> dirent? {

        errno = 0

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        let dirStream = UnsafeMutablePointer<DIR>(dirStream)
        #endif 

        guard let dirEntryPtr = PlatformCLib.readdir(dirStream) else {
            try LowLevelError.check()
            return nil
        }

        return dirEntryPtr.move()  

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

        private var dirStream: OpaquePointer

        package init(unsafeSystemHandle: consuming UnsafeSystemHandle) throws(LowLevelError) {
            let rawStream = try fdopendir(for: unsafeSystemHandle)
            self.dirStream = .init(UnsafeRawPointer(rawStream))
        }

        deinit {
            try? closedir(dirStream)
        }

        package var fileDescriptor: CInt {
            dirfd(of: dirStream)
        }

        package mutating func next() throws(LowLevelError) -> dirent? {
            return try readdir(from: dirStream)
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

            package var kind: FileKind {
                let attributes = ptr.pointer(to: \.FileAttributes).pointee
                let isReparsePoint = attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0
                // For a reparse point `EaSize` holds the tag instead (MS-FSCC, FileFullDirectoryInformation),
                // which is what `FindFirstFileW` reports as `dwReserved0`
                return .init(
                    windowsFileAttributes: attributes,
                    reparseTag: isReparsePoint ? ptr.pointer(to: \.EaSize).pointee : 0
                )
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
