//
//  PositionalHandleAccessor.swift
//  swift-file-system
//
//  Created by SerikaPHB  on 2026/9/2.
//

import FileSystemCore
import SystemPackage



struct PositionalHandleAccessor
: ~Escapable
, MutatingSequentialReadFileHandleProtocol
, MutatingSequentialWriteFileHandleProtocol, MutatingSeekableFileHandleProtocol
, ResizableFileHandleProtocol, PersistentFileHandleProtocol
, SystemHandleSupportedFileHandleProtocol {

    let context: UnsafeHandleContext.View
    let path: FilePath

    private(set) var currentOffset: Int64 = 0


    @_lifetime(borrow unsafeHandleContext)
    init(unsafeHandleContext: borrowing UnsafeHandleContext, path: FilePath) {
        self.context = unsafeHandleContext.view
        self.path = path
    }


    var unsafeHandleContext: UnsafeHandleContext.View {
        @_lifetime(copy self) get { context }
    }


    @discardableResult
    @_lifetime(self: copy self)
    mutating func seek(to offset: Int64, relativeTo origin: SeekOrigin = .beginning) throws(PlatformError) -> Int64 {
        let newOffset = try catchLowLevelError(operation: .seekHandle(openedPath: path, offset: offset, origin: origin)) { () throws(LowLevelError) in
            switch origin {
            case .current:
                try UnsafeHandleContext.View.trySeek(from: self.currentOffset, by: offset)
            case .beginning:
                try UnsafeHandleContext.View.trySeek(from: 0, by: offset)
            case .end:
                try context.withUnsafeSystemHandle { handle throws(LowLevelError) in
                    try UnsafeHandleContext.View.trySeek(from: .init(handle.info().size), by: offset)
                }
            }
        }
        self.currentOffset = newOffset
        return newOffset
    }


    @_lifetime(self: copy self)
    @_lifetime(buffer: copy buffer)
    mutating func read(into buffer: inout MutableRawSpan) throws(PlatformError) -> Int64 {
        let currentOffset = self.currentOffset
        return try catchLowLevelError(operation: .readHandle(openedPath: path, offset: currentOffset)) { () throws(LowLevelError) in
            do throws(LowLevelError) {
                let bytesRead = try context.withUnsafeSystemHandle { (handle) throws(LowLevelError) in
                    try handle.pread(into: &buffer, from: currentOffset)
                }
                self.currentOffset = currentOffset + bytesRead
                return bytesRead
            } catch {
                #if canImport(WinSDK)
                if error.systemCode == .handleEOF { return 0 }
                #endif
                throw error
            }
        }
    }


    @discardableResult
    @_lifetime(self: copy self)
    mutating func write(_ buffer: RawSpan) throws(PlatformError) -> Int64 {
        let currentOffset = self.currentOffset
        return try catchLowLevelError(operation: .writeHandle(openedPath: path, offset: currentOffset)) { () throws(LowLevelError) in
            let bytesWritten = try context.withUnsafeSystemHandle { (handle) throws(LowLevelError) in
                try handle.pwrite(contentsOf: buffer, to: currentOffset)
            }
            self.currentOffset = currentOffset + bytesWritten
            return bytesWritten
        }
    }

}
