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

}

#endif
