#ifdef _WIN32

#include "WindowsNTSupport.h"
#include <winternl.h>


// Exported by ntdll but not declared in <winternl.h>.
NTSTATUS RtlDosPathNameToNtPathName_U_WithStatus(
    __in PCWSTR DosFileName,
    __out PUNICODE_STRING NtFileName,
    __deref_opt_out_opt PWSTR *FilePart,
    __reserved PVOID Reserved
);


VOID InitUnicodeString(
    PUNICODE_STRING_COMPAT DestinationString,
    PCWSTR SourceString
) {
    RtlInitUnicodeString((PUNICODE_STRING)DestinationString, SourceString);
}


VOID FreeUnicodeString(PUNICODE_STRING_COMPAT UnicodeString) {
    RtlFreeUnicodeString((PUNICODE_STRING)UnicodeString);
}


BOOL DosPathNameToNtPathNameCompat(
    PCWSTR DosFileName,
    PUNICODE_STRING_COMPAT NtFileName,
    PWSTR *FilePart,
    PVOID Reserved
) {

    NTSTATUS status = RtlDosPathNameToNtPathName_U_WithStatus(DosFileName, (PUNICODE_STRING)NtFileName, FilePart, Reserved);
    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    return TRUE;

}


BOOL GetHandleGrantedAccess(HANDLE handle, ACCESS_MASK *GrantedAccess) {

    PUBLIC_OBJECT_BASIC_INFORMATION information;
    NTSTATUS status = NtQueryObject(handle, ObjectBasicInformation, &information, sizeof(information), NULL);
    if (status < 0) {
        SetLastError(RtlNtStatusToDosError(status));
        return FALSE;
    }

    *GrantedAccess = information.GrantedAccess;
    return TRUE;

}

#endif
