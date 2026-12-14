#ifdef _WIN32
#pragma once

#include <windows.h>
#include "WindowsNTSupport.h"


/// Opens or creates `Name` through `NtCreateFile`, as a new file object with its own access rights: relative to
/// the open file or directory `handle`, or, with a `NULL` `handle`, at the absolute NT path `Name` (such as one
/// `DosPathNameToNtPathNameCompat` makes, freed with `FreeUnicodeString`). The NT layer resolves no
/// working-directory-relative names, so a `NULL` `handle` takes a full NT path.
///
/// With an empty (or `NULL`) name the object behind `handle` itself is reopened: the Windows counterpart of
/// `openat(fd, ".")` for directories and of a per-call `ReOpenFile` for files. `ReOpenFile` cannot serve
/// directories. It always opens with `FILE_NON_DIRECTORY_FILE`, so on a directory it fails with `ERROR_ACCESS_DENIED`,
/// the Win32 mapping of `STATUS_FILE_IS_A_DIRECTORY`. An empty relative name instead names the object itself: on a
/// local volume it keeps working after the item was renamed, and a directory reopened this way owns an independent
/// enumeration cursor (a `DuplicateHandle` copy would share the original's, and `DuplicateHandle` can never widen the
/// rights of a file handle).
///
/// A name relative to a directory handle names an entry of that directory. A name of the form `:name:$DATA` (or
/// `:name`) relative to a file or directory handle names an alternate data stream of that item itself, which
/// `CreateDisposition` `FILE_CREATE`, `FILE_OPEN_IF` or `FILE_OVERWRITE_IF` creates; relative to a stream handle,
/// the empty name reopens that stream. Relative to a handle of a symbolic link, `CreateOptions` must include
/// `FILE_OPEN_REPARSE_POINT`: without it the name resolves through the link, which, rooted at a directory link with
/// a relative target, opens or creates an entry of the target directory. The empty name instead fails without it:
/// with `ERROR_INVALID_REPARSE_DATA` relative to a handle of a link itself, or of a junction itself on a local volume,
/// and with `ERROR_CANT_ACCESS_FILE` relative to a handle of an item whose reparse tag no filter handles. Over SMB, the
/// redirector rebuilds a relative open from the name the related handle was opened with, so the empty name resolves
/// that name again rather than naming the object behind the handle: a junction it names is followed without
/// `FILE_OPEN_REPARSE_POINT` and opened itself with it, whichever item the handle refers to. Names are matched
/// case-insensitively, as `CreateFileW` does.
///
/// `DesiredAccess` is requested exactly as given: unlike `CreateFileW`, nothing adds `SYNCHRONIZE` or
/// `FILE_READ_ATTRIBUTES` behind the caller's back. `ShareAccess` takes the `FILE_SHARE_*` flags.
/// `CreateDisposition` is `FILE_OPEN`, `FILE_CREATE`, `FILE_OPEN_IF`, `FILE_OVERWRITE` or `FILE_OVERWRITE_IF`. The
/// last two empty an existing stream in the same operation, which the DACL must grant `FILE_WRITE_DATA` for. A named
/// stream is emptied alone; emptying the unnamed data stream also deletes the named streams and the extended
/// attributes of the item, and with `FILE_OPEN_REPARSE_POINT` its reparse point. `CreateOptions` are the
/// `NtCreateFile` create options: `FILE_DIRECTORY_FILE | FILE_SYNCHRONOUS_IO_NONALERT | FILE_OPEN_FOR_BACKUP_INTENT`
/// for the directory listing reopen (a synchronous file object, so the enumeration behind
/// `GetFileInformationByHandleEx` never sees `STATUS_PENDING`), and for a metadata reopen `FILE_OPEN_REPARSE_POINT`
/// when the open info of the handle tells that it was opened with `FILE_FLAG_OPEN_REPARSE_POINT`, 0 when it tells
/// that it was not. When that isn't known, it is `FILE_OPEN_REPARSE_POINT` when the reparse tag read through `handle`
/// is a name surrogate and 0 otherwise, an open the caller retries with `FILE_OPEN_REPARSE_POINT` when it fails with
/// `ERROR_CANT_ACCESS_FILE`.
/// `FILE_SYNCHRONOUS_IO_*` requires `SYNCHRONIZE` in `DesiredAccess`; without it the handle is opened for
/// asynchronous I/O. The new handle is non-inheritable.
///
/// `FileAttributes` are the attributes of an item the call creates, and those an emptied unnamed data stream is
/// opened with: emptying it on a hidden or system item is denied unless they include that attribute.
/// `SecurityDescriptor` is the security descriptor of an item the call creates; with `NULL` the item gets the DACL it
/// inherits.
///
/// An existing object is opened after a fresh access check against its current DACL. An item the call creates is
/// opened with the rights requested, whatever the DACL it gets grants, except under an inheritable OWNER RIGHTS entry
/// that withholds `WRITE_DAC`: there a creation passing `SecurityDescriptor` is refused, and one without it drops
/// `WRITE_DAC`, and `WRITE_OWNER` when the entry withholds that too, from the rights granted without failing.
///
/// On failure the function returns `INVALID_HANDLE_VALUE` and sets the last error to the Win32 code of the
/// `NTSTATUS`, e.g. `ERROR_ACCESS_DENIED`, `ERROR_DIRECTORY` when `FILE_DIRECTORY_FILE` is given for a
/// non-directory, or `ERROR_INVALID_HANDLE`.
HANDLE NtCreateFileWrapped(
    HANDLE handle,
    PUNICODE_STRING_COMPAT Name,
    ACCESS_MASK DesiredAccess,
    ULONG ShareAccess,
    ULONG FileAttributes,
    ULONG CreateDisposition,
    ULONG CreateOptions,
    PSECURITY_DESCRIPTOR SecurityDescriptor
);

#endif
