import SystemPackage
import PlatformCLib



extension UnsafeSystemHandle {

    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file. 
    ///             Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// ### Creation Permissions Behavior
    /// 
    /// On both Windows and Posix platforms, the posix-style [`FilePermissions`] can be used to specify 
    /// the permissions when creating a new file, but it behaves differently on the two platforms.
    /// 
    /// On Posix, it is mapped directly to the standard file mode bits. If specified as `nil` while creation
    /// is requested, it will be defaulted to `0o644` (rw-r--r--).
    /// 
    /// On Windows, the permissions will be mapped to a DACL with the best effect with the following rules:
    /// 
    /// | Posix Permission Identity | Mapped Win ACE Identity |
    /// | -- | -- |
    /// | Owner | Current User |
    /// | Group | Primary Group of Current User |
    /// | Other | "Everyone" Group |
    /// 
    /// | Posix Permission | Mapped Win Permission |
    /// | -- | -- |
    /// | Read | FILE_READ_ATTRIBUTES \| FILE_READ_EA \| FILE_READ_DATA \| STANDARD_RIGHTS_READ \| SYNCHRONIZE |
    /// | Write | FILE_WRITE_ATTRIBUTES \| FILE_WRITE_EA \| FILE_WRITE_DATA \| STANDARD_RIGHTS_WRITE \| SYNCHRONIZE |
    /// | Execute | FILE_EXECUTE \| STANDARD_RIGHTS_EXECUTE \| SYNCHRONIZE |
    /// 
    /// Such mapping is not exactly the same as the semantics of Posix file mode. For example, 0o044 means that 
    /// anyone can read the file except the owner. However, on Windows, the owner will also have read access.
    /// 
    /// Beside the difference in permission semantics, the default value behavior (when `creationPermissions` 
    /// parameter is set to `nil`) is also different, as described in the table below:
    /// 
    /// | Platform | Default Creation Permissions |
    /// | -- | -- |
    /// | Posix | 0o644 (rw-r--r--) |
    /// | Windows | Inherited from Parent Directory |
    /// 
    /// - SeeAlso: ``UnsafeSystemHandle/OpenOptions``
    /// 
    /// [`FilePermissions`]: https://swiftpackageindex.com/apple/swift-system/documentation/systempackage/filepermissions
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(),
        creationPermissions: FilePermissions? = nil
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0
           && openOptions.truncate
           && openOptions.creation != .assertMissing
           && openOptions.platformCreationFlagsOverride == nil {
            // On Windows, opening a symlink with truncate may erase the symlink to a regular file
            // To avoid this, we need to delay the truncate operation after opening the handle, which need to be done by
            // the caller themselves.
            throw .init(kind: .unsupported)
        }

        var securityAttributes = openOptions.securityAttributes

        // Set up security descriptor only when file creation may occur. 
        let sd = if openOptions.willCreate, let creationPermissions {
            try WindowsAbsoluteSecurityDescriptor.makeForCurrentUser(fromPosixPermissions: creationPermissions)
        } else {
            nil as WindowsAbsoluteSecurityDescriptor?
        }
        switch sd {
            case .some(let sd): securityAttributes.lpSecurityDescriptor = .init(sd.psd.unsafelyCastedMutableRawPtr)
            case .none: break
        }

        let handle = path.withPlatformString { cStr in
            CreateFileW(
                cStr, 
                openOptions.accessModeFlags, 
                openOptions.windowsShareMode.rawValue, 
                &securityAttributes, 
                openOptions.creationFlags,
                openOptions.openFlags,
                nil
            )
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        extendLifetime(sd)

        return .init(owningRawHandle: handle)

        #else 

        let flags = openOptions.accessModeFlags | openOptions.creationFlags | openOptions.openFlags

        let handle = if openOptions.willCreate {
            // on Posix, when creating file is requested, there must be a creation permission specified,
            // if not, use default permission 0o644 (rw-r--r--)
            path.withPlatformString { strPtr in 
                PlatformCLib.open(strPtr, flags, (creationPermissions ?? [.ownerReadWrite, .groupRead, .otherRead]).rawValue)
            }
        } else {
            path.withPlatformString { strPtr in 
                PlatformCLib.open(strPtr, flags)
            }
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

        #endif 

    }


    #if canImport(WinSDK)
    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file.
    ///            Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// This is an overload of the `open(at:openOptions:creationPermissions:)` method that accepts a 
    /// ``WindowsSecurityDescriptorView`` for specifying creation permissions, which allows for more 
    /// fine-grained control over the security attributes of the created file on Windows platforms.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: WindowsSecurityDescriptorView
    ) throws(LowLevelError) -> UnsafeSystemHandle {

        if openOptions.openFlags & DWORD(FILE_FLAG_OPEN_REPARSE_POINT) != 0
           && openOptions.truncate
           && openOptions.creation != .assertMissing
           && openOptions.platformCreationFlagsOverride == nil {
            // On Windows, opening a symlink with truncate may erase the symlink to a regular file
            // To avoid this, we need to delay the truncate operation after opening the handle, which need to be done by
            // the caller themselves.
            throw .init(kind: .unsupported)
        }

        var securityAttributes = openOptions.securityAttributes
        securityAttributes.lpSecurityDescriptor = .init(creationPermissions.psd.unsafelyCastedMutableRawPtr)

        let handle = path.withPlatformString { cStr in
            CreateFileW(
                cStr, 
                openOptions.accessModeFlags, 
                openOptions.windowsShareMode.rawValue, 
                &securityAttributes, 
                openOptions.creationFlags,
                openOptions.openFlags,
                nil
            )
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

    }


    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file.
    ///            Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// This is an overload of the `open(at:openOptions:creationPermissions:)` method that accepts a 
    /// ``WindowsAbsoluteSecurityDescriptor`` for specifying creation permissions, which allows for more 
    /// fine-grained control over the security attributes of the created file on Windows platforms.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: borrowing WindowsAbsoluteSecurityDescriptor
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try open(at: path, openOptions: openOptions, creationPermissions: creationPermissions.view)
    }


    /// Opens a file handle at the specified path using the given open options
    /// 
    /// - Parameter path: The path to the file to open.
    /// - Parameter openOptions: The options to use when opening the file.
    /// - Parameter creationPermissions: The permissions to use when creating the file.
    ///            Ignored if file creation is not requested.
    /// 
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened file handle.
    /// 
    /// This is an overload of the `open(at:openOptions:creationPermissions:)` method that accepts a 
    /// ``WindowsSelfRelativeSecurityDescriptor`` for specifying creation permissions, which allows for more 
    /// fine-grained control over the security attributes of the created file on Windows platforms.
    public static func open(
        at path: FilePath, 
        openOptions: OpenOptions = .init(), 
        creationPermissions: borrowing WindowsSelfRelativeSecurityDescriptor
    ) throws(LowLevelError) -> UnsafeSystemHandle {
        return try open(at: path, openOptions: openOptions, creationPermissions: creationPermissions.view)
    }
    #endif 


    /// Open a directory handle at the specified path.
    /// - Parameter path: The path to the directory to open.
    /// - Returns: An ``UnsafeSystemHandle`` representing the opened directory handle.
    /// 
    /// On Posix, this method can only be used to open a directory, and will fail if the item is not a directory.
    /// 
    /// On Windows, this method can open a directory or a file.
    /// 
    /// Symbolic links are always resolved to the target for this method.
    public static func openDir(at path: FilePath) throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        let openFlags = DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_BACKUP_SEMANTICS)

        let handle = path.withPlatformString { cStr in
            CreateFileW(cStr, GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), openFlags, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)

        #else

        let handle = path.withPlatformString { cStr in
            PlatformCLib.open(cStr, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }
        guard handle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: handle)
        
        #endif 

    }


    /// Seeks the file pointer of this handle to the specified offset relative to the specified whence.
    /// - Parameter offset: The offset to seek the file pointer to.
    /// - Parameter whence: The reference point for the offset. Defaults to `.beginning
    /// - Returns: The new offset of the file pointer after seeking.
    @discardableResult
    public func seek(to offset: Int64, from whence: FileOperationOptions.SeekWhence = .beginning) throws(LowLevelError) -> Int64 {

        #if canImport(WinSDK)

        var newOffset = LARGE_INTEGER()
        
        try execThrowingCFunction {
            SetFilePointerEx(unsafeRawHandle, LARGE_INTEGER(QuadPart: offset), &newOffset, DWORD(whence.rawValue))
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
            try LowLevelError.assertError()
        }

        return Int64(newOffset)

        #endif 

    }


    /// Return the current offset of the file pointer of this handle.
    public func tell() throws(LowLevelError) -> Int64 {
        return try self.seek(to: 0, from: .current)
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


    /// Synchronizes the file handle with the underlying storage device
    public func fsync() throws(LowLevelError) {

        #if canImport(WinSDK)

        try execThrowingCFunction {
            FlushFileBuffers(self.unsafeRawHandle)
        }

        #else 

        try execThrowingCFunction {
            PlatformCLib.fsync(self.unsafeRawHandle)
        }

        #endif

    }


    /// Truncates the file handle to the specified offset
    /// - Parameter offset: The offset to truncate the file handle to, 
    ///                     can be larger than the current size to extend the file.
    public func truncate(to offset: Int64) throws(LowLevelError) {

        #if canImport(WinSDK)

        var truncateInfo = FILE_END_OF_FILE_INFO()
        truncateInfo.EndOfFile = LARGE_INTEGER(QuadPart: offset)

        try execThrowingCFunction {
            SetFileInformationByHandle(
                self.unsafeRawHandle,
                FileEndOfFileInfo,
                &truncateInfo,
                DWORD(MemoryLayout<FILE_END_OF_FILE_INFO>.size)
            )
        }

        #else 

        try execThrowingCFunction {
            ftruncate(self.unsafeRawHandle, off_t(offset))
        }

        #endif

    }


    /// Truncates the file handle to the current file pointer position
    /// 
    /// If the file pointer is beyond EOF, the file will be extended.
    public func truncate() throws(LowLevelError) {
        #if canImport(WinSDK)
        try execThrowingCFunction {
            SetEndOfFile(self.unsafeRawHandle)
        }
        #else 
        try truncate(to: tell())
        #endif
    }


    /// Duplicates the file handle
    /// 
    /// - Returns: A new ``UnsafeSystemHandle`` with independent lifetime while sharing the same file 
    ///            and file pointer.
    public func duplicate() throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        var newHandle: WinSDK.HANDLE? = nil

        try execThrowingCFunction {
            DuplicateHandle(
                GetCurrentProcess(),
                self.unsafeRawHandle,
                GetCurrentProcess(),
                &newHandle,
                0,
                false,
                DWORD(DUPLICATE_SAME_ACCESS)
            )
        }
        guard let newHandle else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: newHandle)

        #else 

        let newHandle = dup(self.unsafeRawHandle)
        guard newHandle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: newHandle)

        #endif

    }

}



extension UnsafeSystemHandle {

    /// A pair of file handles representing the read and write ends of a pipe.
    @frozen
    public struct PipeHandles: ~Copyable {
        // Frozen so that importers can partially consume the pair - moving one end out to close or
        // keep it independently is the standard pipe workflow.
        public let readHandle: UnsafeSystemHandle
        public let writeHandle: UnsafeSystemHandle
    }


    /// Creates a pipe
    /// - Returns: A ``PipeHandles`` representing the read and write ends of the created pipe.
    public static func pipe() throws(LowLevelError) -> PipeHandles {

        #if canImport(WinSDK)

        var readHandle: HANDLE? = nil
        var writeHandle: HANDLE? = nil
        var securityAttributes = SECURITY_ATTRIBUTES(
            nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size),
            lpSecurityDescriptor: nil,
            bInheritHandle: true
        )

        try execThrowingCFunction {
            CreatePipe(&readHandle, &writeHandle, &securityAttributes, 0)
        }
        guard let readHandle, let writeHandle else {
            try LowLevelError.assertError()
        }

        return .init(readHandle: .init(owningRawHandle: readHandle), writeHandle: .init(owningRawHandle: writeHandle))

        #else
        
        let (result, readFd, writeFd) = withUnsafeTemporaryAllocation(of: CInt.self, capacity: 2) { ptr in
            ptr.initialize(repeating: 0)
            return (PlatformCLib.pipe(ptr.baseAddress!), ptr[0], ptr[1])
        }
        guard result == 0 else {
            try LowLevelError.assertError()
        }

        return .init(
            readHandle: .init(owningRawHandle: readFd),
            writeHandle: .init(owningRawHandle: writeFd)
        )

        #endif 

    }

}



#if canImport(WinSDK)
extension UnsafeSystemHandle {

    package func volumeSupportPosixUnlinkRename() -> Bool {
        var fileSystemFlags = 0 as DWORD
        let success = GetVolumeInformationByHandleW(unsafeRawHandle, nil, 0, nil, nil, &fileSystemFlags, nil, 0)
        guard success else { return false }
        return fileSystemFlags & DWORD(FILE_SUPPORTS_POSIX_UNLINK_RENAME) != 0
    }

    package func posixSemanticRename(to dstPath: FilePath, replace: Bool = false) throws(LowLevelError) {

        // The NT layer does not resolve working-directory-relative names.
        let absoluteDstPath = try Self.windowsFullPath(of: dstPath)

        let nameBytes = absoluteDstPath.length * MemoryLayout<WCHAR>.size
        // FILE_RENAME_INFO already reserves one WCHAR, which holds the terminator.
        let infoSize = MemoryLayout<FILE_RENAME_INFO>.size + nameBytes

        let infoBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: infoSize,
            alignment: MemoryLayout<FILE_RENAME_INFO>.alignment
        )
        defer { infoBuffer.deallocate() }
        infoBuffer.initializeMemory(as: UInt8.self, repeating: 0, count: infoSize)

        let info = infoBuffer.assumingMemoryBound(to: FILE_RENAME_INFO.self)
        info.pointee.Flags = DWORD(FILE_RENAME_FLAG_POSIX_SEMANTICS)
            | (replace ? DWORD(FILE_RENAME_FLAG_REPLACE_IF_EXISTS) : 0)
        info.pointee.RootDirectory = nil
        info.pointee.FileNameLength = DWORD(nameBytes)

        let nameOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \.FileName)!
        absoluteDstPath.withPlatformString { dstPtr in
            (infoBuffer + nameOffset).copyMemory(from: dstPtr, byteCount: nameBytes)
        }

        try execThrowingCFunction {
            SetFileInformationByHandle(unsafeRawHandle, FileRenameInfoEx, infoBuffer, DWORD(infoSize))
        } onError: { () throws(LowLevelError) in
            let error = LowLevelError.fromLastError()
            switch error?.systemCode {
                // On the replace path the kernel reports a directory destination with
                // the same code as a genuine permission problem.
                case .accessDenied where replace:
                    throw error!.overridingKind(.windows.permissionDeniedOrIsADirectory)
                default:
                    throw error ?? .unknown
            }
        }

    }


    package func posixSemanticUnlink() throws(LowLevelError) {

        var info = FILE_DISPOSITION_INFO_EX()
        info.Flags = DWORD(FILE_DISPOSITION_FLAG_DELETE) 
                     | DWORD(FILE_DISPOSITION_FLAG_POSIX_SEMANTICS) 
                     | DWORD(FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE)

        try execThrowingCFunction {
            SetFileInformationByHandle(unsafeRawHandle, FileDispositionInfoEx, &info, DWORD(MemoryLayout<FILE_DISPOSITION_INFO_EX>.size))
        } onError: { () throws(LowLevelError) in
            let error = LowLevelError.fromLastError() ?? .unknown
            switch error.systemCode {
                case .accessDenied:
                    throw error.overridingKind(.windows.permissionDeniedOrIsADirectory)
                default:
                    throw error
            }
        }

    }


    private func _rename(to dstPath: FilePath, replace: Bool = false) throws(LowLevelError) {

        // The NT layer does not resolve working-directory-relative names.
        let absoluteDstPath = try Self.windowsFullPath(of: dstPath)

        let nameBytes = absoluteDstPath.length * MemoryLayout<WCHAR>.size
        // FILE_RENAME_INFO already reserves one WCHAR, which holds the terminator.
        let infoSize = MemoryLayout<FILE_RENAME_INFO>.size + nameBytes

        let infoBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: infoSize,
            alignment: MemoryLayout<FILE_RENAME_INFO>.alignment
        )
        defer { infoBuffer.deallocate() }
        infoBuffer.initializeMemory(as: UInt8.self, repeating: 0, count: infoSize)

        let info = infoBuffer.assumingMemoryBound(to: FILE_RENAME_INFO.self)
        info.pointee.ReplaceIfExists = replace ? 1 : 0
        info.pointee.RootDirectory = nil
        info.pointee.FileNameLength = DWORD(nameBytes)

        let nameOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \.FileName)!
        absoluteDstPath.withPlatformString { dstPtr in
            (infoBuffer + nameOffset).copyMemory(from: dstPtr, byteCount: nameBytes)
        }

        try execThrowingCFunction {
            SetFileInformationByHandle(unsafeRawHandle, FileRenameInfo, infoBuffer, DWORD(infoSize))
        }

    }


    /// Renames the item without POSIX semantics, for volumes lacking `FILE_SUPPORTS_POSIX_UNLINK_RENAME`.
    ///
    /// `FileRenameInfo` never replaces an entry carrying the DIRECTORY attribute, so when replacing is
    /// requested such a destination is deleted through its own handle first: an empty directory for a
    /// directory source, a directory symlink or junction for any other source. Unlike
    /// ``posixSemanticRename(to:replace:)`` this takes several steps, and a deleted destination only goes
    /// once every other handle to it is closed.
    package func rename(to dstPath: FilePath, replace: Bool = false) throws(LowLevelError) {

        // No data or delete access, so neither the entry's DACL nor the share modes of other
        // handles block the inspection.
        func openDstHandle() throws(LowLevelError) -> UnsafeSystemHandle {
            try UnsafeSystemHandle.open(
                at: dstPath,
                openOptions: .init(
                    access: .none,
                    creation: .never,
                    followSymlink: false,
                    platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                    windowsExtraAccess: .readAttributes,
                    windowsShareMode: [.read, .write, .delete]
                )
            )
        }

        func unlinkAndClose(_ dstHandle: consuming UnsafeSystemHandle) throws(LowLevelError) {
            let deleteHandle = try dstHandle.reOpen(withAccess: .delete, openOptions: .openReparsePoint)
            try deleteHandle.unlink()
            try deleteHandle.close()
            try dstHandle.close()
        }

        do {
            try _rename(to: dstPath, replace: false)
            return
        } catch let error where replace && error.kind == .alreadyExists {
            // The existing destination is replaced below.
        } catch let error where replace && error.systemCode == .accessDenied {
            throw error.overridingKind(.windows.permissionDeniedOrIsADirectory)
        }

        do throws(LowLevelError) {

            if try type() != .directory {
                do throws(LowLevelError) {
                    try _rename(to: dstPath, replace: true)
                } catch let error where error.systemCode == .accessDenied {
                    // A destination that cannot be inspected keeps the original error.
                    guard let dstHandle = try? openDstHandle() else { throw error }
                    // Only a directory symlink or junction is deleted and retried. A real directory
                    // (non-surrogate reparse ones such as cloud placeholders included) keeps the error.
                    guard
                        (try? dstHandle.attributes())?.contains(.windows.isDirectory) == true,
                        let dstKind = try? dstHandle.type(), dstKind != .directory
                    else { throw error }
                    try unlinkAndClose(dstHandle)
                    try _rename(to: dstPath, replace: true)
                }
                return
            }

            // A directory only replaces an empty directory, which is deleted first.
            do throws(LowLevelError) {
                let dstHandle = try openDstHandle()
                guard try dstHandle.type() == .directory else {
                    throw .init(kind: .notADirectory)
                }
                // The source itself under another spelling, e.g. its 8.3 short name, which FAT reports
                // as a collision: there is nothing to replace, and deleting it would lose the source.
                // A directory has no other hard links, so the same identifier means the same entry.
                if try identifier() == dstHandle.identifier() { return }
                try unlinkAndClose(dstHandle)
            } catch let error where error.kind == .notFound {
                // Only a destination that vanished since the first attempt is ignored.
            }

            try _rename(to: dstPath, replace: true)

        } catch let error where error.systemCode == .accessDenied {
            throw error.overridingKind(.windows.permissionDeniedOrIsADirectory)
        }

    }


    package func unlink() throws(LowLevelError) {

        var info = FILE_DISPOSITION_INFO()
        info.DeleteFileA = 1

        try execThrowingCFunction {
            SetFileInformationByHandle(unsafeRawHandle, FileDispositionInfo, &info, DWORD(MemoryLayout<FILE_DISPOSITION_INFO>.size))
        } onError: { () throws(LowLevelError) in
            let error = LowLevelError.fromLastError() ?? .unknown
            switch error.systemCode {
                case .accessDenied:
                    throw error.overridingKind(.windows.permissionDeniedOrIsADirectory)
                default:
                    throw error
            }
        }

    }


    private static func windowsFullPath(of path: FilePath) throws(LowLevelError) -> FilePath {

        let fullPath = path.withPlatformString { pathPtr in
            let requiredLength = GetFullPathNameW(pathPtr, 0, nil, nil)
            guard requiredLength > 0 else { return nil as FilePath? }
            return withUnsafeTemporaryAllocation(of: WCHAR.self, capacity: Int(requiredLength)) { buffer in
                let writtenLength = GetFullPathNameW(pathPtr, requiredLength, buffer.baseAddress, nil)
                guard writtenLength > 0, writtenLength < requiredLength else { return nil as FilePath? }
                return FilePath(platformString: buffer.baseAddress!)
            }
        }

        guard let fullPath else { try LowLevelError.assertError() }
        return fullPath

    }

}
#endif



extension UnsafeUnownedSystemHandle {

    package func duplicate() throws(LowLevelError) -> UnsafeSystemHandle {

        #if canImport(WinSDK)

        var newHandle: WinSDK.HANDLE? = nil

        try execThrowingCFunction {
            DuplicateHandle(
                GetCurrentProcess(),
                self.unsafeRawHandle,
                GetCurrentProcess(),
                &newHandle,
                0,
                false,
                DWORD(DUPLICATE_SAME_ACCESS)
            )
        }
        guard let newHandle else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: newHandle)

        #else 

        let newHandle = dup(self.unsafeRawHandle)
        guard newHandle >= 0 else {
            try LowLevelError.assertError()
        }

        return .init(owningRawHandle: newHandle)

        #endif

    }

}
