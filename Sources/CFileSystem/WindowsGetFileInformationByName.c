#ifdef _WIN32

#include "WindowsGetFileInformationByName.h"


GetFileInformationByNameFuncPtrType getGetFileInformationByNameFuncPtr() {

    static int GetFileInformationByNameFuncPtrInitialized = FALSE;
    static GetFileInformationByNameFuncPtrType GetFileInformationByNameFuncPtrCache = NULL;

    if (GetFileInformationByNameFuncPtrInitialized) {
        return GetFileInformationByNameFuncPtrCache;
    }

    GetFileInformationByNameFuncPtrInitialized = TRUE;

    HMODULE kernel32Module = GetModuleHandleW(L"kernel32.dll");
    if (kernel32Module == NULL) {
        return NULL;
    }

    GetFileInformationByNameFuncPtrCache = (GetFileInformationByNameFuncPtrType)GetProcAddress(
        kernel32Module, "GetFileInformationByName"
    );

    return GetFileInformationByNameFuncPtrCache;

}

#endif
