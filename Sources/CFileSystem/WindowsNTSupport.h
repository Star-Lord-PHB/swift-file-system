#ifdef _WIN32
#pragma once

#include <windows.h>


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


// Copied from <subauth.h>
typedef struct {
    USHORT Length;
    USHORT MaximumLength;
    PWSTR  Buffer;
} UNICODE_STRING_COMPAT, *PUNICODE_STRING_COMPAT;


VOID InitUnicodeString(
    PUNICODE_STRING_COMPAT DestinationString,
    PCWSTR SourceString
);


VOID FreeUnicodeString(PUNICODE_STRING_COMPAT UnicodeString);


BOOL DosPathNameToNtPathNameCompat(
    PCWSTR DosFileName,
    PUNICODE_STRING_COMPAT NtFileName,
    PWSTR *FilePart,
    PVOID Reserved
);


/// Gets the access granted to `handle` (`GrantedAccess` of `ObjectBasicInformation` through `NtQueryObject`), which
/// calls through the handle are checked against. Checks that go by the file object instead, such as share modes and
/// the file system controls NTFS checks itself, see the access of the open the file object was created by, which a
/// handle duplicated with less access still refers to. No particular access right is needed. On failure the function
/// returns `FALSE` and sets the last error to the Win32 code of the `NTSTATUS`.
BOOL GetHandleGrantedAccess(HANDLE handle, ACCESS_MASK *GrantedAccess);

#endif
