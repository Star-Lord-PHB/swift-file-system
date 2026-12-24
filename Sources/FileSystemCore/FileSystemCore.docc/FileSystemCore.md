# ``FileSystemCore``

Low-level file handles and the types they work with, such as metadata, errors and byte buffers.

## Overview

``UnsafeSystemHandle`` wraps a file handle or descriptor of the platform and calls the system functions on it directly. ``ByteBuffer`` holds the bytes that are read and written. Most of the other types describe items and errors, such as the metadata of an item, an entry of a directory and an error.

The SwiftFileSystem and SwiftAsyncFileSystem modules build path-based operations, file and directory handles, and recursive operations on this module. Both of them re-export it, so you don't need to import it when you use one of them. Depend on this module alone when you only need the low-level handles.

## Topics

### Low-Level Handles

- ``UnsafeSystemHandle``
- ``UnsafeHandleContext``
- ``WindowsAccessMask``
- ``PosixPollEvent``
- ``PosixPollEventToMonitor``

### Errors

- ``PlatformError``
- ``PlatformErrorKind``
- ``LowLevelError``
- ``SystemErrorCode``

### Item Metadata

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

### Directory Entries

- ``DirectoryEntry``

### Buffers

- ``ByteBuffer``

### Platform Interoperability

- ``PlatformInteropTypes``

### Paths and Permissions

Documented in the SystemPackage module of swift-system.

- ``FilePath``
- ``FilePermissions``
