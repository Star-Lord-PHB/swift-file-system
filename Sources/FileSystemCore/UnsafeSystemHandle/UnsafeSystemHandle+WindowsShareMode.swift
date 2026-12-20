import PlatformCLib



extension UnsafeSystemHandle {

    /// What other opens of an item can do while a handle to it is open on Windows.
    ///
    /// It is the `dwShareMode` argument of `CreateFileW`. On other platforms the share mode has no effect. Every value
    /// is 0 there, so `contains(_:)` is always `true` and all values are equal.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public struct WindowsShareMode: Sendable, OptionSet, Hashable {

        /// The native share mode.
        ///
        /// It is always 0 on other platforms.
        public let rawValue: UInt32

        /// Creates a share mode from a native one.
        ///
        /// - Parameter rawValue: The native share mode. It isn't checked. On other platforms it is dropped, and the
        ///   share mode is 0.
        public init(rawValue: UInt32) {
            #if canImport(WinSDK)
            self.rawValue = rawValue
            #else
            self.rawValue = 0
            #endif
        }

        /// Lets other opens read the item.
        ///
        /// Mapped to `FILE_SHARE_READ`, and 0 on other platforms.
        public static var read: Self {
            #if canImport(WinSDK)
            .init(rawValue: DWORD(FILE_SHARE_READ))
            #else
            .init(rawValue: 0)
            #endif
        }

        /// Lets other opens write to the item.
        ///
        /// Mapped to `FILE_SHARE_WRITE`, and 0 on other platforms.
        public static var write: Self {
            #if canImport(WinSDK)
            .init(rawValue: DWORD(FILE_SHARE_WRITE))
            #else
            .init(rawValue: 0)
            #endif
        }

        /// Lets other opens delete or rename the item.
        ///
        /// Mapped to `FILE_SHARE_DELETE`, and 0 on other platforms.
        public static var delete: Self {
            #if canImport(WinSDK)
            .init(rawValue: DWORD(FILE_SHARE_DELETE))
            #else
            .init(rawValue: 0)
            #endif
        }

    }

}
