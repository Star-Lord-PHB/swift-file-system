import PlatformCLib
import SystemPackage

#if canImport(MachO.dyld)
import MachO.dyld
#endif



extension InternalFS {

    package static func currentWorkingDirectoryPath() throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)

        return try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
            // The length written without the terminator, or the capacity needed with it.
            let length = Int(PlatformCLib.GetCurrentDirectoryW(DWORD(buffer.count), buffer.baseAddress))
            guard length > 0 else { try LowLevelError.assertError(fallbackToUnknownError: true) }
            guard length < buffer.count else { return .retry(requiredCapacity: length) }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #else

        return try withUnsafeTemporaryAllocationRetrying(of: CChar.self, initialCapacity: max(Int(PATH_MAX), 1024)) { buffer throws(LowLevelError) in
            guard PlatformCLib.getcwd(buffer.baseAddress!, buffer.count) != nil else {
                let errorCode = errno
                guard errorCode == ERANGE else { throw LowLevelError(rawSystemCode: errorCode)! }
                return .retry(requiredCapacity: nil)
            }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #endif

    }


    package static func tmpDirectoryPath() throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)

        return try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
            // The length written without the terminator, or the capacity needed with it.
            let length = Int(PlatformCLib.GetTempPathW(DWORD(buffer.count), buffer.baseAddress))
            guard length > 0 else { try LowLevelError.assertError(fallbackToUnknownError: true) }
            guard length < buffer.count else { return .retry(requiredCapacity: length) }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #elseif canImport(Darwin)

        return try withUnsafeTemporaryAllocationRetrying(of: CChar.self, initialCapacity: Int(PATH_MAX)) { buffer throws(LowLevelError) in
            errno = 0
            // The size of the whole value with the terminator, which is cut short to fit the buffer.
            let size = confstr(_CS_DARWIN_USER_TEMP_DIR, buffer.baseAddress, buffer.count)
            guard size > 0 else { try LowLevelError.assertError(fallbackToUnknownError: true) }
            guard size <= buffer.count else { return .retry(requiredCapacity: size) }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #else

        if let tmpDir = getenv("TMPDIR") {
            return .init(platformString: tmpDir)
        } else if let tmpDir = getenv("TMP") {
            return .init(platformString: tmpDir)
        } else if let tmpDir = getenv("TEMP") {
            return .init(platformString: tmpDir)
        } else if let tmpDir = getenv("TEMPDIR") {
            return .init(platformString: tmpDir)
        } else {
            #if os(Android)
            // Android has no /tmp; like Foundation, fall back to the directory Bionic uses.
            return .init("/data/local/tmp")
            #else
            return .init("/tmp")
            #endif
        }

        #endif 

    }


    package static func homeDirectoryPath() throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)

        let tokenHandle = try WindowsProcessToken.current()

        return try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
            var size = DWORD(buffer.count)
            guard GetUserProfileDirectoryW(tokenHandle.handle.unsafeResourcePtr, buffer.baseAddress, &size) else {
                guard GetLastError() == ERROR_INSUFFICIENT_BUFFER else {
                    try LowLevelError.assertError(fallbackToUnknownError: true)
                }
                return .retry(requiredCapacity: Int(size))
            }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #else

        #if canImport(Darwin)
        // As with Foundation, CFFIXED_USER_HOME relocates the home ahead of the account database
        // (except in setuid/setgid processes), and HOME is not consulted.
        if issetugid() == 0, let fixedHome = getenv("CFFIXED_USER_HOME") {
            let path = FilePath(platformString: fixedHome)
            if path.isAbsolute { return path }
        }
        #else
        // As with most Unix tools and the XDG base directories, HOME takes precedence over the
        // account database.
        if let home = getenv("HOME") {
            let path = FilePath(platformString: home)
            if path.isAbsolute { return path }
        }
        #endif

        let currUid = getuid()

        return try withUnsafeTemporaryAllocationRetrying(
            of: CChar.self,
            initialCapacity: max(sysconf(Int32(_SC_GETPW_R_SIZE_MAX)), 1024)
        ) { buffer throws(LowLevelError) in
            var pwd = passwd()
            var result = nil as UnsafeMutablePointer<passwd>?
            let error = getpwuid_r(currUid, &pwd, buffer.baseAddress!, buffer.count, &result)
            if error == ERANGE { return .retry(requiredCapacity: nil) }
            guard error == 0 else { throw LowLevelError(rawSystemCode: error)! }
            guard result != nil, let homeDirectory = pwd.pw_dir else { throw .unknown }
            return .result(FilePath(platformString: homeDirectory))
        }

        #endif 

    }


    package static func executablePath() throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)

        return try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
            let length = Int(GetModuleFileNameW(nil, buffer.baseAddress, DWORD(buffer.count)))
            guard length > 0 else { try LowLevelError.assertError(fallbackToUnknownError: true) }
            // A path cut short fills the whole buffer, and the size it needs is not reported.
            guard length < buffer.count else { return .retry(requiredCapacity: nil) }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #elseif canImport(Darwin)

        return withUnsafeTemporaryAllocationRetrying(of: CChar.self, initialCapacity: Int(PATH_MAX)) { buffer in
            var size = UInt32(buffer.count)
            // The function fails only when the buffer is too small, and then reports the size it needs.
            guard _NSGetExecutablePath(buffer.baseAddress!, &size) == 0 else { return .retry(requiredCapacity: Int(size)) }
            return .result(FilePath(platformString: buffer.baseAddress!))
        }

        #else 

        try readlink(fromSymlinkAt: "/proc/self/exe")

        #endif

    }


    package static func cacheDirectoryPath() throws(LowLevelError) -> FilePath {

        #if canImport(WinSDK)

        // On Windows, we are currently using the %LOCALAPPDATA% path (default to %USERPROFILE%\AppData\Local)
        // as the cache directory. This is not the same as what provided by Foundation FileManager, which uses
        // %LOCALAPPDATA%/Temp, but matches closer to the original definition of %LOCALAPPDATA%. A variable set to
        // nothing is taken as unset.

        let localAppData = try "LOCALAPPDATA".withCStringTypedThrow(encodedAs: UTF16.self) { varNamePtr throws(LowLevelError) in
            try withUnsafeTemporaryAllocationRetrying(of: WCHAR.self, initialCapacity: Int(MAX_PATH)) { buffer throws(LowLevelError) in
                SetLastError(0)
                // The length written without the terminator, or the capacity needed with it.
                let length = Int(GetEnvironmentVariableW(varNamePtr, buffer.baseAddress, DWORD(buffer.count)))
                guard length > 0 else {
                    // A variable set to nothing gives 0 without setting the last error.
                    guard GetLastError() == 0 || GetLastError() == ERROR_ENVVAR_NOT_FOUND else {
                        try LowLevelError.assertError(fallbackToUnknownError: true)
                    }
                    return .result(nil)
                }
                guard length < buffer.count else { return .retry(requiredCapacity: length) }
                return .result(FilePath(platformString: buffer.baseAddress!))
            }
        } as FilePath?

        if let localAppData {
            return localAppData
        }

        return try homeDirectoryPath().appending("AppData").appending("Local")

        #elseif canImport(Darwin)

        return try homeDirectoryPath().appending("Library").appending("Caches")

        #else 

        // The XDG Base Directory Specification requires a relative XDG_CACHE_HOME to be ignored.
        if let xdgCache = getenv("XDG_CACHE_HOME") {
            let path = FilePath(platformString: xdgCache)
            if path.isAbsolute { return path }
        }
        return try homeDirectoryPath().appending(".cache")

        #endif

    }

}

