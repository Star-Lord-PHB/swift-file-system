import SystemPackage
import PlatformCLib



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
