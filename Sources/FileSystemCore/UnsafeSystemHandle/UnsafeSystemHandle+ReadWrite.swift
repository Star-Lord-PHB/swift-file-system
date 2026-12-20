import SystemPackage
import PlatformCLib



extension UnsafeSystemHandle {

    /// The native whence of ``seek(offset:whence:)``.
    ///
    /// The raw value goes to the system unchanged. On POSIX platforms it is the `whence` argument of `lseek`, and on
    /// Windows it is the `dwMoveMethod` argument of `SetFilePointerEx`. A value that the system doesn't support fails
    /// with the system's error.
    ///
    /// - Seealso: [lseek][posix-lseek]
    /// - Seealso: [SetFilePointerEx function][setfilepointerex]
    ///
    /// [posix-lseek]: https://pubs.opengroup.org/onlinepubs/9799919799/functions/lseek.html
    /// [setfilepointerex]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-setfilepointerex
    public struct PlatformSeekWhence: RawRepresentable, Sendable, Hashable {

        #if canImport(WinSDK)
        /// The type of the native whence on the current platform.
        public typealias RawValue = DWORD
        #else
        /// The type of the native whence on the current platform.
        public typealias RawValue = CInt
        #endif

        /// The native whence.
        public let rawValue: RawValue

        /// Creates a whence from a native whence.
        public init(rawValue: RawValue) {
            self.rawValue = rawValue
        }

        /// Seek relative to the beginning of the file (`SEEK_SET`, `FILE_BEGIN`).
        public static var beginning: Self {
            #if canImport(WinSDK)
            return .init(rawValue: DWORD(FILE_BEGIN))
            #else
            return .init(rawValue: SEEK_SET)
            #endif
        }

        /// Seek relative to the current position in the file (`SEEK_CUR`, `FILE_CURRENT`).
        public static var current: Self {
            #if canImport(WinSDK)
            return .init(rawValue: DWORD(FILE_CURRENT))
            #else
            return .init(rawValue: SEEK_CUR)
            #endif
        }

        /// Seek relative to the end of the file (`SEEK_END`, `FILE_END`).
        public static var end: Self {
            #if canImport(WinSDK)
            return .init(rawValue: DWORD(FILE_END))
            #else
            return .init(rawValue: SEEK_END)
            #endif
        }

        #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)
        /// Seek to the start of the next data region at or after the offset (`SEEK_DATA`).
        ///
        /// On macOS, HFS+ volumes fail this seek with ``PlatformErrorKind/unsupported``.
        public static var nextData: Self {
            #if os(Linux) || os(Android)
            // glibc and older Bionic declare SEEK_DATA only for _GNU_SOURCE. The value is kernel ABI (<linux/fs.h>).
            return .init(rawValue: 3)
            #else
            return .init(rawValue: SEEK_DATA)
            #endif
        }

        /// Seek to the start of the next hole at or after the offset (`SEEK_HOLE`).
        ///
        /// On macOS, HFS+ volumes fail this seek with ``PlatformErrorKind/unsupported``.
        public static var nextHole: Self {
            #if os(Linux) || os(Android)
            // glibc and older Bionic declare SEEK_HOLE only for _GNU_SOURCE. The value is kernel ABI (<linux/fs.h>).
            return .init(rawValue: 4)
            #else
            return .init(rawValue: SEEK_HOLE)
            #endif
        }
        #endif
    }


    /// Moves the file pointer of this handle as `whence` directs.
    /// - Parameters:
    ///   - offset: For `.beginning`, `.current` and `.end`, the signed distance from that point to the new position.
    ///     For `.nextData` and `.nextHole`, the position that the search starts at.
    ///   - whence: The native whence, which goes to the system unchanged. Defaults to `.beginning`.
    /// - Returns: The new offset of the file pointer from the beginning of the file.
    @discardableResult
    public func seek(offset: Int64, whence: PlatformSeekWhence = .beginning) throws(LowLevelError) -> Int64 {

        #if canImport(WinSDK)

        var newOffset = LARGE_INTEGER()
        
        try execThrowingCFunction {
            SetFilePointerEx(unsafeRawHandle, LARGE_INTEGER(QuadPart: offset), &newOffset, whence.rawValue)
        } onError: { () throws(LowLevelError) in
            let error = LowLevelError.fromLastError()
            switch error?.systemCode {
                case .negativeSeek: throw error!.overridingKind(.invalidInput)
                default: throw error ?? .unknown
            }
        }

        return newOffset.QuadPart

        #else 

        let newOffset = lseek(self.unsafeRawHandle, off_t(offset), whence.rawValue)
        guard newOffset >= 0 else {
            // File systems that can't look for data or holes, such as HFS+, report ENOTTY. Classify it here,
            // retaining the native code and leaving the general POSIX error mapping unchanged.
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode?.rawValue == ENOTTY ? error.overridingKind(.unsupported) : error
        }

        return Int64(newOffset)

        #endif 

    }


    /// Return the current offset of the file pointer of this handle.
    public func tell() throws(LowLevelError) -> Int64 {
        return try self.seek(offset: 0, whence: .current)
    }


    /// Reads data from the file handle at the current file pointer position into the provided buffer.
    /// - Parameter buffer: The buffer to receive the data read from the file handle.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func read(into buffer: UnsafeMutableRawBufferPointer) throws(LowLevelError) -> Int64 {

        let lengthToRead = buffer.count

        #if canImport(WinSDK)

        var bytesRead = 0 as DWORD

        try execThrowingCFunction {
            ReadFile(unsafeRawHandle, buffer.baseAddress, DWORD(lengthToRead), &bytesRead, nil)
        }

        return Int64(bytesRead)

        #else 

        let bytesRead = PlatformCLib.read(self.unsafeRawHandle, buffer.baseAddress, lengthToRead)
        guard bytesRead >= 0 else {
            try LowLevelError.assertError()
        }

        return Int64(bytesRead)

        #endif

    }
    
    
    /// Reads data from the file handle at the current file pointer position into the provided buffer.
    /// - Parameter buffer: The buffer to receive the data read from the file handle.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func read(into buffer: UnsafeMutableRawBufferPointer.SubSequence) throws(LowLevelError) -> Int64 {
        return try self.read(into: .init(rebasing: buffer))
    }
    
    
    /// Reads data from the file handle at the current file pointer position into the provided buffer.
    /// - Parameter buffer: The buffer to receive the data read from the file handle.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func read(into buffer: inout MutableRawSpan) throws(LowLevelError) -> Int64 {
        return try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
            try self.read(into: ptr)
        }
    }


    /// Reads data from the file handle at the current file pointer position into the provided buffer.
    /// - Parameter buffer: The buffer to receive the data read from the file handle.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func read(into buffer: consuming MutableRawSpan) throws(LowLevelError) -> Int64 {
        return try self.read(into: &buffer)
    }


    /// Reads data from the file handle at the specified offset into the provided buffer
    /// - Parameters:
    ///   - buffer: The buffer to receive the data read from the file handle.
    ///   - offset: The offset relative to the beginning of the file to read from.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` at or beyond the EOF will read nothing and return 0 on Posix, but will throw
    ///         `.handleEOF` on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func pread(into buffer: UnsafeMutableRawBufferPointer, from offset: Int64) throws(LowLevelError) -> Int64 {

        let lengthToRead = buffer.count

        #if canImport(WinSDK)

        var overlapped = OVERLAPPED()
        overlapped.Offset = DWORD(UInt64(bitPattern: offset) & 0xFFFFFFFF)
        overlapped.OffsetHigh = DWORD((UInt64(bitPattern: offset) >> 32) & 0xFFFFFFFF)

        var bytesRead = 0 as DWORD

        try execThrowingCFunction {
            ReadFile(unsafeRawHandle, buffer.baseAddress, DWORD(lengthToRead), &bytesRead, &overlapped)
        }

        return Int64(bytesRead)

        #else 

        // Bionic declares the buffer non-null, so an empty buffer passes a placeholder byte instead of nil.
        var placeholder = 0 as UInt8
        let bytesRead = withUnsafeMutableBytes(of: &placeholder) { placeholder in
            PlatformCLib.pread(self.unsafeRawHandle, buffer.baseAddress ?? placeholder.baseAddress!, lengthToRead, off_t(offset))
        }
        guard bytesRead >= 0 else {
            try LowLevelError.assertError()
        }

        return Int64(bytesRead)

        #endif 

    }
    
    
    /// Reads data from the file handle at the specified offset into the provided buffer
    /// - Parameters:
    ///   - buffer: The buffer to receive the data read from the file handle.
    ///   - offset: The offset relative to the beginning of the file to read from.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` at or beyond the EOF will read nothing and return 0 on Posix, but will throw
    ///         `.handleEOF` on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func pread(into buffer: UnsafeMutableRawBufferPointer.SubSequence, from offset: Int64) throws(LowLevelError) -> Int64 {
        return try self.pread(into: .init(rebasing: buffer), from: offset)
    }
    
    
    /// Reads data from the file handle at the specified offset into the provided buffer
    /// - Parameters:
    ///   - buffer: The buffer to receive the data read from the file handle.
    ///   - offset: The offset relative to the beginning of the file to read from.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` at or beyond the EOF will read nothing and return 0 on Posix, but will throw
    ///         `.handleEOF` on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func pread(into buffer: inout MutableRawSpan, from offset: Int64) throws(LowLevelError) -> Int64 {
        return try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
            try self.pread(into: ptr, from: offset)
        }
    }


    /// Reads data from the file handle at the specified offset into the provided buffer
    /// - Parameters:
    ///   - buffer: The buffer to receive the data read from the file handle.
    ///   - offset: The offset relative to the beginning of the file to read from.
    /// - Returns: Number of bytes read into the buffer.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` at or beyond the EOF will read nothing and return 0 on Posix, but will throw
    ///         `.handleEOF` on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    public func pread(into buffer: consuming MutableRawSpan, from offset: Int64) throws(LowLevelError) -> Int64 {
        return try self.pread(into: &buffer, from: offset)
    }


    /// Write data from the provided buffer to the file handle at the current file pointer position.
    /// - Parameter buffer: The buffer containing the data to write to the file handle.
    /// - Returns: Number of bytes written to the file handle.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    @discardableResult
    public func write(contentsOf buffer: UnsafeRawBufferPointer) throws(LowLevelError) -> Int64 {

        #if canImport(WinSDK)

        var bytesWritten = 0 as DWORD

        try execThrowingCFunction {
            WriteFile(unsafeRawHandle, buffer.baseAddress, DWORD(buffer.count), &bytesWritten, nil)
        }

        return Int64(bytesWritten)

        #else 

        let bytesWritten = PlatformCLib.write(self.unsafeRawHandle, buffer.baseAddress, buffer.count)
        guard bytesWritten >= 0 else {
            try LowLevelError.assertError()
        }

        return Int64(bytesWritten)

        #endif 

    }
    
    
    /// Write data from the provided buffer to the file handle at the current file pointer position.
    /// - Parameter buffer: The buffer containing the data to write to the file handle.
    /// - Returns: Number of bytes written to the file handle.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    @discardableResult
    public func write(contentsOf buffer: UnsafeRawBufferPointer.SubSequence) throws(LowLevelError) -> Int64 {
        return try self.write(contentsOf: .init(rebasing: buffer))
    }
    
    
    /// Write data from the provided buffer to the file handle at the current file pointer position.
    /// - Parameter buffer: The buffer containing the data to write to the file handle.
    /// - Returns: Number of bytes written to the file handle.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    @discardableResult
    public func write(contentsOf buffer: RawSpan) throws(LowLevelError) -> Int64 {
        return try buffer.withUnsafeBytes { ptr throws(LowLevelError) in
            try self.write(contentsOf: ptr)
        }
    }


    /// Write data from the provided buffer to the file handle at the specified offset.
    /// - Parameters:
    ///   - buffer: The buffer containing the data to write to the file handle.
    ///   - offset: The offset relative to the beginning of the file to write to.
    /// - Returns: Number of bytes written to the file handle.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` to -1 throws `.invalidArgument` on Posix, but will be 
    ///         accepted and append content to the file end on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    @discardableResult
    public func pwrite(contentsOf buffer: UnsafeRawBufferPointer, to offset: Int64) throws(LowLevelError) -> Int64 {

        #if canImport(WinSDK)

        var overlapped = OVERLAPPED()
        overlapped.Offset = DWORD(UInt64(bitPattern: offset) & 0xFFFFFFFF)
        overlapped.OffsetHigh = DWORD((UInt64(bitPattern: offset) >> 32) & 0xFFFFFFFF)
        var bytesWritten = 0 as DWORD
        try execThrowingCFunction {
            WriteFile(unsafeRawHandle, buffer.baseAddress, DWORD(buffer.count), &bytesWritten, &overlapped)
        }
        return Int64(bytesWritten)

        #else

        // Bionic declares the buffer non-null, so an empty buffer passes a placeholder byte instead of nil.
        var placeholder = 0 as UInt8
        let bytesWritten = withUnsafeBytes(of: &placeholder) { placeholder in
            PlatformCLib.pwrite(self.unsafeRawHandle, buffer.baseAddress ?? placeholder.baseAddress!, buffer.count, off_t(offset))
        }
        guard bytesWritten >= 0 else {
            try LowLevelError.assertError()
        }

        return Int64(bytesWritten)

        #endif

    }
    
    
    /// Write data from the provided buffer to the file handle at the specified offset.
    /// - Parameters:
    ///   - buffer: The buffer containing the data to write to the file handle.
    ///   - offset: The offset relative to the beginning of the file to write to.
    /// - Returns: Number of bytes written to the file handle.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` to -1 throws `.invalidArgument` on Posix, but will be 
    ///         accepted and append content to the file end on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    @discardableResult
    public func pwrite(contentsOf buffer: UnsafeRawBufferPointer.SubSequence, to offset: Int64) throws(LowLevelError) -> Int64 {
        return try self.pwrite(contentsOf: .init(rebasing: buffer), to: offset)
    }
    
    
    /// Write data from the provided buffer to the file handle at the specified offset.
    /// - Parameters:
    ///   - buffer: The buffer containing the data to write to the file handle.
    ///   - offset: The offset relative to the beginning of the file to write to.
    /// - Returns: Number of bytes written to the file handle.
    /// 
    /// - Note: This method does not change the position of the file pointer on Posix, but will change that 
    ///         on Windows
    /// 
    /// - Note: Setting `offset` to -1 throws `.invalidArgument` on Posix, but will be 
    ///         accepted and append content to the file end on Windows.
    /// 
    /// - Warning: This method requires the handle to be opened without OVERLAPPED on Windows
    @discardableResult
    public func pwrite(contentsOf buffer: RawSpan, to offset: Int64) throws(LowLevelError) -> Int64 {
        return try buffer.withUnsafeBytes { ptr throws(LowLevelError) in
            try self.pwrite(contentsOf: ptr, to: offset)
        }
    }

}
