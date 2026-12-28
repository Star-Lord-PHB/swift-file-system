# ``SwiftAsyncFileSystem``

Asynchronous APIs for path-based operations, file and directory handles, and recursive directory operations.

## Overview

``AsyncFileSystem`` performs operations on the items at paths, such as reading and writing their metadata, and creating, copying, moving and removing them. File and directory handles, such as ``AsyncReadFileHandle`` and ``AsyncDirectoryHandle``, open an item at a path when they are created. The operations run on an ``AsyncFileSystemExecutor``, an elastic thread pool. Most of them check for task cancellation before they start, and the recursive operations also check while they run. SwiftFileSystem provides the same operations as synchronous functions.

The options, error strategies and results that this module shares with SwiftFileSystem are declared in SwiftFileSystemCommon. The metadata, errors, byte buffers and low-level handles are declared in FileSystemCore. This module re-exports both modules, and their types are documented there.

## Topics

### Path-Based Operations

- ``AsyncFileSystem``
- ``AsyncFileSystemProtocol``
- <doc:RecursiveCopy>

### File Handles

- ``AsyncReadFileHandle``
- ``AsyncWriteFileHandle``
- ``AsyncReadWriteFileHandle``
- ``AsyncAppendHandle``
- ``AsyncStreamingReadHandle``
- ``AsyncStreamingWriteHandle``
- ``AsyncStreamingReadWriteHandle``

### Directory Handles and Traversal

- ``AsyncDirectoryHandle``
- ``AsyncDirectoryEntryRecursiveSequence``

### File Handle Protocols

- ``AsyncFileHandleProtocol``
- ``ExecutorSupportedAsyncFileHandleProtocol``
- ``AutoSynthesisAsyncFileHandleProtocol``
- ``SystemHandleSupportedAsyncFileHandleProtocol``
- ``AsyncPositionalReadFileHandleProtocol``
- ``AsyncPositionalWriteFileHandleProtocol``
- ``AsyncSequentialReadFileHandleProtocol``
- ``AsyncSequentialWriteFileHandleProtocol``
- ``AsyncMutatingSequentialReadFileHandleProtocol``
- ``AsyncMutatingSequentialWriteFileHandleProtocol``
- ``AsyncMutatingSeekableFileHandleProtocol``
- ``AsyncAppendableFileHandleProtocol``
- ``AsyncResizableFileHandleProtocol``
- ``AsyncPersistentFileHandleProtocol``
- ``AsyncDirectoryHandleProtocol``

### Executor

- ``AsyncFileSystemExecutor``
- ``MonotonicDuration``

### Looking Up Accounts

- ``AsyncPlatformAccountSystem``
- ``AsyncPlatformAccountSystemProtocol``

### Shared Options, Error Strategies and Results

Documented in SwiftFileSystemCommon.

- ``FileHandleOpenOptions``
- ``SeekOrigin``
- ``CopyItemOptions``
- ``MetadataCopyOptions``
- ``ExistingTargetOption``
- ``RecursiveCopyItem``
- ``RecursiveCopyItemAction``
- ``RecursiveCopyErrorStrategyProtocol``
- ``RecursiveCopyAbortOnErrorStrategy``
- ``RecursiveCopyCollectAndThrowStrategy``
- ``RecursiveCopyCollectAndReturnStrategy``
- ``RecursiveCopyIgnoreAllStrategy``
- ``RecursiveCopyResult``
- ``DirectoryEnumerationOptions``
- ``DirectoryEntryRecursiveSequenceElement``
- ``AccessCheckMode``
- ``AccountNameResolvePreference``
- ``PlatformExtendedAttributeName``
- ``ExtendedAttributeScope``

### Metadata, Errors and Low-Level Types

Documented in FileSystemCore.

- ``FileInfo``
- ``FileKind``
- ``WindowsReparseTag``
- ``FileTimes``
- ``FileTimeSpec``
- ``FileIdentifier``
- ``PlatformIdentity``
- ``PlatformFileAttributes``
- ``PlatformSpecificFlagsProtocol``
- ``NativePlatformSpecificFlagsProtocol``
- ``UnavailablePlatformSpecificFlagsProtocol``
- ``PosixRawExtendedAttributeNameList``
- ``DirectoryEntry``
- ``PlatformError``
- ``PlatformErrorKind``
- ``LowLevelError``
- ``SystemErrorCode``
- ``UnsafeSystemHandle``
- ``UnsafeHandleContext``
- ``WindowsAccessMask``
- ``PosixPollEvent``
- ``PosixPollEventToMonitor``
- ``ByteBuffer``
- ``PlatformInteropTypes``

### Paths and Permissions

Documented in the SystemPackage module of swift-system.

- ``FilePath``
- ``FilePermissions``
