# ``SwiftFileSystemCommon``

Options, error strategies and results shared by SwiftFileSystem and SwiftAsyncFileSystem.

## Overview

The synchronous module SwiftFileSystem and the asynchronous module SwiftAsyncFileSystem take and return the same options and results, which this module declares. Both of them re-export it. Import one of them instead of this module, which is not a separate product. This module re-exports FileSystemCore, whose types are documented there.

## Topics

### File Handles

- ``FileHandleOpenOptions``
- ``SeekOrigin``

### Copying and Moving Items

- <doc:RecursiveCopy>
- ``CopyItemOptions``
- ``MetadataCopyOptions``
- ``ExistingTargetOption``
- ``RecursiveCopyItem``
- ``RecursiveCopyItemAction``

### Handling the Errors of a Recursive Copy

- ``RecursiveCopyErrorStrategyProtocol``
- ``RecursiveCopyAbortOnErrorStrategy``
- ``RecursiveCopyCollectAndThrowStrategy``
- ``RecursiveCopyCollectAndReturnStrategy``
- ``RecursiveCopyIgnoreAllStrategy``
- ``RecursiveCopyResult``

### Enumerating Directories

- ``DirectoryEnumerationOptions``
- ``DirectoryEntryRecursiveSequenceElement``

### Checking Access and Looking Up Accounts

- ``AccessCheckMode``
- ``AccountNameResolvePreference``

### Extended Attributes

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
