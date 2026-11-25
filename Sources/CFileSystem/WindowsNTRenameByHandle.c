#ifdef _WIN32

#include "WindowsNTRenameByHandle.h"
#include <winternl.h>

// Exported by ntdll but not declared in <winternl.h>.
__kernel_entry NTSYSCALLAPI NTSTATUS NtSetInformationFile(
    HANDLE                 FileHandle,
    PIO_STATUS_BLOCK       IoStatusBlock,
    PVOID                  FileInformation,
    ULONG                  Length,
    FILE_INFORMATION_CLASS FileInformationClass
);


BOOL NtRenameFileByHandle(
    HANDLE FileHandle,
    PVOID FileRenameInformation,
    ULONG Length
) {

    IO_STATUS_BLOCK ioStatus;

    NTSTATUS status = NtSetInformationFile(FileHandle, &ioStatus, FileRenameInformation, Length, (FILE_INFORMATION_CLASS)10 /* FileRenameInformation */);
    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    return TRUE;

}


BOOL NtRenameFileByHandleEx(
    HANDLE FileHandle,
    PVOID FileRenameInformation,
    ULONG Length
) {

    IO_STATUS_BLOCK ioStatus;

    NTSTATUS status = NtSetInformationFile(FileHandle, &ioStatus, FileRenameInformation, Length, (FILE_INFORMATION_CLASS)65 /* FileRenameInformationEx */);
    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    return TRUE;

}

#endif
