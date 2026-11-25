#ifdef _WIN32
#pragma once

#include <windows.h>


/// Gets the size in bytes of the `FILE_FULL_EA_INFORMATION` chain holding every extended attribute of the
/// file behind `handle` (`FileEaInformation` through `NtQueryInformationFile`), 0 when it has none. No
/// particular access right is needed.
///
/// The size covers the padding of the last entry, so a buffer of this size always fits the chain
/// `QueryFileExtendedAttributes` returns, as long as the attributes do not grow in between. On failure the
/// function returns `FALSE` and sets the last error to the Win32 code of the `NTSTATUS`.
BOOL GetFileExtendedAttributesSize(HANDLE handle, ULONG *Size);

/// Reads every extended attribute of the file behind `handle` into `Buffer` as one `FILE_FULL_EA_INFORMATION`
/// chain through `NtQueryEaFile`, and stores the length of the chain in `*BytesReturned`: 0 when the file has
/// none. `handle` needs `FILE_READ_EA`.
///
/// Only whole entries are returned. When `Buffer` cannot hold them all the function fails with
/// `ERROR_MORE_DATA`, or `ERROR_INSUFFICIENT_BUFFER` when not even one fits; the caller queries the size again
/// and retries. A file system without extended attributes fails with `ERROR_EAS_NOT_SUPPORTED` (or
/// `ERROR_INVALID_FUNCTION`). On failure the function returns `FALSE` and sets the last error to the Win32
/// code of the `NTSTATUS`.
BOOL QueryFileExtendedAttributes(HANDLE handle, PVOID Buffer, ULONG Length, ULONG *BytesReturned);

/// Writes a `FILE_FULL_EA_INFORMATION` chain to the file behind `handle` through `NtSetEaFile`: each entry
/// replaces the attribute of the same name, and one with an empty value deletes it. `handle` needs
/// `FILE_WRITE_EA`, and `Buffer` must be `ULONG`-aligned.
///
/// The chain is validated as a whole before anything is written. Names starting with `$Kernel.` are reserved
/// for kernel mode and silently skipped. On failure the function returns `FALSE` and sets the last error to
/// the Win32 code of the `NTSTATUS`.
BOOL SetFileExtendedAttributes(HANDLE handle, PVOID Buffer, ULONG Length);

#endif
