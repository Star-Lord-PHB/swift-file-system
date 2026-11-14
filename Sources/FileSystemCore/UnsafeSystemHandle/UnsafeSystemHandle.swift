import SystemPackage
import PlatformCLib



/// Unsafe low-level wrapper of a system file handle / descriptor. 
public struct UnsafeSystemHandle: ~Copyable {

    #if canImport(WinSDK)
    public typealias SystemHandleType = WinSDK.HANDLE
    #else 
    public typealias SystemHandleType = CInt
    #endif

    package let unsafeRawHandle: SystemHandleType


    /// Create an instance by owning the lifetime of an raw handle / descriptor
    /// 
    /// - Parameter handle: The raw handle / descriptor to own
    /// 
    /// - Warning: The caller should ensure that this instance is the only owner of this handle
    ///            and the caller itself should not use this handle afterwards.
    public init(owningRawHandle handle: SystemHandleType) {
        self.unsafeRawHandle = handle
    }


    deinit {
        try? UnsafeSystemHandle(owningRawHandle: self.unsafeRawHandle).close()
    }


    /// End the lifetime of this instance and get the raw handle / descriptor it manages.
    /// 
    /// - Returns: The raw handle / descriptor managed by this instance.
    /// 
    /// - Attention: The caller is responsible for managing the lifetime of the returned handle / descriptor
    public consuming func take() -> SystemHandleType {
        let handle = self.unsafeRawHandle
        discard self
        return handle
    }


    package func unownedHandle() -> UnsafeUnownedSystemHandle {
        return .init(unsafeRawHandle: unsafeRawHandle)
    }


    /// Access the raw handle / descriptor managed by this instance in a closure.
    /// 
    /// - Parameter operation: The closure for accessing the raw handle / descriptor
    /// 
    /// - Warning: Do not return or store the received raw handle / descriptor outside the closure
    public func withUnsafeRawHandle<T: ~Copyable, E: Error>(_ operation: (SystemHandleType) throws(E) -> T) throws(E) -> T {
        return try operation(unsafeRawHandle)
    }

    package static func withTempHandle<R: ~Copyable, E: Error>(
        borrowing unsafeRawHandle: SystemHandleType, 
        operation: (borrowing UnsafeSystemHandle) throws(E) -> R
    ) throws(E) -> R {
        let unsafeTmpHandle = UnsafeSystemHandle(owningRawHandle: unsafeRawHandle)
        do {
            let result = try operation(unsafeTmpHandle)
            _ = unsafeTmpHandle.take()      // This consumes the tmp handle without closing it
            return result
        } catch {
            _ = unsafeTmpHandle.take()      // This consumes the tmp handle without closing it
            throw error
        }
    }

}



package struct UnsafeUnownedSystemHandle: ~Escapable {

    #if canImport(WinSDK)
    public typealias SystemHandleType = WinSDK.HANDLE
    #else 
    public typealias SystemHandleType = CInt
    #endif

    package let unsafeRawHandle: SystemHandleType

    package func withOwnedHandle<R: ~Copyable, E: Error>(
        _ operation: (borrowing UnsafeSystemHandle) throws(E) -> R
    ) throws(E) -> R {
        let unsafeTmpHandle = UnsafeSystemHandle(owningRawHandle: unsafeRawHandle)
        do {
            let r = try operation(unsafeTmpHandle)
            _ = unsafeTmpHandle.take()      // This consumes the tmp handle without closing it
            return r
        } catch {
            _ = unsafeTmpHandle.take()      // This consumes the tmp handle without closing it
            throw error
        }
    }

}
