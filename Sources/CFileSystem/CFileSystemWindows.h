#ifdef _WIN32

#include <windows.h>

inline DWORD makeLanguageIdentifier(USHORT primary, USHORT sub) {
    return MAKELANGID(primary, sub);
}


// Copied from <minwinbase.h> and <winnt.h> of Windows SDK 10.0.26100, which declare them only for
// NTDDI_VERSION >= NTDDI_WIN11_ZN
#if !defined(NTDDI_WIN11_ZN) || NTDDI_VERSION < NTDDI_WIN11_ZN
typedef enum _FILE_INFO_BY_NAME_CLASS {
    FileStatByNameInfo,
    FileStatLxByNameInfo,
    FileCaseSensitiveByNameInfo,
    FileStatBasicByNameInfo,
    MaximumFileInfoByNameClass
} FILE_INFO_BY_NAME_CLASS, *PFILE_INFO_BY_NAME_CLASS;

typedef struct _FILE_STAT_BASIC_INFORMATION {
    LARGE_INTEGER FileId;
    LARGE_INTEGER CreationTime;
    LARGE_INTEGER LastAccessTime;
    LARGE_INTEGER LastWriteTime;
    LARGE_INTEGER ChangeTime;
    LARGE_INTEGER AllocationSize;
    LARGE_INTEGER EndOfFile;
    DWORD FileAttributes;
    DWORD ReparseTag;
    DWORD NumberOfLinks;
    DWORD DeviceType;
    DWORD DeviceCharacteristics;
    DWORD Reserved;
    LARGE_INTEGER VolumeSerialNumber;
    FILE_ID_128 FileId128;
} FILE_STAT_BASIC_INFORMATION, *PFILE_STAT_BASIC_INFORMATION;
#endif

// Copied from <winnt.h> of Windows SDK 10.0.26100, which declares it regardless of NTDDI_VERSION
#ifndef NTDDI_WIN11_ZN
typedef struct _FILE_STAT_INFORMATION {
    LARGE_INTEGER FileId;
    LARGE_INTEGER CreationTime;
    LARGE_INTEGER LastAccessTime;
    LARGE_INTEGER LastWriteTime;
    LARGE_INTEGER ChangeTime;
    LARGE_INTEGER AllocationSize;
    LARGE_INTEGER EndOfFile;
    DWORD FileAttributes;
    DWORD ReparseTag;
    DWORD NumberOfLinks;
    ACCESS_MASK EffectiveAccess;
} FILE_STAT_INFORMATION, *PFILE_STAT_INFORMATION;
#endif


typedef BOOL(WINAPI* GetFileInformationByNameFuncPtrType)(
    PCWSTR FileName,
    FILE_INFO_BY_NAME_CLASS FileInformationClass,
    PVOID FileInfoBuffer,
    ULONG FileInfoBufferSize
);


GetFileInformationByNameFuncPtrType getGetFileInformationByNameFuncPtr();


/// Copied from Microsoft documentation: https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/ns-ntifs-_reparse_data_buffer
typedef struct {
    ULONG  ReparseTag;
    USHORT ReparseDataLength;
    USHORT Reserved;
    union {
        struct {
            USHORT SubstituteNameOffset;
            USHORT SubstituteNameLength;
            USHORT PrintNameOffset;
            USHORT PrintNameLength;
            ULONG  Flags;
            WCHAR  PathBuffer[1];
        } SymbolicLinkReparseBuffer;
        struct {
            USHORT SubstituteNameOffset;
            USHORT SubstituteNameLength;
            USHORT PrintNameOffset;
            USHORT PrintNameLength;
            WCHAR  PathBuffer[1];
        } MountPointReparseBuffer;
        struct {
            UCHAR DataBuffer[1];
        } GenericReparseBuffer;
    } DUMMYUNIONNAME;
} MAPPED_REPARSE_DATA_BUFFER;

inline WCHAR* getReparseDataBufferSymbolicLinkPathBuffer(MAPPED_REPARSE_DATA_BUFFER* buffer) {
    return buffer->SymbolicLinkReparseBuffer.PathBuffer;
}


extern const ACCESS_MASK _FILE_GENERIC_READ;
extern const ACCESS_MASK _FILE_GENERIC_WRITE;
extern const ACCESS_MASK _FILE_GENERIC_EXECUTE;
extern const ACCESS_MASK _FILE_ALL_ACCESS;


// Copied from <winternl.h>: the create dispositions and create options of `NtCreateFile`
#define FILE_OPEN                       0x00000001
#define FILE_CREATE                     0x00000002
#define FILE_OPEN_IF                    0x00000003
#define FILE_OVERWRITE                  0x00000004
#define FILE_OVERWRITE_IF               0x00000005
#define FILE_DIRECTORY_FILE                     0x00000001
#define FILE_WRITE_THROUGH                      0x00000002
#define FILE_SEQUENTIAL_ONLY                    0x00000004
#define FILE_NO_INTERMEDIATE_BUFFERING          0x00000008
#define FILE_SYNCHRONOUS_IO_ALERT               0x00000010
#define FILE_SYNCHRONOUS_IO_NONALERT            0x00000020
#define FILE_NON_DIRECTORY_FILE                 0x00000040
#define FILE_RANDOM_ACCESS                      0x00000800
#define FILE_DELETE_ON_CLOSE                    0x00001000
#define FILE_OPEN_FOR_BACKUP_INTENT             0x00004000
#define FILE_OPEN_REPARSE_POINT                 0x00200000


/// Opens `RelativeName` relative to an open file or directory handle through `NtCreateFile`, as a new file
/// object with its own access rights.
///
/// With an empty (or `NULL`) name the object behind `handle` itself is reopened: the Windows counterpart of
/// `openat(fd, ".")` for directories and of a per-call `ReOpenFile` for files. `ReOpenFile` cannot serve
/// directories. It always opens with `FILE_NON_DIRECTORY_FILE`, so on a directory it fails with
/// `ERROR_ACCESS_DENIED`, the Win32 mapping of `STATUS_FILE_IS_A_DIRECTORY`. An empty relative name instead names
/// the object itself: it keeps working after the item was renamed, and a directory reopened this way owns an
/// independent enumeration cursor (a `DuplicateHandle` copy would share the original's, and `DuplicateHandle`
/// can never widen the rights of a file handle).
///
/// A name relative to a directory handle names an entry of that directory. A name of the form `:name:$DATA` (or
/// `:name`) relative to a file or directory handle names an alternate data stream of that item itself, which
/// `CreateDisposition` `FILE_CREATE`, `FILE_OPEN_IF` or `FILE_OVERWRITE_IF` creates; relative to a stream handle,
/// the empty name reopens that stream. Relative to a handle of a symbolic link, `CreateOptions` must include
/// `FILE_OPEN_REPARSE_POINT`: without it the name resolves through the link, which, rooted at a directory link with
/// a relative target, opens or creates an entry of the target directory. Names are matched case-insensitively, as
/// `CreateFileW` does.
///
/// `DesiredAccess` is requested exactly as given: unlike `CreateFileW`, nothing adds `SYNCHRONIZE` or
/// `FILE_READ_ATTRIBUTES` behind the caller's back. `ShareAccess` takes the `FILE_SHARE_*` flags.
/// `CreateDisposition` is `FILE_OPEN`, `FILE_CREATE`, `FILE_OPEN_IF`, `FILE_OVERWRITE` or `FILE_OVERWRITE_IF`. The
/// last two empty an existing stream in the same operation, which the DACL must grant `FILE_WRITE_DATA` for. A named
/// stream is emptied alone; emptying the unnamed data stream also deletes the named streams and the extended
/// attributes of the item, and with `FILE_OPEN_REPARSE_POINT` its reparse point. `CreateOptions` are the
/// `NtCreateFile` create options: `FILE_DIRECTORY_FILE | FILE_SYNCHRONOUS_IO_NONALERT | FILE_OPEN_FOR_BACKUP_INTENT`
/// for the directory listing reopen (a synchronous file object, so the enumeration behind
/// `GetFileInformationByHandleEx` never sees `STATUS_PENDING`), 0 for a metadata reopen.
/// `FILE_SYNCHRONOUS_IO_*` requires `SYNCHRONIZE` in `DesiredAccess`; without it the handle is opened for
/// asynchronous I/O. The new handle is non-inheritable. A fresh access check runs against the object's current
/// DACL. On failure the function returns `INVALID_HANDLE_VALUE` and sets the last error to the Win32 code of the
/// `NTSTATUS`, e.g. `ERROR_ACCESS_DENIED`, `ERROR_DIRECTORY` when `FILE_DIRECTORY_FILE` is given for a
/// non-directory, or `ERROR_INVALID_HANDLE`.
HANDLE ReOpenHandle(
    HANDLE handle,
    PCWSTR RelativeName,
    ACCESS_MASK DesiredAccess,
    ULONG ShareAccess,
    ULONG CreateDisposition,
    ULONG CreateOptions
);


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
