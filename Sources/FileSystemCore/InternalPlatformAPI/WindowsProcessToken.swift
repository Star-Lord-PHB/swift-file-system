#if canImport(WinSDK)
import WinSDK
import SystemPackage
import CFileSystem


/// An owned handle to a Windows access token: the primary token of the current process or the
/// impersonation token of the calling thread.
package struct WindowsProcessToken: ~Copyable {

    package let handle: UnsafeOwnedAutoResource

    package init(handle: consuming UnsafeOwnedAutoResource) {
        self.handle = handle
    }


    package func getTokenInformation<T>(
        of tokenInfoClass: TOKEN_INFORMATION_CLASS, 
        as type: T.Type = T.self
    ) throws(LowLevelError) -> UnsafeOwnedAutoPointer<T> {
        var size = 0 as DWORD
        guard 
            GetTokenInformation(handle.unsafeResourcePtr, tokenInfoClass, nil, 0, &size) == false, 
            GetLastError() == ERROR_INSUFFICIENT_BUFFER 
        else {
            try LowLevelError.assertError()
        }
        let infoPtr = UnsafeOwnedRawAutoPointer
            .swiftAllocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
            .assumingMemoryBound(to: T.self)
        try execThrowingCFunction {
            GetTokenInformation(handle.unsafeResourcePtr, tokenInfoClass, infoPtr.unsafelyCastedMutableRawPtr, size, &size)
        }
        return infoPtr
    }

}



extension WindowsProcessToken {

    package func getUser() throws(LowLevelError) -> UnsafeOwnedAutoPointer<TOKEN_USER> {
        return try getTokenInformation(of: TokenUser)
    }

    package func getPrimaryGroups() throws(LowLevelError) -> UnsafeOwnedAutoPointer<TOKEN_PRIMARY_GROUP> {
        return try getTokenInformation(of: TokenPrimaryGroup)
    }

}



extension WindowsProcessToken {

    /// Opens the primary token of the current process with the given access rights.
    package static func currentProcess(access: DWORD) throws(LowLevelError) -> Self {
        var processToken = nil as HANDLE?
        try execThrowingCFunction {
            OpenProcessToken(GetCurrentProcess(), access, &processToken)
        }
        guard let processToken else {
            try LowLevelError.assertError()
        }
        return .init(handle: .init(owningResource: processToken, freeingFunc: { CloseHandle($0) }))
    }


    /// Opens the impersonation token of the calling thread with the given access rights, or returns
    /// `nil` if the thread is not impersonating (`ERROR_NO_TOKEN`).
    ///
    /// - Parameters:
    ///   - access: The access rights to open the token with.
    ///   - openAsSelf: Whether the access check for opening the token uses the process's security context
    ///     rather than the impersonated client's (`OpenAsSelf` of `OpenThreadToken`).
    package static func currentThread(access: DWORD, openAsSelf: Bool = true) throws(LowLevelError) -> Self? {

        do throws(LowLevelError) {

            var threadToken = nil as HANDLE?
            try execThrowingCFunction {
                OpenThreadToken(GetCurrentThread(), access, openAsSelf, &threadToken)
            }

            guard let threadToken else {
                try LowLevelError.assertError()
            }

            return .init(handle: .init(owningResource: threadToken, freeingFunc: { CloseHandle($0) }))

        } catch where error.systemCode == .init(rawValue: DWORD(ERROR_NO_TOKEN)) {
            return nil
        }

    }


    /// Opens the token the calling thread acts with: its impersonation token if it is impersonating,
    /// otherwise the process token.
    package static func current(access: DWORD = DWORD(TOKEN_QUERY)) throws(LowLevelError) -> Self {
        if let threadToken = try currentThread(access: access) {
            return threadToken
        }
        return try currentProcess(access: access)
    }


    /// Opens the token the calling thread acts with as an impersonation token, as `AccessCheck` requires:
    /// its impersonation token if it is impersonating, otherwise a copy of the process token at the given
    /// impersonation level. The returned token carries `TOKEN_QUERY` access.
    ///
    /// The thread's token is returned as is: it already is an impersonation token, and duplicating it
    /// would fail when `level` exceeds its own impersonation level.
    package static func currentImpersonation(level: SECURITY_IMPERSONATION_LEVEL) throws(LowLevelError) -> Self {
        if let threadToken = try currentThread(access: DWORD(TOKEN_QUERY)) {
            return threadToken
        }
        return try currentProcess(access: DWORD(TOKEN_QUERY | TOKEN_DUPLICATE)).duplicate(impersonationLevel: level)
    }


    /// Duplicates the token as an impersonation token at the given impersonation level (`DuplicateToken`).
    ///
    /// The token must have been opened with `TOKEN_DUPLICATE`, and the level cannot exceed that of an
    /// impersonation token being duplicated. The duplicate is opened with `TOKEN_IMPERSONATE | TOKEN_QUERY`.
    package func duplicate(impersonationLevel: SECURITY_IMPERSONATION_LEVEL) throws(LowLevelError) -> Self {
        var duplicatedToken = nil as HANDLE?
        try execThrowingCFunction {
            DuplicateToken(handle.unsafeResourcePtr, impersonationLevel, &duplicatedToken)
        }
        guard let duplicatedToken else {
            try LowLevelError.assertError()
        }
        return .init(handle: .init(owningResource: duplicatedToken, freeingFunc: { CloseHandle($0) }))
    }

}

#endif
