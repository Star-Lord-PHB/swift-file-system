import SystemPackage
import PlatformCLib



extension UnsafeSystemHandle {

    /// Close the handle / descriptor managed by this instance and end its lifetime.
    public consuming func close() throws(LowLevelError) {
        let handle = self.unsafeRawHandle
        discard self
        #if canImport(WinSDK)
        try execThrowingCFunction {
            CloseHandle(handle)
        }
        #else 
        try execThrowingCFunction {
            PlatformCLib.close(handle)
        }
        #endif
    }


    #if !canImport(WinSDK)
    /// Set the non-blocking mode of the file handle
    /// 
    /// - Parameter value: Whether to enable non-blocking mode
    /// 
    /// It is mapped to toggling `O_NONBLOCK` with `fcntl`.
    public func setNonBlocking(_ value: Bool) throws(LowLevelError) {

        var flags = fcntl(unsafeRawHandle, F_GETFL)
        guard flags >= 0 else {
            try LowLevelError.assertError()
        }

        if value {
            flags |= O_NONBLOCK
        } else {
            flags &= ~O_NONBLOCK
        }
        
        try execThrowingCFunction {
            fcntl(unsafeRawHandle, F_SETFL, flags)
        }

    }
    #endif
    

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
