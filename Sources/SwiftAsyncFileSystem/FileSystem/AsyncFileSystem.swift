//
//  AsyncFileSystem.swift
//  swift-file-system
//
//  Created by SerikaPHB  on 2026/8/28.
//

import SwiftFileSystem


/// Path-based file system APIs
public struct AsyncFileSystem: AsyncFileSystemProtocol {

    /// The executor for executing the IO operations
    public let executor: AsyncFileSystemExecutor
    let fileSystem: FileSystem

    #if os(watchOS)
    package static let defaultMultiStepExecTimeSlice: MonotonicDuration = .milliseconds(5)
    #else
    package static let defaultMultiStepExecTimeSlice: MonotonicDuration = .milliseconds(10)
    #endif


    public init(executor: AsyncFileSystemExecutor = .defaultExecutor) {
        precondition(executor.state == .running, "AsyncFileSystem requires a running executor")
        self.executor = executor
        self.fileSystem = .init()
    }

}



extension AsyncFileSystem {

    @concurrent
    public func itemExists(at path: FilePath, followSymlink: Bool = true) async -> Bool {
        return await executor.run {
            fileSystem.itemExists(at: path, followSymlink: followSymlink)
        }
    }


    @concurrent
    public func createFile(
        at path: FilePath,
        replaceExisting: Bool = false,
        permissions: FilePermissions? = nil,
        contents: ByteBuffer? = nil
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.createFile(at: path, replaceExisting: replaceExisting, permissions: permissions, contents: contents)
        }.getThrowingPlatformError(operation: .createFile(path))
    }


    @concurrent
    public func createDirectory(
        at path: FilePath,
        withIntermediateDirectories: Bool = false,
        permissions: FilePermissions? = nil
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.createDirectory(at: path, withIntermediateDirectories: withIntermediateDirectories, permissions: permissions)
        }.getThrowingPlatformError(operation: .createDirectory(path))
    }


    #if canImport(WinSDK)

    @concurrent
    public func createFile(
        at path: FilePath,
        replaceExisting: Bool = false,
        permissions: WindowsRawSecurityDescriptor.View,
        contents: ByteBuffer? = nil
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.createFile(at: path, replaceExisting: replaceExisting, permissions: permissions, contents: contents)
        }.getThrowingPlatformError(operation: .createFile(path))
    }


    @concurrent
    public func createDirectory(
        at path: FilePath,
        withIntermediateDirectories: Bool = false,
        permissions: WindowsRawSecurityDescriptor.View
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.createDirectory(at: path, withIntermediateDirectories: withIntermediateDirectories, permissions: permissions)
        }.getThrowingPlatformError(operation: .createDirectory(path))
    }

    #endif


    @concurrent
    public func moveItem(
        at srcPath: FilePath,
        to dstPath: FilePath,
        onExistingTarget targetExistOption: FileOperationOptions.CopyTargetExistOption = .overwrite
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.moveItem(at: srcPath, to: dstPath, onExistingTarget: targetExistOption)
        }.getThrowingPlatformError(operation: .move(srcPath: srcPath, dstPath: dstPath))
    }


    @concurrent
    public func contentsOfDirectory(
        at path: FilePath,
        options: FileOperationOptions.DirectoryTraversalOption = []
    ) async throws(PlatformError) -> [DirectoryEntry] {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.contentsOfDirectory(at: path, options: options)
        }.getThrowingPlatformError(operation: .readDirectory(path))
    }


    @concurrent
    public func createSymlink(at path: FilePath, pointingTo destPath: FilePath) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.createSymlink(at: path, pointingTo: destPath)
        }.getThrowingPlatformError(operation: .createSymlink(linkPath: path, dstPath: destPath))
    }


    @concurrent
    public func createHardLink(at path: FilePath, for existingPath: FilePath) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.createHardLink(at: path, for: existingPath)
        }.getThrowingPlatformError(operation: .createHardLink(linkPath: path, existingPath: existingPath))
    }


    @concurrent
    public func destinationOfSymlink(at path: FilePath, recursive: Bool = true) async throws(PlatformError) -> FilePath {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.destinationOfSymlink(at: path, recursive: recursive)
        }.getThrowingPlatformError(operation: recursive ? .recursiveResolveSymlink(path) : .readSymlink(path))
    }

}
