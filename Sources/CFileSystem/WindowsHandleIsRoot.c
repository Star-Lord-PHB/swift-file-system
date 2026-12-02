#ifdef _WIN32

#include "WindowsHandleIsRoot.h"
#include <winternl.h>


// Exported by ntdll but not declared in <winternl.h>.
NTSYSAPI NTSTATUS NTAPI NtQueryInformationFile(HANDLE, PIO_STATUS_BLOCK, PVOID, ULONG, FILE_INFORMATION_CLASS);

// Copied from https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/wdm/ns-wdm-_file_is_remote_device_information
typedef struct _FILE_IS_REMOTE_DEVICE_INFORMATION {
  BOOLEAN IsRemote;
} FILE_IS_REMOTE_DEVICE_INFORMATION, *PFILE_IS_REMOTE_DEVICE_INFORMATION;


BOOL IsRootDirectory(HANDLE hFile) {
    
    union { 
        FILE_NAME_INFO info;
        BYTE raw[sizeof(FILE_NAME_INFO) + 1024 * sizeof(WCHAR)];
    } buffer;

    if (!GetFileInformationByHandleEx(hFile, FileNameInfo, &buffer.info, sizeof(buffer))) {
        // Failed to get file name information, can be caused by insufficient buffer size or other errors.
        // For insufficient buffer size, the root dir name should not be that long, so it cannot be a root dir.
        // For other errors, it cannot be determined and we also treat it as not a root dir.
        return FALSE;
    }

    // Remove trailing backslashes
    size_t nameEffectiveCharCount = buffer.info.FileNameLength / sizeof(WCHAR);
    while (nameEffectiveCharCount > 0 && buffer.info.FileName[nameEffectiveCharCount - 1] == L'\\') {
        nameEffectiveCharCount--;
    }

    if (nameEffectiveCharCount == 0) {
        // The file name is empty after removing trailing backslashes, which means it is a root dir.
        return TRUE;
    }

    int componentCount = 0;
    for (size_t i = 0; i < nameEffectiveCharCount; i++) {
        if (buffer.info.FileName[i] == L'\\') {
            componentCount++;
        }
        if (componentCount > 2) {
            // A name with more than 2 components cannot be a root dir (a remote path has at most 2 components)
            return FALSE;
        }
    }

    // Name has 1 or 2 components, check if it is a remote path.

    IO_STATUS_BLOCK ioStatusBlock;
    FILE_IS_REMOTE_DEVICE_INFORMATION isRemoteInfo;

    if (!NT_SUCCESS(NtQueryInformationFile(hFile, &ioStatusBlock, &isRemoteInfo, sizeof(isRemoteInfo), (FILE_INFORMATION_CLASS)51 /* FileIsRemoteDeviceInformation */))) {
        // Failed to query remote device information, treat it as not a root dir.
        return FALSE;
    }

    // A remote device root can have 1 or 2 components, while a local one should have none.
    return isRemoteInfo.IsRemote;

}

#endif
