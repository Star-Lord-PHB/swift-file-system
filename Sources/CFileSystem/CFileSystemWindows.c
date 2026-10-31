#ifdef _WIN32

#include "CFileSystemWindows.h"
#include <winternl.h>


static int GetFileInformationByNameFuncPtrInitialized = FALSE;
static GetFileInformationByNameFuncPtrType GetFileInformationByNameFuncPtrCache = NULL;


GetFileInformationByNameFuncPtrType getGetFileInformationByNameFuncPtr() {

    if (GetFileInformationByNameFuncPtrCache != NULL) {
        return GetFileInformationByNameFuncPtrCache;
    }
    if (GetFileInformationByNameFuncPtrInitialized) { return NULL; }

    HMODULE hModule = LoadLibraryW(L"kernel32.dll");
    if (hModule == NULL) { 
        GetFileInformationByNameFuncPtrInitialized = TRUE;
        return NULL; 
    }

    GetFileInformationByNameFuncPtrType funcPtr = (GetFileInformationByNameFuncPtrType)GetProcAddress(hModule,"GetFileInformationByName");

    if (funcPtr == NULL) {
        GetFileInformationByNameFuncPtrInitialized = TRUE;
        FreeLibrary(hModule);
        return NULL;
    }

    GetFileInformationByNameFuncPtrCache = funcPtr;
    GetFileInformationByNameFuncPtrInitialized = TRUE;

    return GetFileInformationByNameFuncPtrCache;

}



const ACCESS_MASK _FILE_GENERIC_READ = FILE_GENERIC_READ;
const ACCESS_MASK _FILE_GENERIC_WRITE = FILE_GENERIC_WRITE;
const ACCESS_MASK _FILE_GENERIC_EXECUTE = FILE_GENERIC_EXECUTE;
const ACCESS_MASK _FILE_ALL_ACCESS = FILE_ALL_ACCESS;



HANDLE ReOpenHandle(
    HANDLE handle,
    PCWSTR RelativeName,
    ACCESS_MASK DesiredAccess,
    ULONG ShareAccess,
    ULONG CreateDisposition,
    ULONG CreateOptions
) {

    // An empty name relative to `handle` resolves to the object itself.
    UNICODE_STRING name;
    RtlInitUnicodeString(&name, RelativeName != NULL ? RelativeName : L"");

    OBJECT_ATTRIBUTES attributes;
    InitializeObjectAttributes(&attributes, &name, OBJ_CASE_INSENSITIVE, handle, NULL);

    IO_STATUS_BLOCK ioStatus;
    HANDLE hReopened = INVALID_HANDLE_VALUE;

    NTSTATUS status = NtCreateFile(
        &hReopened,
        DesiredAccess,
        &attributes,
        &ioStatus,
        NULL,
        FILE_ATTRIBUTE_NORMAL,
        ShareAccess,
        CreateDisposition,
        CreateOptions,
        NULL,
        0
    );

    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return INVALID_HANDLE_VALUE;
    }

    return hReopened;

}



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
#define CFS_STATUS_PENDING          ((NTSTATUS)0x00000103L)
#define CFS_STATUS_NO_EAS_ON_FILE   ((NTSTATUS)0xC0000052L)

// FileEaInformation, which the FILE_INFORMATION_CLASS of <winternl.h> leaves out.
#define CFS_FILE_EA_INFORMATION_CLASS ((FILE_INFORMATION_CLASS)7)

typedef struct {
    ULONG EaSize;
} CFS_FILE_EA_INFORMATION;


// A handle opened for asynchronous I/O may complete these requests later, through its file object.
static NTSTATUS waitIfPending(HANDLE handle, NTSTATUS status, IO_STATUS_BLOCK *ioStatus) {
    if (status != CFS_STATUS_PENDING) { return status; }
    WaitForSingleObject(handle, INFINITE);
    return ioStatus->Status;
}


BOOL GetFileExtendedAttributesSize(HANDLE handle, ULONG *Size) {

    IO_STATUS_BLOCK ioStatus;
    CFS_FILE_EA_INFORMATION info = { 0 };

    NTSTATUS status = NtQueryInformationFile(handle, &ioStatus, &info, sizeof(info), CFS_FILE_EA_INFORMATION_CLASS);
    status = waitIfPending(handle, status, &ioStatus);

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
    status = waitIfPending(handle, status, &ioStatus);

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
    status = waitIfPending(handle, status, &ioStatus);

    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    return TRUE;

}

#endif 
