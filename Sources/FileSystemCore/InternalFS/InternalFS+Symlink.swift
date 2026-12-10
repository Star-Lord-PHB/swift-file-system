import PlatformCLib
import SystemPackage



extension InternalFS {

    package static func readlink(fromSymlinkAt linkPath: FilePath) throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)

        let handle = try UnsafeSystemHandle.open(
            at: linkPath, 
            openOptions: .init(access: .readOnly, followSymlink: false, platformOpenFlagsDiff: .inserted(.windows.backupSemantics))
        )

        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(MAXIMUM_REPARSE_DATA_BUFFER_SIZE), 
            alignment: MemoryLayout<UInt8>.alignment
        ).assumingMemoryBound(to: MAPPED_REPARSE_DATA_BUFFER.self)

        defer { buffer.deallocate() }

        var bytesReturned = 0 as DWORD

        try execThrowingCFunction {
            DeviceIoControl(
                handle.unsafeRawHandle, 
                DWORD(FSCTL_GET_REPARSE_POINT), 
                nil, 0, 
                buffer, DWORD(MAXIMUM_REPARSE_DATA_BUFFER_SIZE), &bytesReturned, nil
            )
        } 

        guard buffer.pointee.ReparseTag == IO_REPARSE_TAG_SYMLINK else {
            throw .init(kind: .notASymlink)
        }

        if buffer.pointee.SymbolicLinkReparseBuffer.PrintNameLength > 0 {
            let namePtr = getReparseDataBufferSymbolicLinkPathBuffer(buffer) + Int(buffer.pointee.SymbolicLinkReparseBuffer.PrintNameOffset) / MemoryLayout<WCHAR>.size
            let charCount = (Int(buffer.pointee.SymbolicLinkReparseBuffer.PrintNameLength) / MemoryLayout<WCHAR>.size)
            let nameBuffer = [WCHAR](unsafeUninitializedCapacity: charCount + 1) { buffer, initializedCount in 
                initializedCount = buffer.moveInitialize(fromContentsOf: UnsafeMutableBufferPointer<WCHAR>(start: namePtr, count: charCount))
                buffer[charCount] = 0   // the null terminator
                initializedCount += 1
            }
            return .init(platformString: nameBuffer)
        } else {
            let namePtr = getReparseDataBufferSymbolicLinkPathBuffer(buffer) + Int(buffer.pointee.SymbolicLinkReparseBuffer.SubstituteNameOffset) / MemoryLayout<WCHAR>.size
            let charCount = (Int(buffer.pointee.SymbolicLinkReparseBuffer.SubstituteNameLength) / MemoryLayout<WCHAR>.size)
            let nameBuffer = [WCHAR](unsafeUninitializedCapacity: charCount + 1) { buffer, initializedCount in 
                initializedCount = buffer.moveInitialize(fromContentsOf: UnsafeMutableBufferPointer<WCHAR>(start: namePtr, count: charCount))
                buffer[charCount] = 0   // the null terminator
                initializedCount += 1
            }
            return .init(platformString: nameBuffer)
        }

        #else

        return try withUnsafeTemporaryAllocationRetrying(of: CChar.self, initialCapacity: Int(max(PATH_MAX, 1024))) { buffer throws(LowLevelError) in
            let length = linkPath.withPlatformString { strPtr in 
                PlatformCLib.readlink(strPtr, buffer.baseAddress!, buffer.count - 1)
            }
            guard length >= 0 else {
                do throws(LowLevelError) {
                    try LowLevelError.assertError()
                } catch let error where error.systemCode == .invalidArgument {
                    throw error.overridingKind(.notASymlink)
                }
            }
            // A target that fills the space given may have been cut short.
            guard length < buffer.count - 1 else { return .retry(requiredCapacity: nil) }
            buffer[length] = 0
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #endif

    }


    #if !canImport(WinSDK)
    package static func readlinkat(dir dirHandle: UnsafeUnownedSystemHandle, relativePath: FilePath) throws(LowLevelError) -> FilePath {

        precondition(relativePath.isRelative, "The path must be relative.")
        
        return try withUnsafeTemporaryAllocationRetrying(of: CChar.self, initialCapacity: Int(max(PATH_MAX, 1024))) { buffer throws(LowLevelError) in
            let length = relativePath.withPlatformString { pathPtr in 
                PlatformCLib.readlinkat(dirHandle.unsafeRawHandle, pathPtr, buffer.baseAddress!, buffer.count - 1)
            }
            guard length >= 0 else {
                do throws(LowLevelError) {
                    try LowLevelError.assertError()
                } catch let error where error.systemCode == .invalidArgument {
                    throw error.overridingKind(.notASymlink)
                }
            }
            // A target that fills the space given may have been cut short.
            guard length < buffer.count - 1 else { return .retry(requiredCapacity: nil) }
            buffer[length] = 0
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

    }
    #endif


    package static func symlink(dstPath: FilePath, linkPath: FilePath) throws(LowLevelError) {

        #if canImport(WinSDK)

        let pathToInspect = dstPath.isRelative
            ? linkPath.removingLastComponent().appending(dstPath.components)
            : dstPath
        let attr = pathToInspect.withPlatformString { dstPathPtr in
            GetFileAttributesW(dstPathPtr)
        }

        let isDir: Bool

        if attr == INVALID_FILE_ATTRIBUTES {
            do {
                try LowLevelError.assertError()
            } catch let error where error.kind == .notFound {
                // destination not exists, ignore the error and assume it's a file
                isDir = false
            }
        } else {
            isDir = (attr & DWORD(FILE_ATTRIBUTE_DIRECTORY)) != 0
        }

        let flags = DWORD(SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE) | DWORD(isDir ? SYMBOLIC_LINK_FLAG_DIRECTORY : 0)

        try execThrowingCFunction {
            linkPath.withPlatformString { linkPtr in 
                dstPath.withPlatformString { dstPtr in 
                    CreateSymbolicLinkW(linkPtr, dstPtr, flags) == 1
                }
            }
        }

        #else 

        try execThrowingCFunction {
            linkPath.withPlatformString { linkPtr in 
                dstPath.withPlatformString { dstPtr in 
                    PlatformCLib.symlink(dstPtr, linkPtr)
                }
            }
        }

        #endif

    }


    #if !canImport(WinSDK)
    package static func symlinkat(
        dstPath: FilePath, 
        linkDirHandle: UnsafeUnownedSystemHandle, 
        linkRelativePath: FilePath
    ) throws(LowLevelError) {

        precondition(linkRelativePath.isRelative, "The path must be relative.")

        try execThrowingCFunction {
            linkRelativePath.withPlatformString { linkPtr in 
                dstPath.withPlatformString { dstPtr in 
                    PlatformCLib.symlinkat(dstPtr, linkDirHandle.unsafeRawHandle, linkPtr)
                }
            }
        }

    }
    #endif



    package static func realpath(of path: FilePath) throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)
        
        let handle = try UnsafeSystemHandle.open(
            at: path, 
            openOptions: .init(access: .none, followSymlink: true, platformOpenFlagsDiff: .inserted(.windows.backupSemantics))
        )

        return try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
            // The length written without the terminator, or the capacity needed with it.
            let length = Int(GetFinalPathNameByHandleW(handle.unsafeRawHandle, buffer.baseAddress, DWORD(buffer.count), 0))
            guard length > 0 else { try LowLevelError.assertError(fallbackToUnknownError: true) }
            guard length < buffer.count else { return .retry(requiredCapacity: length) }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #else

        let buffer = path.withPlatformString { strPtr in 
            PlatformCLib.realpath(strPtr, nil)
        }
        guard let buffer else {
            try LowLevelError.assertError()
        }

        defer { free(buffer) }

        return .init(platformString: buffer)

        #endif 

    }

}
