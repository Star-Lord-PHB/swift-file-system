import SwiftFileSystem
import struct FileSystemCore.UnsafeUnownedSystemHandle


extension UnsafeUnownedSystemHandle {

    @concurrent
    func withOwnedHandle<R: ~Copyable, E: Error>(
        _ operation: @concurrent (borrowing UnsafeSystemHandle) async throws(E) -> R
    ) async throws(E) -> R {
        let tmpHandle = UnsafeSystemHandle(owningRawHandle: self.unsafeRawHandle)
        do {
            let r = try await operation(tmpHandle)
            _ = tmpHandle.take()
            return r
        } catch {
            _ = tmpHandle.take()
            throw error
        }
    }

}



extension UnsafeHandleContext.View {

    @concurrent
    func withUnsafeSystemHandle<R: ~Copyable, E: Error>(
        _ body: @concurrent (borrowing UnsafeSystemHandle) async throws(E) -> R
    ) async throws(E) -> R {
        try await unownedSystemHandle.withOwnedHandle(body)
    }

}
