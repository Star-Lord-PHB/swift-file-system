//
//  AsyncFileSystem+FileInfo.swift
//  swift-file-system
//
//  Created by SerikaPHB  on 2026/8/28.
//

import SwiftFileSystem


extension AsyncFileSystem {

    @concurrent
    public func info(ofItemAt path: FilePath, followSymlink: Bool = true) async throws(PlatformError) -> FileInfo {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.info(ofItemAt: path, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .fetchFileInfo(path, followSymlink: followSymlink))
    }


    @concurrent
    public func setTimes(
        forItemAt path: FilePath,
        access: FileTimeSpec? = nil,
        modification: FileTimeSpec? = nil,
        creation: FileTimeSpec? = nil,
        followSymlink: Bool = true
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.setTimes(
                forItemAt: path,
                access: access,
                modification: modification,
                creation: creation,
                followSymlink: followSymlink
            )
        }.getThrowingPlatformError(operation: .setTimes(path, followSymlink: followSymlink))
    }


    @concurrent
    public func setAttributes(
        forItemAt path: FilePath,
        attributes: PlatformFileAttributes,
        followSymlink: Bool = true
    ) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.setAttributes(forItemAt: path, attributes: attributes, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .setAttributes(path, followSymlink: followSymlink))
    }


    #if os(Linux) || os(Android)

    @concurrent
    public func inodeFlags(ofItemAt path: FilePath, followSymlink: Bool = true) async throws(PlatformError) -> LinuxInodeFlags {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.inodeFlags(ofItemAt: path, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .fetchInodeFlags(path, followSymlink: followSymlink))
    }


    @concurrent
    public func setInodeFlags(forItemAt path: FilePath, flags: LinuxInodeFlags, followSymlink: Bool = true) async throws(PlatformError) {
        return try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.setInodeFlags(forItemAt: path, flags: flags, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .setInodeFlags(path, followSymlink: followSymlink))
    }

    #endif

}
