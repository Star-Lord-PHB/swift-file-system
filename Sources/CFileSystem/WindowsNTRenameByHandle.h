#ifdef _WIN32
#pragma once

#include <windows.h>


BOOL NtRenameFileByHandle(
    HANDLE FileHandle,
    PVOID FileRenameInformation,
    ULONG Length
);


BOOL NtRenameFileByHandleEx(
    HANDLE FileHandle,
    PVOID FileRenameInformation,
    ULONG Length
);

#endif
