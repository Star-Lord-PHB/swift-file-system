import PlatformCLib
import SystemPackage



extension InternalFS {

    package static func mkdir(at path: FilePath, permissions: FilePermissions?) throws(LowLevelError) {

        #if canImport(WinSDK)

        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        let sd = if let permissions {
            try WindowsRawSecurityDescriptor.makeForCurrentUser(fromPosixPermissions: permissions, forDir: true)
        } else {
            nil as WindowsRawSecurityDescriptor?
        }
        switch sd {
            case .some(let sd): sa.lpSecurityDescriptor = .init(sd.psd.unsafelyCastedMutableRawPtr)
            case .none: break
        }

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                CreateDirectoryW(pathPtr, &sa)
            }
        }

        extendLifetime(sd)

        #else 

        try execThrowingCFunction {
            path.withPlatformString { pathPtr in 
                PlatformCLib.mkdir(pathPtr, (permissions ?? [.ownerReadWriteExecute, .groupReadExecute, .otherReadExecute]).rawValue)
            }
        }

        #endif
    }


    #if !canImport(WinSDK)
    package static func mkdirat(
        dir dirHandle: UnsafeUnownedSystemHandle, 
        relativePath: FilePath, 
        permissions: FilePermissions?
    ) throws(LowLevelError) {

        precondition(relativePath.isRelative, "The path must be relative.")

        try execThrowingCFunction {
            relativePath.withPlatformString { pathPtr in 
                PlatformCLib.mkdirat(
                    dirHandle.unsafeRawHandle, 
                    pathPtr, 
                    (permissions ?? [.ownerReadWriteExecute, .groupReadExecute, .otherReadExecute]).rawValue
                )
            }
        }

    }
    #endif


    #if canImport(WinSDK)
    package static func mkdir(at path: FilePath, permissions: WindowsRawSecurityDescriptor.View) throws(LowLevelError) {
        var sa = SECURITY_ATTRIBUTES()
        sa.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        sa.lpSecurityDescriptor = LPVOID(permissions.psd.unsafelyCastedMutableRawPtr)
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                CreateDirectoryW(pathPtr, &sa)
            }
        }
    }
    #endif


    #if !canImport(WinSDK)
    package static func makeFifo(
        at path: FilePath,
        permissions: FilePermissions = [.ownerReadWrite, .groupRead, .otherRead]
    ) throws(LowLevelError) {
        try execThrowingCFunction {
            path.withPlatformString { pathPtr in
                mkfifo(pathPtr, permissions.rawValue)
            }
        }
    }
    #endif

}
