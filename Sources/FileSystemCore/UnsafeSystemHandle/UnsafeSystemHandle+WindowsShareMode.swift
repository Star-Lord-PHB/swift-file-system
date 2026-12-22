import PlatformCLib



extension UnsafeSystemHandle {

    /// What other opens of an item can do while a handle to it is open on Windows.
    ///
    /// It is the `dwShareMode` argument of `CreateFileW`. On Windows, this type conforms to `OptionSet` and
    /// `Hashable` and holds the native share mode. On other platforms the share mode has no effect, never holds any
    /// flags, and every query returns `false`.
    ///
    /// - Seealso: [CreateFileW function][createfilew]
    ///
    /// [createfilew]: https://learn.microsoft.com/windows/win32/api/fileapi/nf-fileapi-createfilew
    public struct WindowsShareMode: PlatformSpecificFlagsProtocol {

        #if canImport(WinSDK)

        /// The native share mode.
        public let rawValue: UInt32

        /// Creates a share mode from a native one.
        ///
        /// - Parameter rawValue: The native share mode. It isn't checked.
        @inlinable
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// Lets other opens read the item.
        ///
        /// Mapped to `FILE_SHARE_READ`.
        public static var read: Self { .init(rawValue: DWORD(FILE_SHARE_READ)) }

        /// Lets other opens write to the item.
        ///
        /// Mapped to `FILE_SHARE_WRITE`.
        public static var write: Self { .init(rawValue: DWORD(FILE_SHARE_WRITE)) }

        /// Lets other opens delete or rename the item.
        ///
        /// Mapped to `FILE_SHARE_DELETE`.
        public static var delete: Self { .init(rawValue: DWORD(FILE_SHARE_DELETE)) }

        #else

        /// Creates an empty share mode.
        @inlinable
        public init() {}

        /// Lets other opens read the item.
        ///
        /// Mapped to `FILE_SHARE_READ` on Windows.
        public static var read: Self { .init() }

        /// Lets other opens write to the item.
        ///
        /// Mapped to `FILE_SHARE_WRITE` on Windows.
        public static var write: Self { .init() }

        /// Lets other opens delete or rename the item.
        ///
        /// Mapped to `FILE_SHARE_DELETE` on Windows.
        public static var delete: Self { .init() }

        #endif

    }

}

#if canImport(WinSDK)
extension UnsafeSystemHandle.WindowsShareMode: OptionSet, Hashable {}
#else
extension UnsafeSystemHandle.WindowsShareMode: UnavailablePlatformSpecificFlagsProtocol {}
#endif
