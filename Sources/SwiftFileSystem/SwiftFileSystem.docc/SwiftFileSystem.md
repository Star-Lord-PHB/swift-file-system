# ``SwiftFileSystem``

Synchronous APIs for path-based operations, file and directory handles, and recursive directory operations.

## Overview

``FileSystem`` performs operations on the items at paths, such as reading and writing their metadata, and creating, copying, moving and removing them. File and directory handles, such as ``ReadFileHandle`` and ``DirectoryHandle``, open an item at a path when they are created. SwiftAsyncFileSystem provides the same operations as asynchronous functions.

The options, error strategies and results that this module shares with SwiftAsyncFileSystem are declared in SwiftFileSystemCommon. The metadata, errors, byte buffers and low-level handles are declared in FileSystemCore. This module re-exports both modules, and their types are documented there.

## Topics

### Path-Based Operations

- ``FileSystem``
- ``FileSystemProtocol``
- <doc:RecursiveCopy>

### File Handles

- ``ReadFileHandle``
- ``WriteFileHandle``
- ``ReadWriteFileHandle``
- ``AppendHandle``
- ``StreamingReadHandle``
- ``StreamingWriteHandle``
- ``StreamingReadWriteHandle``

### Directory Handles and Traversal

- ``DirectoryHandle``
- ``DirectoryEntryRecursiveSequence``

### File Handle Protocols

- ``FileHandleProtocol``
- ``SystemHandleSupportedFileHandleProtocol``
- ``PositionalReadFileHandleProtocol``
- ``PositionalWriteFileHandleProtocol``
- ``SequentialReadFileHandleProtocol``
- ``SequentialWriteFileHandleProtocol``
- ``MutatingSequentialReadFileHandleProtocol``
- ``MutatingSequentialWriteFileHandleProtocol``
- ``SeekableFileHandleProtocol``
- ``MutatingSeekableFileHandleProtocol``
- ``AppendableFileHandleProtocol``
- ``ResizableFileHandleProtocol``
- ``PersistentFileHandleProtocol``
- ``DirectoryHandleProtocol``

### Looking Up Accounts

- ``PlatformAccountSystem``
- ``PlatformAccountSystemProtocol``

### Initializers Added to FileSystemCore Types

Initializers of `FileInfo` and `UnsafeSystemHandle.OpenOptions.Creation` that this module adds.

- ``FileInfo/init(forItemAt:followSymlink:)``
- ``UnsafeSystemHandle/OpenOptions/Creation/init(_:truncate:)``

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
