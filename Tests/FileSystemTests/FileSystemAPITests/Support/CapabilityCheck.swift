import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem

/// Environment capability checks that cancel the test when a capability it needs is absent.
///
/// Where it can, a check exercises the capability natively, independent of the library under
/// test, right where the test is about to use it, so it sees the same file system and access
/// policy as the test itself; the others look up the process identity, the identities available
/// to it, or an API's presence. A failure that does not mean "absent" fails the test instead.
extension FileSystemTestSupport {

    /// Cancels the test when a hard link to the item at `existingPath` cannot be created at `path`.
    ///
    /// The check links the item itself without following a symlink, as `createHardLink(at:for:)`
    /// does, and removes the link again, so `path` must not exist yet. Access denials and file
    /// systems without hard links mean the capability is absent (Android's SELinux policy never
    /// allows the adb shell domain or apps to create hard links).
    static func requireHardLinkCreationAvailable(
        at path: FilePath,
        for existingPath: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let created = path.withPlatformString { linkPointer in
            existingPath.withPlatformString { CreateHardLinkW(linkPointer, $0, nil) }
        }
        if created {
            try #require(
                path.withPlatformString { DeleteFileW($0) },
                "Removing the probe link failed with error \(GetLastError())",
                sourceLocation: sourceLocation
            )
            return
        }
        let error = GetLastError()
        // Access denied, or a volume without hard links (FAT and exFAT report an invalid function).
        let absent = [ERROR_ACCESS_DENIED, ERROR_INVALID_FUNCTION, ERROR_NOT_SUPPORTED].map { DWORD($0) }
        try #require(
            absent.contains(error),
            "CreateHardLinkW failed with error \(error)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Creating a hard link is not permitted here (error \(error))",
            sourceLocation: sourceLocation
        )
        #else
        let result = path.withPlatformString { linkPointer in
            existingPath.withPlatformString { linkat(AT_FDCWD, $0, AT_FDCWD, linkPointer, 0) }
        }
        if result == 0 {
            try #require(
                path.withPlatformString { unlink($0) } == 0,
                "Removing the probe link failed with errno \(errno)",
                sourceLocation: sourceLocation
            )
            return
        }
        // ENOTSUP: Darwin file systems that refuse linking a symlink itself.
        try #require(
            errno == EACCES || errno == EPERM || errno == ENOTSUP,
            "linkat failed with errno \(errno)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Creating a hard link is not permitted here (errno \(errno))",
            sourceLocation: sourceLocation
        )
        #endif
    }


    /// Cancels the test when the process cannot create a symbolic link the way a copy recreates
    /// one: on Windows by writing its reparse data onto an empty item.
    ///
    /// Writing a symbolic link's reparse data needs SeCreateSymbolicLinkPrivilege enabled in the
    /// token. `CreateSymbolicLinkW`, which the fixtures use, enables a held privilege for the call;
    /// the copy does not, so where the token holds it disabled (an administrator token, such as
    /// the container account of the Windows CI image) every copy of a link fails. The check writes
    /// the reparse data onto a probe file at a fixed path in the workspace and removes it again, so
    /// call this at most once per workspace, before the fixtures. Elsewhere creating a link needs
    /// nothing the fixtures did not already, and the check does nothing.
    static func requireSymlinkCopyAvailable(
        in workspace: Workspace,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(WinSDK)
        let probe = workspace.path("symlink-copy-probe")
        let handle = probe.withPlatformString {
            CreateFileW(
                $0,
                DWORD(FILE_WRITE_ATTRIBUTES),
                0,
                nil,
                DWORD(CREATE_NEW),
                DWORD(FILE_FLAG_OPEN_REPARSE_POINT),
                nil
            )
        }
        try #require(
            handle != INVALID_HANDLE_VALUE,
            "Creating the probe file failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
        // A relative link to `target`: the tag, the data length, then the substitute and print
        // names, both `target`, after the flags.
        let name = Array("target".utf16)
        var reparseData = [UInt8]()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { reparseData.append(contentsOf: $0) }
        }
        append(UInt32(IO_REPARSE_TAG_SYMLINK))
        append(UInt16(12 + 4 * name.count))
        append(UInt16(0))
        append(UInt16(0))
        append(UInt16(2 * name.count))
        append(UInt16(2 * name.count))
        append(UInt16(2 * name.count))
        append(UInt32(1))                                          // SYMLINK_FLAG_RELATIVE
        for unit in name + name { append(unit) }
        var bytesReturned = DWORD(0)
        let created = reparseData.withUnsafeMutableBytes {
            DeviceIoControl(
                handle,
                DWORD(FSCTL_SET_REPARSE_POINT),
                $0.baseAddress,
                DWORD($0.count),
                nil,
                0,
                &bytesReturned,
                nil
            )
        }
        let error = GetLastError()
        CloseHandle(handle)
        try #require(
            probe.withPlatformString { DeleteFileW($0) },
            "Removing the probe file failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
        if created { return }
        try #require(
            error == DWORD(ERROR_PRIVILEGE_NOT_HELD),
            "FSCTL_SET_REPARSE_POINT failed with error \(error)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "The token does not hold SeCreateSymbolicLinkPrivilege enabled",
            sourceLocation: sourceLocation
        )
        #endif
    }


    /// Cancels the test when the file system at `directory` rejects names that are not valid
    /// Unicode (see ``nonUnicodeName(_:)``).
    ///
    /// The check creates a directory with such a name in `directory` and removes it again. APFS
    /// rejects these names with EILSEQ; NTFS and byte-oriented file systems such as ext4 store them.
    static func requireNonUnicodeNamesAvailable(
        in directory: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let probe = directory.appending(nonUnicodeName("non-unicode-probe"))
        #if canImport(WinSDK)
        if probe.withPlatformString({ CreateDirectoryW($0, nil) }) {
            try #require(
                probe.withPlatformString { RemoveDirectoryW($0) },
                "Removing the probe directory failed with error \(GetLastError())",
                sourceLocation: sourceLocation
            )
            return
        }
        let error = GetLastError()
        try #require(
            error == DWORD(ERROR_INVALID_NAME),
            "CreateDirectoryW failed with error \(error)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "The file system rejects names that are not valid Unicode (error \(error))",
            sourceLocation: sourceLocation
        )
        #else
        if probe.withPlatformString({ mkdir($0, 0o755) }) == 0 {
            try #require(
                probe.withPlatformString { rmdir($0) } == 0,
                "Removing the probe directory failed with errno \(errno)",
                sourceLocation: sourceLocation
            )
            return
        }
        try #require(
            errno == EILSEQ,
            "mkdir failed with errno \(errno)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "The file system rejects names that are not valid Unicode (errno \(errno))",
            sourceLocation: sourceLocation
        )
        #endif
    }


    /// Cancels the test when the attribute query of the item at `path` does not report
    /// `attributes` as supported, so the test could not observe them there.
    ///
    /// Only Linux and Android can lack them: statx reports the supported attributes per file
    /// system, and none where statx is not used (kernels before 4.11, and Android before API 30,
    /// where the statx shim falls back to `fstatat`).
    static func requireAttributeQueryAvailable(
        for attributes: PlatformFileAttributes,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let captured = try ItemMetadata.captureAttributes(at: path, sourceLocation: sourceLocation)
        if !captured.supported.isSuperset(of: attributes) {
            try Test.cancel(
                "The attribute query does not report \(attributes) here",
                sourceLocation: sourceLocation
            )
        }
    }


    /// Cancels the test when reads on `workspace`'s volume do not push access times forward (a
    /// `noatime` mount, or NTFS with last-access updates disabled), so the test could neither
    /// observe that push nor prove it was undone.
    ///
    /// The probe file sits at a fixed path in the workspace, so call this at most once per
    /// workspace.
    static func requireAccessTimeUpdatesOnRead(
        in workspace: Workspace,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        if try !volumeUpdatesAccessTimeOnRead(in: workspace, sourceLocation: sourceLocation) {
            try Test.cancel(
                "The volume does not update access times on read",
                sourceLocation: sourceLocation
            )
        }
    }


    /// Returns a group other than `excludedGroup` that the current process may give an item,
    /// cancelling the test when there is none.
    static func requireReplacementGroup(
        excluding excludedGroup: PlatformIdentity.RawID,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> PlatformIdentity {
        if let group = try replacementGroup(excluding: excludedGroup, sourceLocation: sourceLocation) {
            return group
        }
        #if canImport(WinSDK)
        try Test.cancel(
            "The current token has no alternate enabled group",
            sourceLocation: sourceLocation
        )
        #else
        try Test.cancel(
            "No alternate group is available to the current process",
            sourceLocation: sourceLocation
        )
        #endif
    }


    #if canImport(WinSDK)
    /// Returns an owner other than `excludedOwner` that the current token may assign, cancelling
    /// the test when there is none.
    static func requireReplacementOwner(
        excluding excludedOwner: WindowsSid,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> PlatformIdentity {
        if let owner = try replacementOwner(excluding: excludedOwner, sourceLocation: sourceLocation) {
            return owner
        }
        try Test.cancel(
            "The current token has no alternate assignable owner",
            sourceLocation: sourceLocation
        )
    }


    /// Returns the lowest named integrity level above the process token's, cancelling the test when
    /// there is none or when the token may still label an item with it, as a token with
    /// `SeRelabelPrivilege` may. The probe labels the item at `path` natively, so it should be a
    /// scratch item; a rejection with any error other than `ERROR_INVALID_LABEL` fails the test.
    static func requireIntegrityLevelAboveCaller(
        probingAt path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> WindowsIntegrityLevel {
        let callerLevel = try callerIntegrityLevel(sourceLocation: sourceLocation)
        let namedLevels = [
            .untrusted, .low, .medium, .mediumPlus, .high, .system, .protectedProcess,
        ] as [WindowsIntegrityLevel]
        guard let level = namedLevels.first(where: { $0.rawValue > callerLevel.rawValue }) else {
            try Test.cancel(
                "No named integrity level is above the current token's",
                sourceLocation: sourceLocation
            )
        }
        let result = try writeNativeWindowsSacl(
            fromSddl: "S:(ML;;NW;;;S-1-16-\(level.rawValue))",
            members: .mandatoryLabel,
            at: path,
            sourceLocation: sourceLocation
        )
        if result == ERROR_SUCCESS {
            try Test.cancel(
                "The current token may label an item above its own integrity level",
                sourceLocation: sourceLocation
            )
        }
        try #require(
            result == DWORD(ERROR_INVALID_LABEL),
            "SetNamedSecurityInfoW failed with error \(result)",
            sourceLocation: sourceLocation
        )
        return level
    }


    /// Cancels the test when the current token can still list the directory at `path` despite the
    /// deny ACE installed on it (for example a token with enabled backup privileges).
    static func requireListingDenied(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var findData = WIN32_FIND_DATAW()
        let handle = path.appending("*").withPlatformString { pattern in
            FindFirstFileW(pattern, &findData)
        }
        if let handle, handle != INVALID_HANDLE_VALUE {
            FindClose(handle)
            try Test.cancel(
                "The current token is not subject to the installed deny ACE",
                sourceLocation: sourceLocation
            )
        }
    }


    /// Cancels the test when the current token can still open the item at `path` for `access`
    /// despite the deny ACE installed on it, as a token with enabled backup or restore privileges
    /// can. A denial with any other error fails the test.
    ///
    /// The probe opens by path with backup semantics, the most that an open of the copy asking for
    /// `access` carries. The copy opens its roots by path, with backup semantics but for the
    /// metadata handle of a file root: the dispatch first opens the source root for
    /// `FILE_READ_ATTRIBUTES` and `SYNCHRONIZE` alone, then the copy of a directory or link root
    /// opens its metadata handle; an existing destination root is opened to tell its kind, or as
    /// the directory to merge or skip into. Below the roots, items are opened relative to their
    /// parent without, but for the handles that list source directories, which carry backup
    /// intent; a reopen of a handle carries at most what the handle was opened with. It tells
    /// nothing about the handle that creates a new item, which the copy keeps: the creation grants
    /// it what it asks for whatever deny entries the item inherits.
    static func requireAccessDenied(
        _ access: WindowsAccessMask,
        at path: FilePath,
        followSymlink: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let noFollowFlag = followSymlink ? DWORD(0) : DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
        let handle = path.withPlatformString { pathPointer in
            CreateFileW(
                pathPointer,
                access.rawValue,
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS) | noFollowFlag,
                nil
            )
        }
        let error = GetLastError()
        if let handle, handle != INVALID_HANDLE_VALUE {
            CloseHandle(handle)
            try Test.cancel(
                "The current token is not subject to the installed deny ACE",
                sourceLocation: sourceLocation
            )
        }
        try #require(
            error == DWORD(ERROR_ACCESS_DENIED),
            "CreateFileW failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }


    /// Cancels the test when `GetFileInformationByName` is unavailable; it arrived with
    /// Windows 11 24H2 and Windows Server 2025.
    static func requireFileInformationByNameAvailable(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        if getGetFileInformationByNameFuncPtr() == nil {
            try Test.cancel(
                "GetFileInformationByName is unavailable on this system",
                sourceLocation: sourceLocation
            )
        }
    }


    /// Cancels the test when the current token may give an item the owner of any of the items at
    /// `paths`, as an enabled `SeRestorePrivilege` or an owner group (`SE_GROUP_OWNER`) lets it.
    ///
    /// The check creates a probe file at a fixed path in the workspace, opened with `WRITE_OWNER` at
    /// its creation so that it does not depend on the DACL the workspace gives it, and natively
    /// writes each distinct owner in turn: a refused owner write changes nothing. Only
    /// `ERROR_INVALID_OWNER` for all of them lets the test go on; any other failure fails it. The
    /// probe is deleted on close. Call it at most once per workspace.
    static func requireOwnerNotAssignable(
        ofItemsAt paths: [FilePath],
        in workspace: Workspace,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var owners = [WindowsSid]()
        for path in paths {
            let owner = try ItemMetadata.captureSecurity(at: path, sourceLocation: sourceLocation)
                .owner.rawId
            if !owners.contains(owner) {
                owners.append(owner)
            }
        }
        let probe = workspace.path("owner-probe")
        let handle = probe.withPlatformString { probePointer in
            CreateFileW(
                probePointer,
                DWORD(WRITE_OWNER) | DWORD(DELETE),
                0,
                nil,
                DWORD(CREATE_NEW),
                DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_DELETE_ON_CLOSE),
                nil
            )
        }
        try #require(
            handle != INVALID_HANDLE_VALUE,
            "Creating the probe file failed with error \(GetLastError())",
            sourceLocation: sourceLocation
        )
        defer { CloseHandle(handle) }
        for owner in owners {
            let result = owner.withUnsafePSid { ownerPointer in
                SetSecurityInfo(
                    handle,
                    SE_FILE_OBJECT,
                    DWORD(OWNER_SECURITY_INFORMATION),
                    ownerPointer,
                    nil,
                    nil,
                    nil
                )
            }
            if result == ERROR_SUCCESS {
                try Test.cancel(
                    "The current token may give an item the owner \(owner)",
                    sourceLocation: sourceLocation
                )
            }
            try #require(
                result == DWORD(ERROR_INVALID_OWNER),
                "Writing the owner \(owner) failed with error \(result)",
                sourceLocation: sourceLocation
            )
        }
    }


    /// Cancels the test when the current token may give an item the owner of the item at `path`,
    /// as ``requireOwnerNotAssignable(ofItemsAt:in:sourceLocation:)`` checks.
    static func requireOwnerNotAssignable(
        ofItemAt path: FilePath,
        in workspace: Workspace,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try requireOwnerNotAssignable(ofItemsAt: [path], in: workspace, sourceLocation: sourceLocation)
    }
    #else
    /// Cancels the test when giving an item the owner and group of the item at `path` would not be
    /// refused for a lack of permission. Another owner alone does not say so: a process may hold
    /// `CAP_CHOWN` without being root, and in a user namespace the ids may be unmapped (`EINVAL`).
    ///
    /// The check gives a probe file at a fixed path in the workspace the owner and group of the item and
    /// removes it again; any other failure than these fails the test. Call it at most once per workspace.
    static func requireOwnerNotAssignable(
        ofItemAt path: FilePath,
        in workspace: Workspace,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let ownership = try ItemMetadata.captureSecurity(at: path, sourceLocation: sourceLocation).ownership
        let probe = try workspace.makeFile(at: "owner-probe", sourceLocation: sourceLocation)
        let result = probe.withPlatformString { lchown($0, ownership.owner.rawId, ownership.group.rawId) }
        let error = errno
        try #require(
            probe.withPlatformString { unlink($0) } == 0,
            "Removing the probe file failed with errno \(errno)",
            sourceLocation: sourceLocation
        )
        if result == 0 || error == EINVAL {
            try Test.cancel(
                "Giving an item the owner of \(path) is not refused for a lack of permission here (result \(result), errno \(error))",
                sourceLocation: sourceLocation
            )
        }
        try #require(error == EPERM, "lchown failed with errno \(error)", sourceLocation: sourceLocation)
    }


    /// Cancels the test when the process is not subject to POSIX permission checks, so a denial
    /// the test sets up would not take effect: root bypasses the permission bits.
    static func requirePermissionChecksEnforced(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        if geteuid() == 0 {
            try Test.cancel(
                "Root is not subject to POSIX permission checks",
                sourceLocation: sourceLocation
            )
        }
    }
    #endif


    /// Cancels the test when the file system at `path` does not support user extended attributes
    /// (or on platforms without extended attribute support, such as OpenBSD).
    static func requireExtendedAttributesAvailable(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #if canImport(Darwin) || os(Linux) || os(Android)
        #if canImport(Darwin)
        let probeName = "com.example.sfs.capability-probe"
        #else
        let probeName = "user.sfs.capability-probe"
        #endif
        var byte = 0x42 as UInt8
        let result = withUnsafeBytes(of: &byte) { ptr in
            path.withPlatformString { pathPtr in
                #if canImport(Darwin)
                setxattr(pathPtr, probeName, ptr.baseAddress, ptr.count, 0, 0)
                #else
                setxattr(pathPtr, probeName, ptr.baseAddress, ptr.count, 0)
                #endif
            }
        }
        if result == 0 {
            _ = path.withPlatformString { pathPtr in
                #if canImport(Darwin)
                removexattr(pathPtr, probeName, 0)
                #else
                removexattr(pathPtr, probeName)
                #endif
            }
            return
        }
        let err = errno
        try #require(
            err == ENOTSUP || err == EOPNOTSUPP || err == ENOSYS,
            "Native setxattr probe failed with errno \(err)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Extended attributes are not supported on the workspace file system (errno \(err))",
            sourceLocation: sourceLocation
        )
        #elseif os(FreeBSD)
        let probeName = "sfs.capability-probe"
        var byte = 0x42 as UInt8
        let written = withUnsafeBytes(of: &byte) { ptr in
            path.withPlatformString { pathPtr in
                extattr_set_file(pathPtr, EXTATTR_NAMESPACE_USER, probeName, ptr.baseAddress, ptr.count)
            }
        }
        if written == 1 {
            _ = path.withPlatformString { pathPtr in
                extattr_delete_file(pathPtr, EXTATTR_NAMESPACE_USER, probeName)
            }
            return
        }
        let err = errno
        try #require(
            err == EOPNOTSUPP || err == ENOSYS,
            "Native extattr_set_file probe failed with errno \(err)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "Extended attributes are not supported on the workspace file system (errno \(err))",
            sourceLocation: sourceLocation
        )
        #elseif canImport(WinSDK)
        try requireWindowsExtendedAttributesAvailable(at: path, sourceLocation: sourceLocation)
        #else
        try Test.cancel(
            "Extended attributes are not supported on this platform",
            sourceLocation: sourceLocation
        )
        #endif
    }

    #if os(Linux) || os(Android)
    /// Cancels the test when `flag` cannot be set on the item at `path`: its file system has no
    /// inode flags or not this one, or the process may not set it (the immutable and append-only
    /// flags need CAP_LINUX_IMMUTABLE, which even root in a container usually lacks).
    ///
    /// The check sets the flag and restores the previous flags, which moves the item's ctime, so
    /// it goes before any snapshot of the item.
    static func requireInodeFlagSettable(
        _ flag: LinuxInodeFlags,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let descriptor = path.withPlatformString { open($0, O_RDONLY | O_CLOEXEC) }
        try #require(descriptor >= 0, "open failed with errno \(errno)", sourceLocation: sourceLocation)
        defer { close(descriptor) }
        var previousFlags = 0 as PlatformInteropTypes.PosixInodeFlags
        if ioctl(descriptor, FS_IOC_GETFLAGS, &previousFlags) == 0 {
            var probeFlags = LinuxInodeFlags(rawValue: previousFlags).union(flag).rawValue
            if ioctl(descriptor, FS_IOC_SETFLAGS, &probeFlags) == 0 {
                try #require(
                    ioctl(descriptor, FS_IOC_SETFLAGS, &previousFlags) == 0,
                    "Restoring the inode flags failed with errno \(errno)",
                    sourceLocation: sourceLocation
                )
                return
            }
        }
        // ENOTTY and EOPNOTSUPP: no inode flags or not this one; EPERM and EACCES: not permitted.
        try #require(
            errno == ENOTTY || errno == EOPNOTSUPP || errno == EPERM || errno == EACCES,
            "Setting the inode flag failed with errno \(errno)",
            sourceLocation: sourceLocation
        )
        try Test.cancel(
            "The inode flag cannot be set here (errno \(errno))",
            sourceLocation: sourceLocation
        )
    }


    /// Cancels the test when the procfs file at `path` is missing or unreadable, as when procfs is
    /// not mounted or its policy hides the file from the process.
    static func requireProcfsFileReadable(
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let descriptor = path.withPlatformString { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW) }
        if descriptor >= 0 {
            close(descriptor)
            return
        }
        try #require(
            errno == ENOENT || errno == EACCES,
            "open failed with errno \(errno)",
            sourceLocation: sourceLocation
        )
        try Test.cancel("\(path) is not readable here (errno \(errno))", sourceLocation: sourceLocation)
    }
    #endif

}
