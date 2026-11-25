#if _WIN32
#pragma once

#include <windows.h>


inline DWORD makeLanguageIdentifier(USHORT primary, USHORT sub) {
    return MAKELANGID(primary, sub);
}

#endif
