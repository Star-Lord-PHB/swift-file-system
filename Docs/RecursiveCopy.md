# Recursive Copy

How `copyItem(at:to:followSrcRootSymlink:options:errorStrategy:onItem:)` copies a file, a symbolic link or a whole directory tree, and how its arguments shape the result.

## Overview

`copyItem(at:to:followSrcRootSymlink:options:errorStrategy:onItem:)` copies the item at the source path to the destination path. The source can be a file, a symbolic link or a directory. A directory is copied with everything below it.

The destination path names the copy itself, and its parent directory must already exist. For example, copying the directory `photos` to `backup/photos` creates `backup/photos`. When `backup` does not exist, nothing is copied.

The copy checks whether the destination is the source directory or a directory inside it. For example, copying `photos` to `photos/backup` copies everything in `photos` except `backup`, and reports `backup`. [Copying a Directory into Itself](<doc:#Copying-a-Directory-into-Itself>) gives the details.

`FileSystem` copies synchronously, and its copy cannot be cancelled. `AsyncFileSystem` copies asynchronously in short steps, and stops when its task is cancelled (see [Cancellation](<doc:#Cancellation>)). Otherwise the two copy in the same way.

Four arguments shape a copy:

- `followSrcRootSymlink` says whether a source that is a symbolic link is copied as the item it leads to. By default, it is copied as a link. Links inside a copied directory are always copied as links (see [Symbolic Links](<doc:#Symbolic-Links>)).
- `options` is a ``CopyItemOptions``. It says what happens to items already at the destination, and selects the metadata that goes with each item. By default, the copy replaces existing items and merges directories, and copies the metadata in ``MetadataCopyOptions/default``.
- `errorStrategy` decides what happens when an item fails, and what the call returns or throws. The default, ``RecursiveCopyErrorStrategyProtocol/collectAndThrow``, copies everything it can. It throws once at the end if anything failed, even when only some metadata could not be copied. To ignore the failures of some steps, such as copying metadata, use ``RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)``.
- `onItem` is a closure called once for each encountered item, starting with the root item. It returns a ``RecursiveCopyItemAction`` to copy the item, skip it without error, or stop the copy early (see [Filtering and Stopping Early](<doc:#Filtering-and-Stopping-Early>)). By default, every item is copied.

Items show up at the destination in two ways:

- A file or a symbolic link is first built under a temporary name in its destination directory. A rename then puts it in place, so its contents never show up half copied. Other programs may see the temporary item meanwhile. Its name has the form `.~swiftfs-<random>.tmp`. The leading dot hides it from `ls` and from file managers such as Finder by default, but not on Windows.
- A directory is created under its final name before its entries are copied. Its own metadata, such as its times, is written once its entries are copied.

When a file or link cannot be copied, or the copy stops partway through it, the copy removes its temporary item. In rare cases the removal fails as well, and the temporary item stays. This is not reported. A temporary item also stays when the process ends during the copy. A directory stays at the destination with whatever was copied into it. [Error Handling](<doc:#Error-Handling>) says what such a directory gets.

The sections below cover each part of a copy:

- [Supported Item Types](<doc:#Supported-Item-Types>) and [Symbolic Links](<doc:#Symbolic-Links>) say which items are copied, and how.
- [Existing Destination Items](<doc:#Existing-Destination-Items>) says what happens to items already at the destination.
- [Copying a Directory into Itself](<doc:#Copying-a-Directory-into-Itself>) says what happens when the destination is the source directory, or one of the two is inside the other.
- [Filtering and Stopping Early](<doc:#Filtering-and-Stopping-Early>) says how `onItem` inspects items, skips them, or stops the copy early.
- [Metadata](<doc:#Metadata>) says what goes with each item, such as its times, permissions and owner.
- [Windows Alternate Data Streams](<doc:#Windows-Alternate-Data-Streams>) and [Source Access Time](<doc:#Source-Access-Time>) cover two more options.
- [Error Handling](<doc:#Error-Handling>), [Error Strategies](<doc:#Error-Strategies>) and [Cancellation](<doc:#Cancellation>) say what happens when something fails or the copy is stopped.

## Supported Item Types

The copy handles three types of items, both as the source and inside a directory:

- Regular files, copied with their contents.
- Symbolic links, copied as links (see [Symbolic Links](<doc:#Symbolic-Links>)).
- Directories, copied with all their entries.

An item of any other type is not copied. This covers FIFOs, sockets and device files. On Windows, it also covers junctions, mount points and other reparse points that stand for another item. Each such item is reported with ``RecursiveCopyResult/ItemOperation/copyContents`` and ``PlatformErrorKind/unsupported``. Inside a directory, the copy goes on with the other entries, unless the error strategy aborts. When the source itself has such a type, nothing is copied. The one exception is a Windows junction or mount point as the source with `followSrcRootSymlink` set to `true`, which the copy follows (see [Symbolic Links](<doc:#Symbolic-Links>)).

Other reparse points on Windows, such as cloud file placeholders, are copied as plain files or directories.

Hard links are not kept. Two names of the same file become two separate files in the copy.

On Windows, an encrypted (EFS) file is copied into a file encrypted for the user running the copy. When the destination cannot be encrypted, for example on a volume without EFS, the file is not copied. It is reported with ``RecursiveCopyResult/ItemOperation/copyContents``, and its contents are never written unencrypted.

## Symbolic Links

A symbolic link inside a copied directory is always copied as a link. The copy never follows it, so a link to a directory does not bring the contents of that directory along.

A copied link stores the same target path as its source, so a relative link stays relative. A link is copied as a link even when its target is missing. On Windows, a link to a directory stays a directory link, and a link to a file stays a file link.

`followSrcRootSymlink` decides only how the item at the source path is copied. It matters when that item is a link, or on Windows a junction or a mount point (see below):

- With `false`, the default, the link is copied as a link.
- With `true`, the copy follows the link, and any further links on the way, and copies the item it leads to. When that item is a directory, the whole tree below it is copied. The links inside that tree are again copied as links.

With `true`, a link whose target is missing copies nothing. The copy reports it with ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` and ``PlatformErrorKind/notFound``. A link that leads back to itself is reported the same way, with the kind ``PlatformErrorKind/pathResolutionFailed``.

Windows junctions and mount points are not symbolic links, and the copy never copies one as it is. Inside a directory, each one is reported as unsupported (see [Supported Item Types](<doc:#Supported-Item-Types>)), and what it points to is not copied. A source that is a junction or a mount point is reported the same way when `followSrcRootSymlink` is `false`. With `true`, the copy follows it as it follows a link, and copies the directory it leads to.

> Important: On Windows, creating a symbolic link takes `SeCreateSymbolicLinkPrivilege`, and the process must have it enabled. The copy does not enable it. A process that holds the privilege but has it disabled can enable it with `AdjustTokenPrivileges` before the copy. Without it, each link fails with the system code 1314 (`ERROR_PRIVILEGE_NOT_HELD`). The link is then reported with ``RecursiveCopyResult/ItemOperation/copyContents`` and not copied.

## Existing Destination Items

``CopyItemOptions/existingTarget`` decides what happens when an item is already at the destination. It applies to the destination path itself and to each item inside a copied directory. Its three values are:

- ``ExistingTargetOption/overwrite``, the default, replaces the existing item. When both items are directories, it merges them instead. A directory and an item of another kind never replace each other, as the table below shows.
- ``ExistingTargetOption/skip`` keeps the existing item without reporting it. A directory still merges into an existing directory. The copy still reads the source directory, so a failure to read it is still reported.
- ``ExistingTargetOption/error`` keeps the existing item and reports it with ``RecursiveCopyResult/ItemOperation/copyContents`` and ``PlatformErrorKind/alreadyExists``. A directory does not merge, so nothing below it is copied.

With ``ExistingTargetOption/overwrite``, the kinds of the two items decide the result:

| Source item | Existing item | Result |
| --- | --- | --- |
| File or link | File or link | Replaced |
| File or link | Directory | Not copied, reported as ``PlatformErrorKind/isADirectory`` |
| Directory | Directory | Merged (see [Merging Directories](<doc:#Merging-Directories>)) |
| Directory | Any other item | Not copied, reported as ``PlatformErrorKind/notADirectory`` |

When a directory is not copied, nothing below it is copied either. With ``ExistingTargetOption/skip``, the same goes for a directory whose place is taken by another kind of item. It is skipped with everything below it, and this is not reported.

The copy never follows a link at the destination. An existing link counts as a link, even when it points to a directory, and its target is left as it is.

A few other kinds of existing items follow their own rules:

- A file or link also replaces a FIFO, a socket or a device file.
- On Windows, a file or link does not replace a junction, a mount point or another reparse point that stands for another item. It is not copied, and is reported as ``PlatformErrorKind/unsupported``.

A replaced item is not removed first. The rename that puts the new file or link in place also replaces the old item. Until then, the old item stays as it was, also when the copy of the new one fails.

> Note: On Windows, an existing file or link with the read-only attribute is not replaced, and the copy does not clear the attribute. The copy of that item fails, and is reported with ``RecursiveCopyResult/ItemOperation/copyContents``. The kind is ``PlatformErrorKind/Windows/permissionDeniedOrIsADirectory`` on NTFS, and ``PlatformErrorKind/alreadyExists`` on FAT and exFAT volumes. Only the attribute of the existing item itself counts, so a link to a read-only file is replaced as usual.

### Merging Directories

A directory merges into an existing directory with ``ExistingTargetOption/overwrite`` and with ``ExistingTargetOption/skip``. This also holds at the destination path itself. For example, copying `photos` to an existing directory `backup` merges the entries of `photos` into `backup`. It does not create `backup/photos`. The copy does not merge into an existing directory that is the source itself (see [Copying a Directory into Itself](<doc:#Copying-a-Directory-into-Itself>)).

The copy goes through the entries of the source directory:

- An entry that the existing directory lacks is copied into it.
- An entry that it already has follows ``CopyItemOptions/existingTarget``, like any other item. A subdirectory found on both sides is merged in the same way.
- Entries that only the existing directory has are kept as they are.

For example, say the source `photos` holds `a.jpg` and `b.jpg`, and the existing `photos` holds `b.jpg` and `c.jpg`. After the copy, the existing `photos` holds all three. With ``ExistingTargetOption/overwrite``, its `b.jpg` is the one from the source. With ``ExistingTargetOption/skip``, it is the old one.

With ``ExistingTargetOption/skip``, the existing directory gets no metadata from the source directory. Only its entries change. This updates its times, as for any directory that gains entries. With ``ExistingTargetOption/overwrite``, it gets the selected metadata of the source directory once its entries are done. On Windows, it also gets the named streams of the source (see [Windows Alternate Data Streams](<doc:#Windows-Alternate-Data-Streams>)). It still keeps some of its own metadata, such as its DACL, owner and group on Windows. The sections under [Metadata](<doc:#Metadata>) give the details.

An existing directory may not let the process write into it. The copy may then open it up for the user running the copy while it copies. It undoes this change when it is done with the directory, also when the copy fails or is cancelled. [POSIX Permissions and Ownership](<doc:#POSIX-Permissions-and-Ownership>) and [Windows DACL and Ownership](<doc:#Windows-DACL-and-Ownership>) say when this happens.

## Copying a Directory into Itself

The destination of a directory copy can be the source directory itself, or a directory inside it. It can also be a directory that holds the source. The copy compares the directories themselves, not their paths. So it also finds these cases when a path is spelled another way, for example with `..` or through a symbolic link to a parent directory. When `followSrcRootSymlink` is `true`, a source that is a link counts as the directory it leads to.

A directory copied onto itself, such as `photos` to `photos`, is left as it is. With ``ExistingTargetOption/overwrite`` and ``ExistingTargetOption/skip``, the copy ends as soon as it finds that the destination is the source. Nothing is written, and this is not reported. The copy reads the metadata of the source directory before that, so a failure to read it is still reported. With ``ExistingTargetOption/error``, the destination is reported with ``RecursiveCopyResult/ItemOperation/copyContents`` and ``PlatformErrorKind/alreadyExists``, as for any other existing directory.

A directory copied to a directory inside it, such as `photos` to `photos/backup`, copies everything in `photos` except `backup`. When the copy comes to `backup` in the source, it reports it with ``RecursiveCopyResult/ItemOperation/copyContents`` and ``PlatformErrorKind/invalidInput``, without a system code. It leaves `backup` out with everything in it, and copies the other entries as usual. This holds for a new `photos/backup`, and for an existing one that the copy merges into.

A directory can also be merged into a directory that holds it. An entry of the source can then have the source itself as its destination. For example, say `backup/photos` holds `a.jpg` and a directory `photos`, and is copied to the existing directory `backup`. Its entry `photos` would then merge into `backup/photos`, which is the source. The copy reports this entry with `copyContents` and `invalidInput`, and leaves it out with everything in it. It leaves `backup/photos` as it is, and copies `a.jpg` into `backup` as usual.

These reports go to the error strategy like any other failure. With the default ``RecursiveCopyErrorStrategyProtocol/collectAndThrow``, the copy therefore throws once it has ended, even when everything else is in place. With ``RecursiveCopyErrorStrategyProtocol/abortOnError``, it stops at the report, and leaves the destination as [Error Handling](<doc:#Error-Handling>) describes.

Only directories are compared. A file or a symbolic link copied onto itself is handled like any other existing item. With ``ExistingTargetOption/overwrite``, it is replaced by a copy of itself. On Windows, FAT and exFAT volumes refuse this, and so may network shares. The item is then reported with ``RecursiveCopyResult/ItemOperation/copyContents`` and stays as it is.

The copy tells directories apart by the file IDs that their volume reports, which are the inode numbers on POSIX platforms. When a volume reports no file ID for a directory, or the copy cannot read its file ID, the copy has nothing to compare. It then goes on as if the directories were different.

## Filtering and Stopping Early

The `onItem` closure runs once for each item the copy encounters, starting with the root item and then each entry inside copied directories. It receives a ``RecursiveCopyItem`` with the item's ``RecursiveCopyItem/relativePath`` (empty for the root item), ``RecursiveCopyItem/type``, ``RecursiveCopyItem/isRoot`` and ``RecursiveCopyItem/name`` (`nil` for the root item). It returns a ``RecursiveCopyItemAction``:

- ``RecursiveCopyItemAction/copy`` copies the item as usual.
- ``RecursiveCopyItemAction/skip`` leaves the item out without reporting an error. For a directory, the copy does not create or enter it, and none of its entries are visited or copied. For the root item, the copy ends immediately without touching the destination.
- ``RecursiveCopyItemAction/abort`` stops the copy early without reporting an error. The current item is not copied, and the copy is not marked as cancelled.

For the root item, the copy first resolves `srcPath` when `followSrcRootSymlink` is `true` and reads its basic type. If that fails, the copy stops with a ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` report and does not call `onItem`. Otherwise, `onItem` runs before the copy checks the destination or opens the item's contents, also when the root has an unsupported type.

For an entry inside a directory, `onItem` runs as soon as directory enumeration yields the entry, before any other check or read on it. Skipping an entry therefore avoids reading its metadata and avoids reporting errors on it, such as an unsupported item type, an unreadable file, an unenterable directory, or a subdirectory that is the destination of the copy. An entry whose type directory enumeration itself could not determine is reported as ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` and is not passed to `onItem`.

> Attention: Because `onItem` also runs for the root item, filters that check ``RecursiveCopyItem/name`` or ``RecursiveCopyItem/relativePath`` (for example, skipping names starting with `.`) can match the root item unless they check ``RecursiveCopyItem/isRoot`` first.

When `onItem` returns ``RecursiveCopyItemAction/abort``, the destination is cleaned up like any other early stop (see [Error Handling](<doc:#Error-Handling>)). In-progress directories get their permissions restored or written best effort, and read source items get their access times set back when ``CopyItemOptions/preserveSrcAccessTime`` is `true`. Because stopping via `onItem` is not a cancellation, ``RecursiveCopyResult/operationCancelled`` stays `false`. Any errors collected before that point are still passed to `errorStrategy`.

In `AsyncFileSystem`, `onItem` is a synchronous closure executed on the executor of the file system. When the task is already cancelled before the copy starts, `onItem` is not called.

## Metadata

``CopyItemOptions/metadataCopyOptions`` selects the metadata that each copied item takes from its source. Its type is ``MetadataCopyOptions``. Metadata it does not select is not copied. Two values cover the common cases:

- ``MetadataCopyOptions/default`` selects everything except ``MetadataCopyOptions/ownership``. A copy uses it unless you choose other metadata.
- ``MetadataCopyOptions/all`` selects everything, ownership included. Giving an item another owner usually takes privileges (see [Security and Ownership](<doc:#Security-and-Ownership>)).

The access time of the source has an option of its own, outside this selection (see [Source Access Time](<doc:#Source-Access-Time>)).

All selected metadata follows these rules:

- Metadata that the platform or the volume does not support is left out. This is not reported. Some volumes instead accept a change without keeping it. The copy reports this only where it reads the metadata back, as the sections below say.
- A failure to write selected metadata is reported with the ``RecursiveCopyResult/ItemOperation`` of that metadata. Each section below names it.
- The item is still copied, unless the error strategy aborts the copy at that error. What an abort leaves at the destination is described in [Error Handling](<doc:#Error-Handling>).

These rules also hold when none of the metadata of an item can be written. In most cases, the copy still tries to write each selected kind of metadata and reports each failure on its own. Sometimes an error keeps the copy from even trying to write the metadata. The copy then reports ``RecursiveCopyResult/ItemOperation/copyMetadata`` once for the item, instead of once for each selected kind of metadata. For now, only Apple platforms report `copyMetadata`, and only for a symbolic link when the copy cannot open the new link to write its metadata.

An item gets its metadata once its contents are copied, and a directory once all its entries are copied. A file or a symbolic link is still under its temporary name then. So it appears at its destination with its metadata in place. On POSIX platforms, its flags are the exception. They are written right after, because a flag such as immutable would keep the copy from putting the item in place.

A directory is already at its destination while its entries are copied. Until it gets its metadata, it can have other permissions than its final ones. They can keep other users out, or let the copy fill it (see [Security and Ownership](<doc:#Security-and-Ownership>)).

The table shows what a new item gets from each option. Its cells give only the outcome, and the conditions are in the sections below. An item that replaces an existing file or symbolic link counts as new. An existing directory gets metadata only with ``ExistingTargetOption/overwrite``. What it gets is in [Merging Directories](<doc:#Merging-Directories>) and in each section. The cells use these words:

- "Copied" means that a new item gets this metadata from its source.
- "Not copied" means that the platform has such metadata, but the copy leaves it out.
- "No effect" means that the platform has no such metadata.
- The other cells name the part of the metadata that is copied.

| Option | Apple platforms | Linux and Android | Windows |
| --- | --- | --- | --- |
| [`permissions`](<doc:#Security-and-Ownership>) | Mode bits | Mode bits | DACL |
| [`ownership`](<doc:#Security-and-Ownership>) | Owner and group | Owner and group | Owner and group |
| [`timestamps`](<doc:#Timestamps>) | Access, modification and creation | Access and modification | Access, modification and creation |
| [`attributes`](<doc:#File-Flags-and-Attributes>) | Some file flags | Some inode flags | Some file attributes |
| [`extendedAttributes`](<doc:#Extended-Attributes>) | Copied | `user.*` (files and directories) | Copied |
| [`darwinACL`](<doc:#Darwin-ACL>) | Copied | No effect | No effect |

The copy has not yet been built or tested on FreeBSD and OpenBSD. Their code follows Apple platforms, except that FreeBSD copies only the user namespace for extended attributes and no ACL, while OpenBSD copies no extended attributes, ACL or creation time, and each has its own sets of file flags.

On Windows, some volumes do not store all of this metadata. For example, a FAT volume has no DACL, owner or group. A copy to or from such a volume leaves that metadata out, and this is not reported. The exception is a copy from such a volume with `windowsPreserveExactDacl`. It gets a NULL DACL, which gives everyone full access (see [Windows DACL and Ownership](<doc:#Windows-DACL-and-Ownership>)).

### Timestamps

``MetadataCopyOptions/timestamps`` selects the access, modification and creation times together. They cannot be selected one by one. Each item gets the times that its source had before the copy read it. Reading the source can move its access time, but the copy still gets the earlier value.

What is written depends on the platform:

- On Apple platforms, all three times are written. The copy can only move a creation time earlier there. A new item is created during the copy, so it still gets the creation time of its source. The exception is a source whose creation time is later than its modification time. Its copy gets the modification time as its creation time.
- On Linux and Android, the access and modification times are written. The creation time cannot be set there, so the copy keeps its own. This is not reported.
- On Windows, all three times are written. A FAT volume stores them less precisely. For example, it keeps modification times in steps of 2 seconds, and access times as a date only.

The change time (`ctime` on POSIX platforms, `ChangeTime` on Windows) is never copied. The system updates it as the copy writes the item.

An existing directory gets the times of its source. On Apple platforms, it keeps its own creation time when that is earlier than the source's. This is not reported either.

A failure is reported with ``RecursiveCopyResult/ItemOperation/copyTimes``, once for all three times of an item.

### File Flags and Attributes

``MetadataCopyOptions/attributes`` copies a fixed set of file attributes on each platform, such as hidden or immutable. Apple platforms call them file flags, and on Linux and Android the copy uses the inode flags. An attribute outside the set keeps the value that the destination gives it.

- On Apple platforms, the set holds the user flags `UF_NODUMP`, `UF_IMMUTABLE`, `UF_APPEND`, `UF_OPAQUE` and `UF_HIDDEN`. It also holds the system flags `SF_IMMUTABLE` and `SF_APPEND`, which take superuser privileges.
- On Linux and Android, the set holds the inode flags `FS_NODUMP_FL`, `FS_NOATIME_FL`, `FS_SYNC_FL`, `FS_DIRSYNC_FL`, `FS_TOPDIR_FL` and `FS_NOTAIL_FL`. It also holds `FS_IMMUTABLE_FL` and `FS_APPEND_FL`, which take `CAP_LINUX_IMMUTABLE`. Symbolic links have no inode flags.
- On Windows, the set holds the attributes `READONLY`, `HIDDEN`, `SYSTEM`, `TEMPORARY` and `NOT_CONTENT_INDEXED`. None of them takes privileges.

When the system refuses a flag that takes privileges, the copy still writes the other flags of the set. The refusal is reported. On a volume without such flags, nothing is written or reported.

On Apple platforms, `SF_ARCHIVED` and `SF_NOUNLINK` are left out of the set. So a copy can differ from its source in these flags:

- `SF_ARCHIVED` means that an item has been archived, and a copy has not been. On a FAT or SMB volume, a file has it when its DOS archive attribute is clear. The system sets that attribute on a new file.
- The system can set `SF_NOUNLINK` on a new item. `copyfile` does not copy it either.

On Windows, `ARCHIVE` is left to the system. The system sets it on a new file, and on a directory only when extended attributes or named streams are written to it. So a copy can differ from its source in `ARCHIVE`. This option does not copy the other attributes, such as `COMPRESSED` and `SPARSE_FILE`. Encryption does not depend on it either (see [Supported Item Types](<doc:#Supported-Item-Types>)).

An existing directory gets the values of its source for the attributes in the set, and keeps its other attributes. For example, on Windows an existing hidden directory is no longer hidden when its source is not.

A failure is reported with ``RecursiveCopyResult/ItemOperation/copyAttributes``. On Linux and Android, so is a failure to read the inode flags of the source, and the item is then copied without them. On POSIX platforms, a file or a link is already at its destination when its flags are written. So it stays there even when the error strategy aborts at this error.

### Extended Attributes

``MetadataCopyOptions/extendedAttributes`` copies the extended attributes of source items:

- On Apple platforms, it copies all extended attributes of files, directories and symbolic links.
- On Linux and Android, it copies extended attributes in the `user.` namespace of regular files and directories. Symbolic links cannot hold `user.` attributes on Linux, and non-`user.` namespaces (such as POSIX ACLs and SELinux labels) are not copied.
- On FreeBSD (not yet built or tested), it copies extended attributes in the user namespace of files, directories and symbolic links.
- On Windows, it copies all extended attributes of files, directories and symbolic links except those whose names start with `$Kernel.`, which only the system can set.
- On OpenBSD, no extended attributes are copied, and this is not reported.

On a volume without extended attributes, nothing is copied or reported.

When a directory is merged into an existing directory with ``ExistingTargetOption/overwrite``, each copied extended attribute replaces the attribute of the same name, and other extended attributes already on the existing directory are kept.

A failure to read or write extended attributes is reported with ``RecursiveCopyResult/ItemOperation/copyExtendedAttributes``.

### Darwin ACL

``MetadataCopyOptions/darwinACL`` copies the access control list (ACL) of files, directories and symbolic links on Apple platforms. This is the list of entries that `ls -le` shows. On other platforms, the option has no effect, and this is not reported.

> Important: The ACL is copied only when ``MetadataCopyOptions/permissions`` is selected as well. Both are in ``MetadataCopyOptions/default``.

Without both options, the copy writes no ACL to the item. An existing directory gets the ACL of its source written to it as well. The copy makes no promise about the entries that the directory already has.

A failure is reported with ``RecursiveCopyResult/ItemOperation/copyDarwinACL``.

### Security and Ownership

``MetadataCopyOptions/permissions`` and ``MetadataCopyOptions/ownership`` decide who can use a copy. Of the two, ``MetadataCopyOptions/default`` selects only `permissions`, and ``MetadataCopyOptions/all`` selects both.

On POSIX platforms, `permissions` copies the mode bits. They are the read, write and execute bits of the owner, the group and others, and the set-user-ID, set-group-ID and sticky bits. `ownership` copies the owner and the group, which are user and group IDs.

On Windows, `permissions` copies the DACL, the list of entries that allow or deny access to an item. `ownership` copies the owner and the primary group, which are security identifiers (SIDs). The SACL, with its audit entries and its integrity label, is never copied.

On Apple platforms, an ACL can also control access. It is copied with ``MetadataCopyOptions/darwinACL``, as [Darwin ACL](<doc:#Darwin-ACL>) explains.

The two options are explained together because they depend on each other:

- On POSIX platforms, a copy keeps the set-ID bits of its source only when it also gets the owner and group of the source.
- On Windows, the owner is written in the same step as the DACL.
- On POSIX platforms, they also decide together who can open an item while it is being copied.

With both options on POSIX platforms, a new file or directory stays closed to its group and others until its owner and group are written. On Windows, a new item either starts with its final DACL, or lets only its owner in until its final DACL is written.

Giving an item another owner usually takes a privilege, and the copy never enables one. An owner and group that a new item already has are not written, so copying your own items with `all` usually needs no privilege.

A failure is reported with ``RecursiveCopyResult/ItemOperation/copyOwnership`` or ``RecursiveCopyResult/ItemOperation/copyPermissions``. On POSIX platforms, when both fail for an item, `copyOwnership` comes first. Unless the error strategy aborts there, the item is still copied. When it aborts, a file or symbolic link is not copied. A directory already at its destination stays, with as much of its owner, group and permissions as could be written (see [Error Handling](<doc:#Error-Handling>)).

#### POSIX Permissions and Ownership

With ``MetadataCopyOptions/permissions``, a copy gets the read, write and execute bits of its source, and its sticky bit. They are written as they are, whatever the umask. The set-user-ID and set-group-ID bits follow the rule below.

The set-user-ID and set-group-ID bits make a program run as its owner and group. On a copy with another owner or group, they would make it run as someone else. So the copy keeps them only when it also gets the owner and group of its source. That takes ``MetadataCopyOptions/ownership`` as well. The owner and group of the copy must also read back as those of the source. Otherwise the copy leaves both bits out, and does not report it. For example, copying your own program `tool` with the mode `4755` gives a copy with the mode `0755` under `default`. Under `all`, the copy keeps `4755` when it also gets the group of `tool`, for example because you are in that group.

The sticky bit has nothing to do with the owner, and goes with `permissions` alone.

The table shows the final mode of a copy when the system accepts every bit that the copy writes.

| Options | New file | New directory | Existing directory |
| --- | --- | --- | --- |
| Neither, or only `ownership` | `0644`, less the umask | `0755`, less the umask, plus an inherited set-group-ID bit | Unchanged |
| Only `permissions`, or both without the owner and group of the source | The source's mode without set-ID bits | The source's mode without set-ID bits, plus an inherited set-group-ID bit | The source's mode without set-ID bits, plus its own set-ID bits |
| Both, with the owner and group of the source | The source's mode | The source's mode | The source's mode |

The table uses these terms:

- "With the owner and group of the source" means that the owner and group of the copy read back as those of the source. With `permissions` alone, the set-ID bits of the source are always left out. This also holds for your own files, as in the `tool` example above.
- "Less the umask" means that the umask clears bits as it does for any new item. On Linux, a default ACL of the parent directory clears them in place of the umask.
- "The source's mode" includes its sticky bit, with or without its set-ID bits.
- "An inherited set-group-ID bit" is the set-group-ID bit that a new directory gets when its parent has one. Linux and Android give it, and Apple platforms do not.
- "Its own set-ID bits" are the ones that the existing directory had before the copy. In the last row, the set-ID bits of the source replace them.
- "Existing directory" means a directory that the copy merges into with ``ExistingTargetOption/overwrite``. With ``ExistingTargetOption/skip``, its mode stays as it is.

The system may refuse a special bit (set-user-ID, set-group-ID or sticky). The copy then leaves that bit out, writes the other bits, and reports ``RecursiveCopyResult/ItemOperation/copyPermissions``. For example, a process may not set the set-group-ID bit for a group it is not in. FreeBSD and OpenBSD also refuse the sticky bit of a file to a process that is not root. The copy has not yet been built or tested on them. Linux and the C library of Apple platforms drop a refused set-group-ID bit without an error. The copy finds out by reading the mode back. Its report then has the kind ``PlatformErrorKind/permissionDenied`` and no ``RecursiveCopyResult/SingleItemError/systemCode``.

An existing directory that loses one of its own set-ID bits is reported in the same way. A new directory that loses the set-group-ID bit it inherited is not. When the mode cannot be written at all, the copy reports `copyPermissions` as well. A new file or directory then keeps the mode it was created with. That mode gives its group and others no more than the source does, and nothing at all when `ownership` is selected too. An existing directory keeps its current mode. Without `permissions`, nothing about the mode is reported.

> Important: With the default ``RecursiveCopyErrorStrategyProtocol/collectAndThrow`` strategy, these reports make the copy throw once it has finished. This can happen in ordinary use. For example, a copy with the default options may merge a directory into an existing set-group-ID directory whose group the process is not in. If their read, write and execute bits differ, the copy reports `copyPermissions` for that directory. To ignore these reports, give ``RecursiveCopyResult/ItemOperationSet/copyPermissions`` to ``RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)``. This also ignores every other failure to copy permissions.

With `ownership`, the copy writes the owner and group that differ from those of the item, then reads them back. A process that is not root cannot give an item another owner, and can only set a group it is a member of. When both the owner and the group need changing and the system refuses, the copy still tries to write the group alone. Root can set any owner and group, and so can a process with `CAP_CHOWN` on Linux and Android. Keeping the set-group-ID bit for a group the process is not in also takes root, or `CAP_FSETID` on Linux and Android.

A failure, or an owner or group that reads back different from the source's, is reported with ``RecursiveCopyResult/ItemOperation/copyOwnership``. This includes a volume that ignores owners, such as a disk set to ignore ownership on macOS. It accepts the change, but the change has no effect.

A directory the copy merges into with ``ExistingTargetOption/overwrite`` gets the owner and group of its source with `ownership`, and its mode as the table shows. With ``ExistingTargetOption/skip``, its mode, owner and group stay as they are. See [Merging Directories](<doc:#Merging-Directories>).

A directory that the process owns may lack the read, write or execute bit of its owner, so that the copy cannot fill it. The copy then adds the missing bits while it works. They go away when the directory gets its final mode, also after an abort or a cancellation.

Symbolic links get their owner, group and mode as files do, with two differences. On Apple platforms, a link is made without a mode, so a new link starts with `0777`, less the umask. It keeps that mode when `permissions` is not selected, and when its mode cannot be written at all. That mode may give its group and others more than the source does. On Linux and Android, a link has no mode, so only its owner and group are written.

With both options selected and no report for an item, the item has the owner, group and mode of its source. This does not hold for an existing directory kept with `skip`, or for directories that an abort or a cancellation leaves behind. Nor does it always hold for the mode on volumes that cannot store POSIX modes, such as FAT and exFAT. The copy does not always read the mode back, so an item there can get other read, write and execute bits without a report. On network file systems, all of this also depends on what the server reports.

#### Windows DACL and Ownership

With ``MetadataCopyOptions/permissions``, a new item gets a DACL made from that of its source:

- A protected source DACL, which does not inherit from its parent directory, is copied as it is.
- From any other source DACL, the copy gets the explicit entries, followed by the entries it inherits at the destination. The entries the source inherited from its own parent are left out.

For example, say `notes.txt` has an explicit entry for Alice, and inherits read access for Users from its directory. Its copy gets the entry for Alice and what its new directory passes on. The read access for Users does not come along. Symbolic links follow the same rules as files and directories.

``CopyItemOptions/windowsPreserveExactDacl`` copies the source DACL exactly instead, with its inherited entries and its protection. Nothing then comes from the destination directory. The option only has an effect with `permissions`.

> Warning: FAT and exFAT volumes have no DACL, and their items read as having a NULL DACL, which gives everyone full access. With `windowsPreserveExactDacl`, a copy from such a volume to NTFS gets that NULL DACL, so everyone has full access to it. Without the option, the copy gets what it inherits at the destination.

Without `permissions`, a new item gets the DACL it inherits at the destination, like any item created there.

The copy also controls who can open a new item while it is being copied. When its final DACL is only what it inherits, the item is usually created with that DACL. Any other new item is created with a DACL that lets only its owner in. It gets its final DACL after its contents are written. A directory gets it after everything inside it is copied.

The copy reports ``RecursiveCopyResult/ItemOperation/copyPermissions`` when it cannot read the source DACL or write the final one. The item is still copied, and keeps the DACL that lets only its owner in. Without `permissions`, a DACL that cannot be written is not reported, and the item also keeps the DACL that lets only its owner in.

An OWNER RIGHTS entry sets what the owner of an item may do, in place of the access an owner always has. A destination directory may pass such an entry on to new items without granting `WRITE_DAC`. Windows then refuses any DACL given to a new item as it is created. This restriction does not apply when another entry that the directory passes on grants `WRITE_DAC` to the user running the copy. Under such a restriction:

- An item that gets only inherited entries anyway is created with them, and nothing is reported for its DACL. That is every item without `permissions`. With it, that is an item whose source DACL is not protected and has only inherited entries, unless `windowsPreserveExactDacl` is set.
- Any other item is not copied, and is reported with ``RecursiveCopyResult/ItemOperation/copyContents``.
- With `ownership`, the owner cannot be written either, and usually neither can the group. The entry keeps restricting the owner of the copy.

With ``MetadataCopyOptions/ownership``, a copy gets the owner and group of its source. Only this option writes the group, and `permissions` alone never does. A new item first belongs to the user running the copy. For an elevated process, it usually belongs to Administrators. The copy writes only the owner and group that differ from those of the new item, then reads them back.

The owners a process may set depend on its token:

- A process that is not elevated may set only its own user.
- An elevated process may also set Administrators.
- A process with `SeRestorePrivilege` enabled may set any owner.

Any other owner fails with the system code 1307 (`ERROR_INVALID_OWNER`). For a process that is not elevated, this includes items its user created while elevated, since they belong to Administrators. The copy does not enable `SeRestorePrivilege` itself, so a caller that holds it has to enable it before the copy.

The group is still written when the owner fails with 1307, because Windows takes any SID as the group. For example, a process that is not elevated may copy, with `all`, a file that SYSTEM owns. The copy then belongs to the user running the copy, has the group of the source, and gets one ``RecursiveCopyResult/ItemOperation/copyOwnership`` report.

Writing the owner or the group takes the `WRITE_OWNER` right. The copy asks for it when it creates an item, and gets it whatever DACL the item has, with two exceptions:

- A destination directory may pass on an OWNER RIGHTS entry without `WRITE_OWNER`. A new item created with the entries it inherits then loses this right. This does not happen when another entry that the directory passes on grants `WRITE_OWNER` to the user running the copy.
- A volume mounted from a VHD file refuses it, and `WRITE_DAC` as well, to a process that is not an administrator. This happens when the DACL of the VHD file does not grant them. For example, the VHD file may inherit only Modify access from its directory.

Without `WRITE_OWNER`, an item whose owner or group must change reports `copyOwnership` with the system code 5 (`ERROR_ACCESS_DENIED`). On such a VHD volume, an item created with the DACL that lets only its owner in also keeps that DACL. It reports `copyPermissions` when `permissions` is selected.

Windows turns the OWNER RIGHTS entries of a DACL into entries that no longer apply whenever it writes the owner. So the copy writes the owner in the same step as the DACL, which keeps those entries in force for the new owner. When that step fails, the copy still writes the group and the DACL where it can, but not the owner, and reports `copyOwnership`. An owner or group that reads back different from the source's is reported with `copyOwnership` too.

The copy may fail to read the security descriptor of a source (the record that holds its owner, group and DACL). It then reports the same error with `copyPermissions`, with `copyOwnership`, or with both, as the options select. A new item copied with `ownership` and without a report has the owner and group of its source. This does not hold for directories that an abort or a cancellation leaves behind, nor on volumes without security descriptors.

A directory the copy merges into keeps its DACL, owner and group. The copy writes none of the source's to it, with ``ExistingTargetOption/overwrite`` as with ``ExistingTargetOption/skip``, and also with `windowsPreserveExactDacl`. This differs from POSIX platforms, where `overwrite` gives such a directory the mode, owner and group of its source.

The user running the copy may lack the access the merge needs, such as adding and replacing entries. The copy then adds an entry that gives this user full access, at the front of the DACL. It writes the original DACL back once the directory is done, also after an abort or a cancellation. The items the copy creates inside do not inherit the added entry. If the original DACL cannot be written back, the directory keeps the added entry. With `overwrite` and `permissions`, the copy reports this with `copyPermissions`, but not after an abort or a cancellation. When the copy cannot read the DACL or add the entry, it leaves the DACL alone. The items it then cannot copy are reported as usual.

FAT and exFAT store no security descriptors. The copy reads no owner or group from such a volume and writes none to it, and reports nothing about them. A DACL written to such a volume has no effect. Over SMB, the server decides which owners can be set, and what reads back decides what is reported.

## Windows Alternate Data Streams

On Windows, a file can hold named data streams besides its main contents. They are also called alternate data streams. For example, a file downloaded from the internet often has a `Zone.Identifier` stream. Directories and symbolic links can have named streams too.

``CopyItemOptions/windowsCopyAlternateDataStreams`` copies the named streams of files, directories and symbolic links. It is on by default, and has no effect on other platforms. Named streams are contents, not metadata. So they do not depend on ``CopyItemOptions/metadataCopyOptions``, and they are copied even when it is empty.

A file or a symbolic link appears at its destination with its streams. A directory gets its streams once its entries are copied, before its metadata.

With ``ExistingTargetOption/overwrite``, an existing directory gets the streams of its source. Each stream replaces the one of the same name, and the directory keeps the others. With ``ExistingTargetOption/skip``, it gets no streams. An existing directory with the `READONLY` attribute refuses every stream. Each refused stream is reported, and the directory is still merged. The copy does not clear `READONLY` to get around this.

Some items get no streams:

- An encrypted directory or symbolic link. The copy could not encrypt its streams at the destination, so it leaves them out rather than write them in plain text. When it has streams, this is reported once for the item, with ``RecursiveCopyResult/ItemOperation/copyAlternateDataStreams`` and ``PlatformErrorKind/unsupported``. The streams of an encrypted file are copied as usual.
- An item on a volume without named streams, such as FAT. A copy to or from such a volume copies no streams, and this is not reported.

A stream that cannot be copied is reported with ``RecursiveCopyResult/ItemOperation/copyAlternateDataStreams``, once for each stream. It is left out, and the item itself is still copied. When the streams of an item cannot be listed, this is reported once, and the item is copied without them. A stream that fails partway is removed from the copy, or emptied when it cannot be removed. A cancelled or aborted copy does the same to the stream it was copying. In an existing directory, this also loses the stream that the directory had under that name.

## Source Access Time

Reading an item can move its access time. Whether it does depends on the platform and the volume.

``CopyItemOptions/preserveSrcAccessTime`` sets the access time of each source item back to its value from before the copy. It is off by default. It writes only the access time, never the other times.

It acts on the items that the copy has read:

- A file whose contents the copy has started to read
- A directory whose entries the copy has listed
- A symbolic link whose target the copy has read

On Windows, an item also counts as read once the copy opens one of its named streams. An item that the copy does not read is left alone. For example, a file is not read when its destination already exists and ``CopyItemOptions/existingTarget`` is ``ExistingTargetOption/skip``.

The copy sets the time back once it is done with the item. A directory gets it back when the copy leaves it, after its entries. This happens on every exit, also when the copy is cancelled or stops at an error.

Before setting the time back, the copy reads the item again where it can. It does not write when the item is no longer the one it read, or when its access time has not moved. This is best effort. A time that cannot be set back is left as it is, and no error is reported.

> Important: On Linux, Android and Windows, setting the access time back also updates the change time of the item.

The option acts only on the source. The access time that a copy gets is described in [Timestamps](<doc:#Timestamps>), and does not depend on this option.

## Error Handling

By default, a copy does not stop at the first failure. It reports each failure to its error strategy, which decides whether the copy goes on (see [Error Strategies](<doc:#Error-Strategies>)). Each report is a ``RecursiveCopyResult/SingleItemError``, which names the item and the step that failed:

- ``RecursiveCopyResult/SingleItemError/itemRelativePath`` is the path of the item, relative to the source and destination paths of the copy. It is empty for the root item, which is the item at those paths.
- ``RecursiveCopyResult/SingleItemError/operation`` is the step that failed. It is one of the ``RecursiveCopyResult/ItemOperation`` values below.
- ``RecursiveCopyResult/SingleItemError/kind`` says what went wrong, such as ``PlatformErrorKind/permissionDenied``.
- ``RecursiveCopyResult/SingleItemError/systemCode`` is the error code from the system. It is `nil` when the copy found the problem itself, such as a source item of a type it cannot copy.

An item can appear in more than one report, for example when several of its steps fail.

When the strategy lets the copy go on, what a failure does to the item depends on the step:

- ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` means the copy could not read the metadata of the source item. The item is left out. For a directory, everything in it is left out as well.
- ``RecursiveCopyResult/ItemOperation/copyContents`` means the item itself could not be copied. A file or symbolic link is left out, and an existing item at its destination is not changed. A directory may be missing or incomplete (see below).
- The metadata steps are ``RecursiveCopyResult/ItemOperation/copyTimes``, ``RecursiveCopyResult/ItemOperation/copyPermissions``, ``RecursiveCopyResult/ItemOperation/copyOwnership``, ``RecursiveCopyResult/ItemOperation/copyAttributes``, ``RecursiveCopyResult/ItemOperation/copyExtendedAttributes``, ``RecursiveCopyResult/ItemOperation/copyDarwinACL`` and ``RecursiveCopyResult/ItemOperation/copyMetadata``. Each means that some metadata of the item could not be copied. Such a failure alone does not keep the item from being copied. A copied item then lacks that metadata. `copyMetadata` means that an error kept the copy from even trying to write the metadata of the item. For now, only Apple platforms report `copyMetadata`, and only for a symbolic link when the copy could not open the new link to write its metadata. [Metadata](<doc:#Metadata>) gives the details. ``RecursiveCopyResult/ItemOperationSet/metadata`` holds these steps (see [Error Strategies](<doc:#Error-Strategies>)).
- ``RecursiveCopyResult/ItemOperation/copyAlternateDataStreams`` means that some named streams of the item could not be copied on Windows. The item is still copied, without those streams (see [Windows Alternate Data Streams](<doc:#Windows-Alternate-Data-Streams>)).
- ``RecursiveCopyResult/ItemOperation/releaseResources`` means the copy could not clean up after an item it has copied. The item is in place. For example, the copy could not close the item. Or it could not remove a temporary name of the item, which then stays next to it. On some file systems, such as NFS, a failed write of a file is reported only when the file is closed. On them, this failure can mean that the contents of a copied file are incomplete.

The copy also reports `copyContents` for an existing destination item that it may not replace (see [Existing Destination Items](<doc:#Existing-Destination-Items>)). It reports the same step for a source item of a type it cannot copy (see [Supported Item Types](<doc:#Supported-Item-Types>)). It also reports it, with the kind ``PlatformErrorKind/invalidInput``, for a directory inside the source that is the destination of the copy, and for one whose destination is the source of the copy. The copy leaves either one out with everything in it (see [Copying a Directory into Itself](<doc:#Copying-a-Directory-into-Itself>)).

A directory with a `copyContents` error may be missing or incomplete. If the copy cannot create or open the directory at the destination, nothing in it is copied. If the copy cannot open or read the source directory, the entries it has not read are missing. The directory itself still gets its metadata, also when it is the root.

Most failures affect only their own item. The error strategy can stop the copy at any failure. A failure that leaves out the root item stops it whatever the strategy decides, for example because the source does not exist. Nothing else is left to copy then. The strategy still decides whether the failure is collected. When the strategy ignores the failures of its step, the copy ends without an error, although nothing was copied.

A copy can stop early in four ways. It stops at the root failure above, when the error strategy aborts it, when `onItem` returns ``RecursiveCopyItemAction/abort``, or when it is cancelled (see [Cancellation](<doc:#Cancellation>)). It does not remove what it has already copied. The destination is then left like this:

- Items already copied stay.
- The copy removes the temporary item of the file or symbolic link in progress. An existing item at its destination stays as it was. On POSIX platforms, an abort while writing the flags of a file or link is the exception. That item is already in place, so it stays (see [File Flags and Attributes](<doc:#File-Flags-and-Attributes>)).
- Directories already created or merged into stay. The copy still tries to give them the permissions that a finished copy would give them. It does not report failures there. On POSIX platforms, the owner and group are written the same way when both permissions and ownership are selected. The rest of their metadata, such as their times, is not written.
- A directory whose own metadata stopped the copy keeps what was written before that failure. For example, when the copy stops at its owner, group or permissions, its times are already written.
- On Windows, a directory whose named streams were being copied keeps the streams already copied (see [Windows Alternate Data Streams](<doc:#Windows-Alternate-Data-Streams>)).

## Error Strategies

The `errorStrategy` argument of `copyItem(at:to:followSrcRootSymlink:options:errorStrategy:onItem:)` decides two things. It decides what the copy does with each failure, and what the copy returns or throws at the end. Without this argument, `FileSystem` and `AsyncFileSystem` use ``RecursiveCopyErrorStrategyProtocol/collectAndThrow``.

For each failure, the copy calls ``RecursiveCopyErrorStrategyProtocol/handleError(_:)`` with its ``RecursiveCopyResult/SingleItemError``. The strategy answers with two flags. When `collectError` is `true`, the error goes into the result. When `abort` is `true`, the copy stops and cleans up as described in [Error Handling](<doc:#Error-Handling>).

When the copy has ended, it calls ``RecursiveCopyErrorStrategyProtocol/reportResult(_:)`` once. The ``RecursiveCopyResult`` it gets holds the source and destination paths, and whether the copy was cancelled (``RecursiveCopyResult/operationCancelled``). Its ``RecursiveCopyResult/itemErrors`` holds the collected errors in the order they happened, or is `nil` when there are none. The copy returns what `reportResult(_:)` returns, and throws what it throws.

The table compares the built-in strategies.

| Strategy | Collects | Stops at the first error | Returns | Throws |
| --- | --- | --- | --- | --- |
| `abortOnError` | The first error | Yes | `Void` | `PlatformError` |
| `collectAndThrow` (default) | Every error | No | `Void` | `PlatformError` |
| `collectAndReturn` | Every error | No | `RecursiveCopyResult` | `Never` |
| `ignoreAll` | None | No | `Void` | `PlatformError`, on cancellation only |

What each of them does when an item fails:

- ``RecursiveCopyErrorStrategyProtocol/abortOnError`` throws a ``PlatformError`` for the failure that stopped the copy. Its ``PlatformError/kind`` and ``PlatformError/systemCode`` are those of the failure. Its ``PlatformError/operation`` is ``PlatformError/Operation/copy(srcPath:dstPath:)``, with the source and destination paths of the item. It does not say which step failed.
- ``RecursiveCopyErrorStrategyProtocol/collectAndThrow`` throws once the copy has ended, if it collected any error. The ``PlatformError`` has the kind ``PlatformErrorKind/unknown`` and the operation ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``. Its ``PlatformError/underlyingError`` is a ``RecursiveCopyResult/ItemErrorReport``, whose ``RecursiveCopyResult/ItemErrorReport/errors`` are all the collected errors.
- ``RecursiveCopyErrorStrategyProtocol/collectAndReturn`` never throws. It returns the ``RecursiveCopyResult``, so check its `itemErrors` and `operationCancelled`.
- ``RecursiveCopyErrorStrategyProtocol/ignoreAll`` throws nothing for a failed item. It returns normally even when the copy stopped early, for example because the source does not exist. A normal return therefore says nothing about what was copied.

How each of them reports a cancellation is described in [Cancellation](<doc:#Cancellation>).

> Important: With `collectAndThrow`, a copy also throws when every item is in place but some metadata could not be written. To ignore such failures, use `collectAndThrow(ignoringErrorsOf:)` with ``RecursiveCopyResult/ItemOperationSet/metadata``. Use `collectAndReturn` to look at the errors and decide for yourself.

``RecursiveCopyErrorStrategyProtocol/abortOnError(ignoringErrorsOf:)``, ``RecursiveCopyErrorStrategyProtocol/collectAndThrow(ignoringErrorsOf:)`` and ``RecursiveCopyErrorStrategyProtocol/collectAndReturn(ignoringErrorsOf:)`` work like the strategies of the same names, but ignore the failures of the given steps. The steps are given as a ``RecursiveCopyResult/ItemOperationSet``. An ignored failure does not go into the result, and the strategy does not stop the copy at it. The item of the failure is still handled as [Error Handling](<doc:#Error-Handling>) describes for its step.

For example, with the argument `errorStrategy: .collectAndThrow(ignoringErrorsOf: .metadata)`, a copy ignores the failures of the metadata steps listed in [Error Handling](<doc:#Error-Handling>). A copied item with such a failure then lacks that metadata.

Ignoring some steps can hide more than missing metadata:

- Ignoring ``RecursiveCopyResult/ItemOperation/getSrcMetadata`` or ``RecursiveCopyResult/ItemOperation/copyContents`` hides items that are not copied, the root item included (see [Error Handling](<doc:#Error-Handling>)).
- `copyContents` covers many kinds of failure, such as an item of an unsupported type, an existing destination item under ``ExistingTargetOption/error``, and a file that cannot be read or written. Ignoring it hides all of them. To ignore only the items of an unsupported type, write a strategy of your own.
- On POSIX platforms, with both `permissions` and `ownership`, a copy that does not get the owner and group of its source also loses the set-ID bits of the source. Only the ``RecursiveCopyResult/ItemOperation/copyOwnership`` report shows this. So ignoring `copyOwnership`, which `metadata` holds, also hides the missing bits (see [POSIX Permissions and Ownership](<doc:#POSIX-Permissions-and-Ownership>)).
- On some file systems, such as NFS, a ``RecursiveCopyResult/ItemOperation/releaseResources`` failure can mean that the contents of a file are incomplete. Ignoring `releaseResources` can hide this.
- On Windows, a ``RecursiveCopyResult/ItemOperation/copyPermissions`` failure can leave a new item that only its owner can open. It can also leave a directory the copy merged into with an entry that gives the user running the copy full access. Ignoring `copyPermissions`, which `metadata` holds, hides this (see [Windows DACL and Ownership](<doc:#Windows-DACL-and-Ownership>)).

With these strategies, a normal return or a result without errors does not mean that every step succeeded.

The built-in strategies treat all failures of a step alike. A strategy of your own is still needed for other choices, such as collecting every failure but stopping the copy only at some of them. To write your own strategy, adopt ``RecursiveCopyErrorStrategyProtocol``. Its ``RecursiveCopyErrorStrategyProtocol/Returned`` type is what the copy returns. Its ``RecursiveCopyErrorStrategyProtocol/ThrowedError`` type is what the copy throws, and can be `Never`. The copy calls `handleError(_:)` one error at a time. In `reportResult(_:)`, you can call ``RecursiveCopyResult/throwOnErrorOrCancelled()`` to throw what `collectAndThrow` throws. For example, this strategy collects every error. It stops the copy at the first failure that leaves out an item or some entries of a directory.

```swift
struct StopOnIncompleteItem: RecursiveCopyErrorStrategyProtocol {
    func handleError(_ error: RecursiveCopyResult.SingleItemError) -> (collectError: Bool, abort: Bool) {
        let incomplete = error.operation == .getSrcMetadata || error.operation == .copyContents
        return (collectError: true, abort: incomplete)
    }
    func reportResult(_ result: RecursiveCopyResult) throws(PlatformError) {
        try result.throwOnErrorOrCancelled()
    }
}
```

The protocol does not require `Sendable`. The built-in strategies are `Sendable`.

## Cancellation

Only an `AsyncFileSystem` copy can be cancelled, by cancelling the task that awaits it. A `FileSystem` copy cannot be cancelled.

If the task is already cancelled when the copy is called, the copy does not start. The destination is not touched.

Otherwise, the copy checks for cancellation between small steps. It checks before each entry of a directory and before each block of file data it copies (a few megabytes at most). A step that has begun runs to its end, so the copy may take a moment to stop. On Apple platforms, for example, all extended attributes of an item are copied in one step.

A cancellation that comes after the last check has no effect. The copy then finishes and reports as usual.

A cancelled copy leaves the destination as a copy stopped by an error does. [Error Handling](<doc:#Error-Handling>) says what stays there. With ``CopyItemOptions/preserveSrcAccessTime``, the copy still sets back the access times of the source items it has read (see [Source Access Time](<doc:#Source-Access-Time>)).

The cancellation is not an item error, and the copy does not pass it to `handleError(_:)`. Instead, `reportResult(_:)` gets a result whose ``RecursiveCopyResult/operationCancelled`` is `true`. The result keeps the errors collected before the cancellation. The built-in strategies report it this way:

- ``RecursiveCopyErrorStrategyProtocol/abortOnError`` and ``RecursiveCopyErrorStrategyProtocol/ignoreAll`` throw a ``PlatformError`` with the kind ``PlatformErrorKind/cancelled``. Its operation is ``PlatformError/Operation/recursiveCopy(srcRootPath:dstRootPath:)``, and its underlying error is a `CancellationError`.
- ``RecursiveCopyErrorStrategyProtocol/collectAndThrow`` throws the same error when it has collected no error. Otherwise, the underlying error is the ``RecursiveCopyResult/ItemErrorReport`` of the collected errors, and the kind is still `cancelled`.
- ``RecursiveCopyErrorStrategyProtocol/collectAndReturn`` does not throw. It returns the result, with `operationCancelled` set to `true`.

The strategies that ignore the failures of some steps, such as `collectAndThrow(ignoringErrorsOf:)`, report a cancellation like the strategies of the same names.

To tell a cancellation from failed items, check the ``PlatformError/kind`` of the thrown error. With `collectAndReturn`, check `operationCancelled`.

