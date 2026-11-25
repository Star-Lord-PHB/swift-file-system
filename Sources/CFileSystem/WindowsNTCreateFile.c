#ifdef _WIN32

#include <WindowsNTCreateFile.h>
#include <winternl.h>


HANDLE NtCreateFileWrapped(
    HANDLE handle,
    PUNICODE_STRING_COMPAT Name,
    ACCESS_MASK DesiredAccess,
    ULONG ShareAccess,
    ULONG FileAttributes,
    ULONG CreateDisposition,
    ULONG CreateOptions,
    PSECURITY_DESCRIPTOR SecurityDescriptor
) {

    OBJECT_ATTRIBUTES attributes;
    InitializeObjectAttributes(&attributes, (PUNICODE_STRING)Name, OBJ_CASE_INSENSITIVE, handle, SecurityDescriptor);

    IO_STATUS_BLOCK ioStatus;
    HANDLE hReopened = INVALID_HANDLE_VALUE;

    NTSTATUS status = NtCreateFile(
        &hReopened,
        DesiredAccess,
        &attributes,
        &ioStatus,
        NULL,
        FileAttributes,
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

#endif
