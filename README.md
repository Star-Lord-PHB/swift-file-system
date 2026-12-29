# Swift FileSystem

[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FStar-Lord-PHB%2Fswift-file-system%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/Star-Lord-PHB/swift-file-system) [![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FStar-Lord-PHB%2Fswift-file-system%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/Star-Lord-PHB/swift-file-system)

A cross-platform Swift package that provides both synchronous and asynchronous APIs for filesystem operations.


## Introduction

Swift FileSystem is a cross-platform library for working with files, directories and their metadata in Swift. It covers path-based operations, file handles, recursive traversal, copy and removal, with all of them offered in both a synchronous and an asynchronous flavor, and is available on Darwin, Linux, Android and Windows.

Rather than building on Foundation or NIO, the library talks to each platform's native system calls directly and exposes them through modern Swift features: typed throws, non-copyable resource management, span-based I/O and Swift concurrency. Even so, the APIs are still kept simple. If you have used Foundation's `FileManager` or swift-nio's `NIOFileSystem`, the API will feel familiar.

Where behavior can be made consistent across platforms, it is, but where it cannot (or should not), the differences are surfaced instead of hidden. Platform-specific APIs such as POSIX permissions, Linux inode flags and Windows security descriptors are also available when you need them.

**Attention:** The project has not reached 1.0 yet, so its APIs may still change in source-breaking ways between minor versions. Consider depending on it with `.upToNextMinor(from:)` and reviewing the changes when upgrading.


## Key Features

- Separate modules for synchronous and asynchronous APIs: if you don't need the async APIs, depend on the synchronous module only. This also helps on platforms where the async executor cannot create threads.
- Cross-platform support for Darwin, Linux, Android and Windows, with a "mostly" unified set of APIs. Some platform-specific APIs that cannot be unified (e.g. Windows security descriptors and SIDs) are also provided for advanced use.
- Resource management with Swift's `~Copyable` and lifetime dependency.
- Typed throws with a unified `PlatformError` error type that includes the semantic kind and operation context of the error. The low-level APIs throw `LowLevelError`, which carries the same semantic kind.
- Modern Swift concurrency support with an elastic thread pool executor, and cancellation for long-running operations (e.g. recursive directory copy and removal).
- Built directly on native system calls without depending on Foundation. When you do need to work with Foundation, the `SwiftFileSystemFoundationCompat` module provides some bridges for common Foundation types.
- File handles are split by capability, with handles for positional I/O, streaming I/O, appending and directories. Positional handles can also derive sequential views with independent cursors.
- Extensibility through a low-level wrapper over the native file handle (`UnsafeSystemHandle`), on which the high-level APIs are built. You can use it to reach platform features the high-level APIs don't cover.
- Span-based APIs that read into and write from caller-owned memory.
- Recursive directory traversal with skip controls, recursive copy with per-item filtering, configurable error strategies and platform-aware metadata preservation, and recursive removal.
- Cross-platform extended attribute APIs for both path-based operations and file handles.
- Additional APIs for account lookup and Windows effective access evaluation.


## Modules

| Module | Description |
| --- | --- |
| `SwiftAsyncFileSystem` | The recommended module to use. Asynchronous APIs for path-based operations, file / directory handles and recursive directory operations, running on an elastic thread pool executor with support for task cancellation. |
| `SwiftFileSystem` | Synchronous APIs for path-based operations, file / directory handles and recursive directory operations. Use it when you explicitly need synchronous calls (e.g. on platforms where the async executor cannot create threads). |
| `SwiftFileSystemCommon` | Options, error strategies and results shared by both modules above, such as the options and the result of a recursive copy. Both of them re-export it, so importing it directly is not recommended. It is not a separate product. |
| `FileSystemCore` | Low-level file handles (`UnsafeSystemHandle`) and the types they work with, such as metadata, errors and `ByteBuffer`. All the modules above re-export it. Depend on it alone when you only need the low-level handles. |
| `SwiftFileSystemFoundationCompat` | Foundation bridging for common types and protocols such as `DataProtocol`, `ContiguousBytes`, `Date` and string encoding. |

`SwiftAsyncFileSystem` and `SwiftFileSystem` are meant to be alternatives: pick the one that fits your project. Using both in the same project is rarely necessary, so `SwiftAsyncFileSystem` does not re-export `SwiftFileSystem`.


## Documentation

The API documentation of each module is hosted on the Swift Package Index:

- [SwiftAsyncFileSystem](https://swiftpackageindex.com/star-lord-phb/swift-file-system/~/documentation/swiftasyncfilesystem)
- [SwiftFileSystem](https://swiftpackageindex.com/star-lord-phb/swift-file-system/~/documentation/swiftfilesystem)
- [SwiftFileSystemCommon](https://swiftpackageindex.com/star-lord-phb/swift-file-system/~/documentation/swiftfilesystemcommon)
- [FileSystemCore](https://swiftpackageindex.com/star-lord-phb/swift-file-system/~/documentation/filesystemcore)
- [SwiftFileSystemFoundationCompat](https://swiftpackageindex.com/star-lord-phb/swift-file-system/~/documentation/swiftfilesystemfoundationcompat)


## Installation

**Requirements:** Swift 6.2+

**Supported platforms:**

| Platform | Minimum Version | Status |
| --- | --- | --- |
| macOS | 10.15 | [![macOS tests](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/macos.yml?branch=main&event=push&label=tests)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/macos.yml?query=branch%3Amain+event%3Apush) |
| iOS | 13 | [![iOS simulator tests](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/ios.yml?branch=main&event=push&label=simulator%20tests)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/ios.yml?query=branch%3Amain+event%3Apush) |
| tvOS | 13 | [![tvOS build](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/tvos-watchos-visionos.yml?branch=main&event=push&label=build)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/tvos-watchos-visionos.yml?query=branch%3Amain+event%3Apush) |
| watchOS | 6 | [![watchOS build](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/tvos-watchos-visionos.yml?branch=main&event=push&label=build)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/tvos-watchos-visionos.yml?query=branch%3Amain+event%3Apush) |
| visionOS | 1 | [![visionOS build](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/tvos-watchos-visionos.yml?branch=main&event=push&label=build)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/tvos-watchos-visionos.yml?query=branch%3Amain+event%3Apush) |
| Linux | | [![Linux tests](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/linux.yml?branch=main&event=push&label=tests)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/linux.yml?query=branch%3Amain+event%3Apush) |
| Linux (Static Linux SDK) | | [![Linux (Static Linux SDK) build](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/static-linux-sdk.yml?branch=main&event=push&label=build)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/static-linux-sdk.yml?query=branch%3Amain+event%3Apush) |
| Android | | [![Android tests](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/android.yml?branch=main&event=push&label=tests)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/android.yml?query=branch%3Amain+event%3Apush) |
| Windows | | [![Windows tests](https://img.shields.io/github/actions/workflow/status/Star-Lord-PHB/swift-file-system/windows.yml?branch=main&event=push&label=tests)](https://github.com/Star-Lord-PHB/swift-file-system/actions/workflows/windows.yml?query=branch%3Amain+event%3Apush) |

Add this package to the dependencies of your SPM project:

```swift
.package(url: "https://github.com/Star-Lord-PHB/swift-file-system", .upToNextMinor(from: "0.6.0"))
```

Add the module you need to your target's dependencies:

```swift
.target(
    name: "MyTarget",
    dependencies: [
        .product(name: "SwiftAsyncFileSystem", package: "swift-file-system"),
    ]
)
```

In your source file, import the module:

```swift
import SwiftAsyncFileSystem
```


## Examples

Unless stated otherwise, the examples below use `SwiftAsyncFileSystem` and are written as the body of an `async throws` function, with any `import` lines placed at the top of the file. Paths are `FilePath` values, so string literals work wherever a path is expected, and relative paths are resolved from the current working directory.

### Creating Files and Directories

```swift
let fs = AsyncFileSystem()

// Create a file with some contents. This fails with `.alreadyExists`
// if the file exists, unless `replaceExisting` is true.
try await fs.createFile(at: "file.txt", contents: ByteBuffer("Hello Swift FileSystem!".utf8))

// Create a directory together with any missing parent directories
try await fs.createDirectory(at: "dir/subdir", withIntermediateDirectories: true)

// Create a file with the POSIX permissions rw-------
try await fs.createFile(at: "secret.txt", permissions: .ownerReadWrite)
```

File contents are passed as a `ByteBuffer`, the library's growable byte container. It is a collection of `UInt8`, so it can be created from any sequence of bytes, such as the UTF-8 view of a string above, and turned back into text with `String(decoding:as:)`.

On Windows, `FilePermissions` is only approximated with an access control list, and entries inherited from the parent directory still apply. For exact control, pass a security descriptor instead (see [Windows Security Descriptors](#windows-security-descriptors)).

### Reading Metadata

`FileInfo` holds the basic metadata of an item: its type and size, its timestamps, an identifier made of its file ID and device ID, and the platform's own file attributes. The creation time is optional, because not every platform or file system records it.

#### From a Path

```swift
let fs = AsyncFileSystem()
let info = try await fs.info(ofItemAt: "file.txt")

print(
    """
    type: \(info.type)
    size: \(info.size)
    last access time: \(info.times.lastAccess)
    last modification time: \(info.times.lastModification)
    last status change time: \(info.times.lastChange)
    creation time: \(info.times.creation, default: "Not available")
    file identifier: \(info.fileIdentifier)
    file attributes: \(info.attributes)
    """
)
```

Like most path-based APIs, `info(ofItemAt:)` follows symbolic links. Pass `followSymlink: false` to get the metadata of the link itself.

To only check whether an item exists, use `itemExists(at:)`. It returns a `Bool` and never throws: an item that cannot be checked, for example because of missing permissions, counts as not existing.

```swift
let fs = AsyncFileSystem()

if await fs.itemExists(at: "file.txt") {
    print("file.txt exists")
}
```

#### From a Handle

All handle types share a set of metadata APIs. Besides `info()`, there are calls that read a single piece of metadata, such as `type()`, `times()` and `owner()`. They read the metadata of the item that is already open, without looking up its path again. Handles themselves are covered in [Reading and Writing Files](#reading-and-writing-files).

```swift
let handle = try await AsyncReadFileHandle(forFileAt: "file.txt")

let info = try await handle.info()
print("size: \(info.size)")

// Read single pieces of metadata
let type = try await handle.type()
let times = try await handle.times()
let (owner, group) = try await handle.owner()
print("type: \(type), last modification time: \(times.lastModification)")
print("owner: \(owner), group: \(group)")

try await handle.close()
```

### Reading and Writing Files

Handles are split by what they can do:

- `AsyncReadFileHandle`, `AsyncWriteFileHandle` and `AsyncReadWriteFileHandle` read and write at explicit offsets.
- `AsyncAppendHandle` always writes at the end of the file.
- `AsyncStreamingReadHandle`, `AsyncStreamingWriteHandle` and `AsyncStreamingReadWriteHandle` read and write in order, for items such as pipes and character devices.
- `AsyncDirectoryHandle` lists the entries of a directory.

Handles are non-copyable. `close()` closes a handle and reports any error. A handle that is not closed explicitly is closed when it goes out of scope, but any error is then ignored.

#### Reading and Writing at an Offset

```swift
// Create "notes.txt", or empty it if it already exists
let handle = try await AsyncReadWriteFileHandle(forFileAt: "notes.txt", options: .newFile())

try await handle.write(ByteBuffer("Hello, world!".utf8), toOffset: 0)
try await handle.write(ByteBuffer("Swift".utf8), toOffset: 7)

// Read up to 100 bytes. If the file ends first, fewer bytes come back.
let bytes = try await handle.read(fromOffset: 0, length: 100)
print(String(decoding: bytes, as: UTF8.self))    // Hello, Swift!

try await handle.close()
```

The `options` decide how the file is opened. For handles that write, the default, `.editFile()`, keeps the contents of an existing file and creates the file if it is missing, while `.newFile()` always starts from an empty file.

#### Reading Sequentially

Positional handles can hand out sequential views, each with its own cursor: `sequentialReader()` of a read handle, `sequentialWriter()` of a write handle and `sequentialAccessor()` of a read-write handle. Each read continues where the previous one stopped, and an empty buffer means the end of the file.

```swift
let handle = try await AsyncReadFileHandle(forFileAt: "file.txt")
var reader = handle.sequentialReader()

while true {
    let chunk = try await reader.read(length: 4096)
    if chunk.isEmpty { break }    // end of file
    print("read \(chunk.count) bytes")
}
// The handle is closed when it goes out of scope
```

#### Appending

`AsyncAppendHandle` creates the file if it is missing. Every append goes to the current end of the file, even when other handles append to the same file.

```swift
let log = try await AsyncAppendHandle(forFileAt: "app.log")

try await log.append(ByteBuffer("started\n".utf8))
try await log.append(ByteBuffer("finished\n".utf8))

try await log.close()
```

#### Reading into Your Own Buffer

Reads can also fill memory that you own, so that one buffer is reused for every read. Besides `ByteBuffer`, any memory exposed as a `MutableRawSpan` works.

```swift
let handle = try await AsyncReadFileHandle(forFileAt: "file.txt")
var buffer = ByteBuffer(count: 4096)    // a read fills at most these 4096 bytes
var offset: Int64 = 0

while true {
    let count = try await handle.read(fromOffset: offset, into: &buffer)
    if count == 0 { break }    // end of file
    // Only the first `count` bytes of `buffer` are new
    print("read \(count) bytes at offset \(offset)")
    offset += count
}

try await handle.close()
```

### Working with Directories

#### Listing a Directory

`contentsOfDirectory(at:)` returns the entries directly inside a directory, in no particular order and without `.` and `..`. Each entry has a name, a path relative to the listed directory and a type. A symbolic link is reported as a link, not as the item it points to.

```swift
let fs = AsyncFileSystem()

for entry in try await fs.contentsOfDirectory(at: "dir") {
    print("\(entry.name): \(entry.type)")    // e.g. "a.txt: regular file"
}
```

To read the entries lazily, for example from a very large directory, open an `AsyncDirectoryHandle` and go through its `entrySequence()`. The sequence is not an `AsyncSequence`, so `for try await` does not work with it; read it with an iterator instead:

```swift
let handle = try await AsyncDirectoryHandle(forDirAt: "dir")
var iterator = handle.entrySequence().makeAsyncIterator()

// Entries are read from the system in batches as the loop goes
while let entry = try await iterator.next() {
    print("\(entry.name): \(entry.type)")
}
// The handle is closed when it goes out of scope
```

#### Traversing a Directory Tree

`AsyncDirectoryEntryRecursiveSequence` walks a directory tree depth-first. Besides an `.entry` for each item, it reports `.leavingDir` after the contents of each subdirectory it enters. A failure below the starting directory arrives as an element instead of ending the walk, while a failure with the starting directory itself is thrown by `next()`. Paths are relative to the starting directory, and symbolic links are listed but not followed.

```swift
var iterator = AsyncDirectoryEntryRecursiveSequence(dirAt: "dir").makeAsyncIterator()

while let element = try await iterator.next() {
    switch element {
        case .entry(let entry):
            print("entry: \(entry.path), type: \(entry.type)")
            if entry.path == "subdir" {
                // Do not go into "dir/subdir"
                iterator.skipDescendants()
            }
        case .leavingDir(let path, nil):
            print("leaving dir: \(path)")
        case .leavingDir(let path, .some(let error)):
            print("leaving dir \(path) with error: \(error)")
        case .subTreeError(let path, let error):
            print("failed to enter a directory at \(path) with error: \(error)")
        case .entryError(let path, let error):
            print("failed to read an entry at \(path) with error: \(error)")
    }
}
```

`skipDescendants()` skips the directory whose entry was just returned, and `skipCurrentDir()` leaves the directory being read. For simple walks, the sequence also has `forEach`, `map`, `compactMap` and `reduce`:

```swift
// Collect the paths of all regular files in the tree
let sequence = AsyncDirectoryEntryRecursiveSequence(dirAt: "dir")
let files = try await sequence.compactMap { element -> FilePath? in
    guard case .entry(let entry) = element, entry.type == .regular else { return nil }
    return entry.path
}
print(files)
```

#### Well-Known Directories

`AsyncFileSystem` can look up common locations: the home, temporary and cache directories, the current working directory, and the path of the running executable.

```swift
let fs = AsyncFileSystem()

let home = try await fs.homeDirectoryPath()
let temp = try await fs.tempDirectoryPath()
print("home: \(home), temp: \(temp)")

// Build a path inside the temporary directory
let scratch = temp.appending("my-app")
try await fs.createDirectory(at: scratch, withIntermediateDirectories: true)
```

### Copying, Moving and Removing

#### Copying

`copyItem(at:to:)` copies a file, a symbolic link or a whole directory tree. The destination is the path of the copy itself, and its parent directory must exist. By default, existing files are replaced, existing directories are merged, and most of the metadata of each item, such as its permissions and timestamps, is copied as well. If anything fails, even just the metadata of an item, the copy goes on and throws a single error at the end.

```swift
let fs = AsyncFileSystem()

// Copy a file
try await fs.copyItem(at: "file.txt", to: "file_copy.txt")

// Copy a directory with everything inside it
try await fs.copyItem(at: "dir", to: "dir_copy")
```

Options choose what to do with existing items and which metadata to copy, and the error strategy chooses how failures are reported. With `.collectAndThrow(ignoringErrorsOf: .metadata)`, failures to copy metadata are ignored, and the copy only throws if something else fails. With `.collectAndReturn`, the copy does not throw and returns the errors it collected instead:

```swift
let fs = AsyncFileSystem()

let copyResult = await fs.copyItem(
    at: "dir",
    to: "dir_copy",
    options: .init(
        existingTarget: .error,
        // Copy only the permissions and the timestamps of each item
        metadataCopyOptions: [.permissions, .timestamps],
        // Set back the access time of each source item that the copy reads
        preserveSrcAccessTime: true
    ),
    errorStrategy: .collectAndReturn
)

if let errors = copyResult.itemErrors {
    print("Copy finished with errors:")
    for error in errors {
        let item = error.itemRelativePath.isEmpty ? "(root)" : error.itemRelativePath.string
        print("  - \(item): \(error.kind) when doing \(error.operation)")
    }
}
```

What a copy does with existing items, symbolic links and each kind of metadata differs between platforms. See the [Recursive Copy](https://swiftpackageindex.com/star-lord-phb/swift-file-system/~/documentation/swiftasyncfilesystem/recursivecopy) article for the details.

#### Moving and Removing

`moveItem(at:to:)` is a single rename, so it cannot move an item to another volume. By default, an existing file at the destination is replaced; pass `onExistingTarget: .error` to fail instead. `removeItem(at:)` removes a file, or a directory together with everything inside it. It never follows symbolic links: removing a link removes only the link.

```swift
let fs = AsyncFileSystem()

// Rename a file, replacing any existing "renamed.txt"
try await fs.moveItem(at: "file.txt", to: "renamed.txt")

// Remove a directory with everything inside it
try await fs.removeItem(at: "dir")
```

### Links

Symbolic links and hard links are created from paths. By default, `destinationOfSymlink(at:)` resolves every link along the path and returns an absolute path. With `recursive: false`, it only reads the target stored in the link.

```swift
let fs = AsyncFileSystem()

try await fs.createSymlink(at: "link.txt", pointingTo: "file.txt")

let destination = try await fs.destinationOfSymlink(at: "link.txt", recursive: false)
print(destination)    // file.txt

let linkInfo = try await fs.info(ofItemAt: "link.txt", followSymlink: false)
print(linkInfo.type)    // symbolic link

try await fs.createHardLink(at: "hardlink.txt", for: "file.txt")
```

On Windows, `createSymlink(at:pointingTo:)` requires Developer Mode or the privilege to create symbolic links.

### Handling Errors

Most APIs throw a `PlatformError` through typed throws, so a `catch` block gets one without casting. It carries a cross-platform `kind`, the `operation` that failed, and the native error code in `systemCode` when there is one.

```swift
let fs = AsyncFileSystem()

do {
    _ = try await fs.info(ofItemAt: "missing.txt")
} catch {
    print(error.kind)         // Item not found
    print(error.operation)    // fetchFileInfo(missing.txt)
}
```

Match directly on a `PlatformErrorKind` or use a `PlatformError.Matcher` (such as `.maybe(_:)` or `.systemCode(_:)`) to handle specific failures:

```swift
let fs = AsyncFileSystem()

do {
    try await fs.createFile(at: "file.txt", replaceExisting: false)
} catch .alreadyExists {
    print("File already exists")
} catch .maybe(.permissionDenied) {
    // `.maybe(_:)` also matches more general kinds that include it, such as
    // `.windows.permissionDeniedOrIsADirectory`, reported on Windows when
    // the error could mean either
    print("No permission to create file")
} catch {
    print("Other error case: \(error)")
}
```

### Cancellation

The async APIs follow task cancellation. Apart from `close()` and `itemExists(at:)`, which always run, an operation does not start if its task is already cancelled, and multi-step operations such as recursive copy and removal stop at their next check, without undoing what they have done so far. A cancelled operation throws a `PlatformError` of kind `.cancelled`, or, for a copy with `.collectAndReturn`, returns a result with `operationCancelled` set.

```swift
let fs = AsyncFileSystem()

let copyTask = Task {
    await fs.copyItem(at: "dir", to: "dir_copy", errorStrategy: .collectAndReturn)
}

// Later, for example when the user presses "Cancel"
copyTask.cancel()

let copyResult = await copyTask.value
if copyResult.operationCancelled {
    print("Copy cancelled, the items copied so far are kept")
}
```

### Permissions and Ownership

#### POSIX Permissions

On POSIX platforms, that is every supported platform except Windows, the permission bits of an item can be read and changed directly:

```swift
let fs = AsyncFileSystem()

let permissions = try await fs.posixPermissions(ofItemAt: "file.txt")
print(permissions)    // e.g. [.ownerReadWrite, .groupRead, .otherRead]

// Allow only the owner to read and write the file
try await fs.setPosixPermissions(forItemAt: "file.txt", permissions: .ownerReadWrite)
```

#### Owners and Accounts

Owners and groups are `PlatformIdentity` values: user and group IDs on POSIX platforms, and SIDs on Windows. `AsyncPlatformAccountSystem` looks up their account names and the identity of the current process.

```swift
let fs = AsyncFileSystem()
let accounts = AsyncPlatformAccountSystem()

let (owner, group) = try await fs.owner(ofItemAt: "file.txt")
let ownerName = try await accounts.accountName(for: owner) ?? "unknown"
let groupName = try await accounts.accountName(for: group) ?? "unknown"
print("owner: \(ownerName), group: \(groupName)")

let currentUser = try await accounts.currentIdentity()
print("owned by the current user: \(owner == currentUser)")
```

#### Windows Security Descriptors

On Windows, access to an item is controlled by its security descriptor, which holds the owner, the group and the DACL, a list of entries that allow or deny access. These APIs are only available on Windows.

`securityInfo(ofItemAt:)` reads the security descriptor of an item:

```swift
let fs = AsyncFileSystem()
let securityDescriptor = try await fs.securityInfo(ofItemAt: "file.txt")

print("owner: \(securityDescriptor.owner?.string ?? "none")")
if let dacl = securityDescriptor.dacl.value {
    dacl.forEach { entry in
        let access = switch entry.type {
            case .accessAllowed: "allow"
            case .accessDenied: "deny"
            default: "other"
        }
        print(access, entry.permission.sid.string, String(entry.permission.mask.rawValue, radix: 16))
    }
}
```

A security descriptor can be passed when creating an item, and `setSecurityInfo(forItemAt:with:)` changes only the parts named in the request:

```swift
let fs = AsyncFileSystem()
let currentUser = try await AsyncPlatformAccountSystem().currentIdentity()

// Create a file whose DACL grants access only to the current user
let securityDescriptor = WindowsRawSecurityDescriptor(
    control: .daclProtected,
    dacl: .acl(.init(entries: [
        .init(permission: .genericAll, trusteeSid: currentUser.rawId),
    ]))
)
try await fs.createFile(at: "private.txt", permissions: securityDescriptor)

// Replace only the DACL of the file, so that everyone can read it as well
let dacl = WindowsRawAcl(entries: [
    .init(permission: .genericAll, trusteeSid: currentUser.rawId),
    .init(permission: .genericRead, trustee: .everyone),
])
try await fs.setSecurityInfo(forItemAt: "private.txt", with: .init(dacl: .replace(dacl)))
```

### Extended Attributes

Extended attributes attach small name-value pairs to files, directories and symbolic links, and are available on both `AsyncFileSystem` and file handles. Use `.user(_:)` for portable user-space names: it adds the `user.` prefix automatically on Linux and Android and uses the name directly on Apple platforms and Windows.

```swift
let fs = AsyncFileSystem()

try await fs.setExtendedAttribute(
    forItemAt: "file.txt",
    name: .user("com.example.tag"),
    value: ByteBuffer("important".utf8)
)

if let value = try await fs.extendedAttribute(ofItemAt: "file.txt", name: .user("com.example.tag")) {
    print(String(decoding: value, as: UTF8.self))    // important
}

let names = try await fs.extendedAttributeNames(ofItemAt: "file.txt")
print(names)

try await fs.removeExtendedAttribute(forItemAt: "file.txt", name: .user("com.example.tag"))
```

To read an attribute without allocating a `ByteBuffer`, use `withExtendedAttribute(ofItemAt:name:_:)` to inspect its bytes through a `RawSpan?`. Use `.raw(_:)` when you need a platform-native name directly (such as `"com.apple.quarantine"` on Apple platforms or `"security.selinux"` on Linux).

### Using the Synchronous Module

`SwiftFileSystem` has the same APIs without `async`: `FileSystem` instead of `AsyncFileSystem`, `ReadFileHandle` instead of `AsyncReadFileHandle`, and so on. Its calls block the calling thread and cannot be cancelled.

```swift
import SwiftFileSystem

let fs = FileSystem()
let info = try fs.info(ofItemAt: "file.txt")

let handle = try ReadFileHandle(forFileAt: "file.txt")
let contents = try handle.read(fromOffset: 0, length: Int64(info.size))
print(String(decoding: contents, as: UTF8.self))
try handle.close()

var iterator = DirectoryEntryRecursiveSequence(dirAt: "dir").makeIterator()
while let element = try iterator.next() {
    print(element.path)
}
```

### Working with Foundation

The library itself does not depend on Foundation. When you work with Foundation, also add the `SwiftFileSystemFoundationCompat` product to your target and import it next to `SwiftAsyncFileSystem`. It makes `ByteBuffer` conform to `DataProtocol` and `ContiguousBytes`, converts it to `Data`, and converts file times to and from `Date`.

```swift
import Foundation
import SwiftAsyncFileSystem
import SwiftFileSystemFoundationCompat

let fs = AsyncFileSystem()

// Data -> ByteBuffer
let data = Data("Hello Foundation!".utf8)
try await fs.createFile(at: "hello.txt", contents: ByteBuffer(data))

// FileTimeSpec <-> Date
let info = try await fs.info(ofItemAt: "hello.txt")
print("last modified: \(info.times.lastModification.date)")
try await fs.setTimes(forItemAt: "hello.txt", modification: FileTimeSpec(from: Date()))

// ByteBuffer -> Data
let handle = try await AsyncReadWriteFileHandle(forFileAt: "hello.txt")
let contents = try await handle.read(fromOffset: 0, length: Int64(info.size))
print(contents.data == data)    // true

// The span-based APIs also take the bytes of a `Data` directly, without copying
try await handle.write(data.bytes, toOffset: Int64(info.size))
try await handle.close()
```
