#ifdef _WIN32

#include "WindowsExtendedAttribute.h"
#include <winternl.h>


// Exported by ntdll but not declared in <winternl.h>.
NTSYSAPI NTSTATUS NTAPI NtQueryInformationFile(
    HANDLE FileHandle,
    PIO_STATUS_BLOCK IoStatusBlock,
    PVOID FileInformation,
    ULONG Length,
    FILE_INFORMATION_CLASS FileInformationClass
);

NTSYSAPI NTSTATUS NTAPI NtQueryEaFile(
    HANDLE FileHandle,
    PIO_STATUS_BLOCK IoStatusBlock,
    PVOID Buffer,
    ULONG Length,
    BOOLEAN ReturnSingleEntry,
    PVOID EaList,
    ULONG EaListLength,
    PULONG EaIndex,
    BOOLEAN RestartScan
);

NTSYSAPI NTSTATUS NTAPI NtSetEaFile(
    HANDLE FileHandle,
    PIO_STATUS_BLOCK IoStatusBlock,
    PVOID Buffer,
    ULONG Length
);


// From <ntstatus.h>, which conflicts with <winnt.h> when included next to <windows.h>.
#define CFS_STATUS_NO_EAS_ON_FILE   ((NTSTATUS)0xC0000052L)

// FileEaInformation, which the FILE_INFORMATION_CLASS of <winternl.h> leaves out.
#define CFS_FILE_EA_INFORMATION_CLASS ((FILE_INFORMATION_CLASS)7)


typedef struct {
    ULONG EaSize;
} CFS_FILE_EA_INFORMATION;


// The three services below complete before they return, also on a handle opened for asynchronous I/O (without
// FILE_SYNCHRONOUS_IO_* or SYNCHRONIZE): the I/O manager waits for the request itself, so they never return
// STATUS_PENDING.


BOOL GetFileExtendedAttributesSize(HANDLE handle, ULONG *Size) {

    IO_STATUS_BLOCK ioStatus;
    CFS_FILE_EA_INFORMATION info = { 0 };

    NTSTATUS status = NtQueryInformationFile(handle, &ioStatus, &info, sizeof(info), CFS_FILE_EA_INFORMATION_CLASS);

    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    *Size = info.EaSize;
    return TRUE;

}


BOOL QueryFileExtendedAttributes(HANDLE handle, PVOID Buffer, ULONG Length, ULONG *BytesReturned) {

    IO_STATUS_BLOCK ioStatus;
    ioStatus.Information = 0;

    NTSTATUS status = NtQueryEaFile(handle, &ioStatus, Buffer, Length, FALSE, NULL, 0, NULL, TRUE);

    if (status == CFS_STATUS_NO_EAS_ON_FILE) {
        *BytesReturned = 0;
        return TRUE;
    }
    // STATUS_BUFFER_OVERFLOW is a warning, so it is caught here as well and becomes ERROR_MORE_DATA.
    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    *BytesReturned = (ULONG)ioStatus.Information;
    return TRUE;

}


BOOL SetFileExtendedAttributes(HANDLE handle, PVOID Buffer, ULONG Length) {

    IO_STATUS_BLOCK ioStatus;

    NTSTATUS status = NtSetEaFile(handle, &ioStatus, Buffer, Length);

    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    return TRUE;

}

#endif
