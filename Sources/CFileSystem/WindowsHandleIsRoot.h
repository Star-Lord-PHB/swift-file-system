#ifdef _WIN32
#pragma once

#include <windows.h>


/// Whether the directory behind `hFile` is the root of its volume, or of a share on a remote file system: its name
/// (`FileNameInfo`), relative to the volume and without its trailing backslashes, is empty, or has at most two
/// components (`\server\share`) on a remote device (`FileIsRemoteDeviceInformation` through
/// `NtQueryInformationFile`). `FALSE` when either query fails, or when the name does not fit 1024 characters, which no
/// such root's does.
BOOL IsRootDirectory(HANDLE hFile);

#endif
