import FileSystemCore
import SystemPackage
import PlatformCLib



#if canImport(WinSDK)
extension CopyItemHandler {

    /// Reads the extended attributes of the source item behind `handle` that are to be copied, returning an empty list
    /// when ``MetadataCopyOptions/extendedAttributes`` is not selected, the item has none, or the source file system
    /// has none. A failure to read them is reported, and the item is copied without them.
    mutating func readWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> WindowsRawExtendedAttributeList {
        if options.metadataCopyOptions.contains(.extendedAttributes) {
            do {
                return try handle.extendedAttributes()
            } catch {
                if error.kind != .unsupported {
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            }
        }
        return .init()
    }


    /// Writes the extended attributes of `srcMetadata`, skipped silently when the destination file system has none.
    mutating func writeWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle,
        srcMetadata: borrowing SrcMetadata
    ) throws(RecursiveCopyAbortError) {
        guard !srcMetadata.extendedAttributes.isEmpty else { return }
        do {
            try handle.setExtendedAttributes(srcMetadata.extendedAttributes)
        } catch {
            if error.kind != .unsupported {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
            }
        }
    }

}
#endif



#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)
extension CopyItemHandler {

    #if os(Linux) || os(Android)
    /// Whether `name` is in Linux's `user.` extended attribute namespace.
    private static func isLinuxUserAttributeName(_ name: RawSpan) -> Bool {
        guard name.byteCount >= 5 else { return false }
        return name.unsafeLoad(fromByteOffset: 0, as: UInt8.self) == UInt8(ascii: "u")
            && name.unsafeLoad(fromByteOffset: 1, as: UInt8.self) == UInt8(ascii: "s")
            && name.unsafeLoad(fromByteOffset: 2, as: UInt8.self) == UInt8(ascii: "e")
            && name.unsafeLoad(fromByteOffset: 3, as: UInt8.self) == UInt8(ascii: "r")
            && name.unsafeLoad(fromByteOffset: 4, as: UInt8.self) == UInt8(ascii: ".")
    }
    #endif


    #if canImport(Darwin)
    /// Whether `name` is `com.apple.ResourceFork`, which supports chunked `position`-based reads and writes.
    private static func isDarwinResourceForkName(_ name: RawSpan) -> Bool {
        let expected = XATTR_RESOURCEFORK_NAME.utf8
        guard name.byteCount == expected.count else { return false }
        var offset = 0
        for byte in expected {
            if name.unsafeLoad(fromByteOffset: offset, as: UInt8.self) != byte {
                return false
            }
            offset += 1
        }
        return true
    }
    #endif


    /// Temporarily adds `u+w` to a non-directory item owned by the effective user when setting an extended attribute
    /// fails with `.permissionDenied` (for example, a read-only `0444` temporary file). Returns the previous mode so
    /// the caller can restore it, or `nil` when the mode wasn't changed.
    private static func addTemporaryOwnerWriteIfNeeded(
        forHandle dstHandle: borrowing UnsafeSystemHandle
    ) -> FilePermissions? {
        guard let stat = try? dstHandle.fstat() else { return nil }
        // Directories already had u+rwx added in `addOwnerBits` (respecting setgid); only temp non-directories need this.
        guard FileKind(mode: stat.st_mode) != .directory else { return nil }
        guard stat.st_uid == geteuid() else { return nil }
        let originalMode = FilePermissions(rawValue: stat.st_mode & 0o7777)
        guard !originalMode.contains(.ownerWrite) else { return nil }
        do {
            try dstHandle.setPosixPermissions(originalMode.union(.ownerWrite))
            return originalMode
        } catch {
            return nil
        }
    }


    private static func setPosixExtendedAttribute(
        named name: RawSpan,
        value: RawSpan,
        forHandle dstHandle: borrowing UnsafeSystemHandle,
        modeToRestore: inout FilePermissions?
    ) throws(LowLevelError) {
        do throws(LowLevelError) {
            #if os(FreeBSD)
            try dstHandle.setExtendedAttribute(named: name, in: .user, value: value)
            #else
            try dstHandle.setExtendedAttribute(named: name, value: value)
            #endif
        } catch {
            if error.kind == .permissionDenied, modeToRestore == nil,
               let originalMode = addTemporaryOwnerWriteIfNeeded(forHandle: dstHandle)
            {
                modeToRestore = originalMode
                #if os(FreeBSD)
                try dstHandle.setExtendedAttribute(named: name, in: .user, value: value)
                #else
                try dstHandle.setExtendedAttribute(named: name, value: value)
                #endif
            } else {
                throw error
            }
        }
    }


    private static func copySinglePosixExtendedAttribute(
        named name: RawSpan,
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle,
        modeToRestore: inout FilePermissions?
    ) throws(LowLevelError) {

        #if os(FreeBSD)

        try srcHandle.withExtendedAttribute(named: name, in: .user) { value in
            Result { () throws(LowLevelError) in
                guard let value else { return }
                try setPosixExtendedAttribute(
                    named: name,
                    value: value,
                    forHandle: dstHandle,
                    modeToRestore: &modeToRestore
                )
            }
        }.get()

        #else

        try srcHandle.withExtendedAttribute(named: name) { value in
            Result { () throws(LowLevelError) in
                guard let value else { return }
                try setPosixExtendedAttribute(
                    named: name,
                    value: value,
                    forHandle: dstHandle,
                    modeToRestore: &modeToRestore
                )
            }
        }.get()

        #endif

    }


    #if canImport(Darwin)
    private static func setDarwinResourceForkChunk(
        _ chunk: UnsafeRawBufferPointer,
        at position: UInt32,
        forHandle dstHandle: borrowing UnsafeSystemHandle,
        modeToRestore: inout FilePermissions?
    ) throws(LowLevelError) {
        do throws(LowLevelError) {
            try dstHandle.setExtendedAttribute(named: XATTR_RESOURCEFORK_NAME, value: chunk, position: position)
        } catch {
            if error.kind == .permissionDenied, modeToRestore == nil,
               let originalMode = addTemporaryOwnerWriteIfNeeded(forHandle: dstHandle)
            {
                modeToRestore = originalMode
                try dstHandle.setExtendedAttribute(named: XATTR_RESOURCEFORK_NAME, value: chunk, position: position)
            } else {
                throw error
            }
        }
    }


    private mutating func copyDarwinResourceFork(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle,
        modeToRestore: inout FilePermissions?
    ) throws(LowLevelError) {

        let totalSize: Int
        do throws(LowLevelError) {
            totalSize = try srcHandle.extendedAttributeSize(for: XATTR_RESOURCEFORK_NAME)
        } catch {
            if error.kind == .extendedAttributeNotFound { return }
            throw error
        }

        guard totalSize > 0 else {
            try Self.setDarwinResourceForkChunk(
                UnsafeRawBufferPointer(start: nil, count: 0),
                at: 0,
                forHandle: dstHandle,
                modeToRestore: &modeToRestore
            )
            return
        }

        if fileContentCopyBuffer == nil {
            fileContentCopyBuffer = .init(count: 1024 * 1024)
        }

        var position = 0 as UInt32

        while true {

            let bytesRead: Int
            do throws(LowLevelError) {
                bytesRead = try fileContentCopyBuffer!.withUnsafeMutableBytes { ptr throws(LowLevelError) in
                    try srcHandle.readExtendedAttribute(
                        named: XATTR_RESOURCEFORK_NAME,
                        into: ptr,
                        position: position
                    )
                }
            } catch {
                if error.kind == .extendedAttributeNotFound { return }
                throw error
            }

            guard bytesRead > 0 else { break }

            try fileContentCopyBuffer!.withUnsafeBytes { ptr throws(LowLevelError) in
                try Self.setDarwinResourceForkChunk(
                    UnsafeRawBufferPointer(rebasing: ptr[0 ..< bytesRead]),
                    at: position,
                    forHandle: dstHandle,
                    modeToRestore: &modeToRestore
                )
            }

            let (nextPosition, overflow) = position.addingReportingOverflow(UInt32(bytesRead))
            if overflow { break }
            position = nextPosition

        }

    }
    #endif


    /// Copies the extended attributes of `srcHandle` onto `dstHandle` using merge semantics: attributes of the same
    /// name are overwritten and other attributes already on `dstHandle` are kept.
    ///
    /// On Linux and Android only the `user.` namespace is copied; on FreeBSD only the `.user` namespace is copied.
    /// Unsupported file systems on either side are skipped silently. At most one `copyExtendedAttributes` error is
    /// reported for the item while still attempting the remaining attributes unless the error strategy aborts.
    ///
    /// For a non-directory item owned by the effective user (for example, a read-only `0444` temporary file or a
    /// restricted Darwin temporary symlink), temporarily adds `u+w` on `.permissionDenied` and restores the previous
    /// mode before returning. Directories are never widened here because their owner bits were already handled by
    /// `addOwnerBits` (respecting setgid).
    mutating func copyPosixExtendedAttributes(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toHandle dstHandle: borrowing UnsafeSystemHandle,
        srcMetadata: borrowing SrcMetadata
    ) throws(RecursiveCopyAbortError) {

        guard srcMetadata.membersToWrite.contains(.extendedAttributes) else { return }

        let names: PosixRawExtendedAttributeNameList
        do {
            #if os(FreeBSD)
            names = try srcHandle.listExtendedAttributes(in: .user)
            #else
            names = try srcHandle.listExtendedAttributes()
            #endif
        } catch {
            if error.kind != .unsupported {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
            }
            return
        }

        guard !names.isEmpty else { return }

        var modeToRestore = nil as FilePermissions?
        defer {
            if let modeToRestore {
                try? dstHandle.setPosixPermissions(modeToRestore)
            }
        }

        var reportedError = false
        var iterator = names.makeIterator()

        while let name = iterator.next() {

            #if os(Linux) || os(Android)
            guard Self.isLinuxUserAttributeName(name) else { continue }
            #endif

            do {
                #if canImport(Darwin)
                if Self.isDarwinResourceForkName(name) {
                    try copyDarwinResourceFork(
                        fromHandle: srcHandle,
                        toHandle: dstHandle,
                        modeToRestore: &modeToRestore
                    )
                    continue
                }
                #endif
                try Self.copySinglePosixExtendedAttribute(
                    named: name,
                    fromHandle: srcHandle,
                    toHandle: dstHandle,
                    modeToRestore: &modeToRestore
                )
            } catch {
                if error.kind == .unsupported { return }
                if !reportedError {
                    reportedError = true
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            }

        }

    }


    #if os(Linux) || os(Android)
    private static func copySinglePosixExtendedAttribute(
        named name: RawSpan,
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toItemAt dstPath: FilePath,
        followDstSymlink: Bool
    ) throws(LowLevelError) {
        try srcHandle.withExtendedAttribute(named: name) { value in
            Result { () throws(LowLevelError) in
                guard let value else { return }
                try InternalFS.setExtendedAttribute(
                    forItemAt: dstPath,
                    name: name,
                    value: value,
                    followSymlink: followDstSymlink
                )
            }
        }.get()
    }


    /// Copies the `user.` extended attributes of `srcHandle` onto the item at `dstPath` using merge semantics.
    ///
    /// Used on Linux and Android when a destination directory cannot be reopened from its `O_PATH` handle for reading
    /// and its attributes must be written through `/proc/self/fd/<fd>`. Does not temporarily widen permissions: the
    /// target is a directory whose owner bits were already handled by `addOwnerBits` (respecting setgid).
    mutating func copyPosixExtendedAttributes(
        fromHandle srcHandle: borrowing UnsafeSystemHandle,
        toItemAt dstPath: FilePath,
        followDstSymlink: Bool,
        srcMetadata: borrowing SrcMetadata
    ) throws(RecursiveCopyAbortError) {

        guard srcMetadata.membersToWrite.contains(.extendedAttributes) else { return }

        let names: PosixRawExtendedAttributeNameList
        do {
            names = try srcHandle.listExtendedAttributes()
        } catch {
            if error.kind != .unsupported {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
            }
            return
        }

        guard !names.isEmpty else { return }

        var reportedError = false
        var iterator = names.makeIterator()

        while let name = iterator.next() {

            guard Self.isLinuxUserAttributeName(name) else { continue }

            do {
                try Self.copySinglePosixExtendedAttribute(
                    named: name,
                    fromHandle: srcHandle,
                    toItemAt: dstPath,
                    followDstSymlink: followDstSymlink
                )
            } catch {
                if error.kind == .unsupported { return }
                if !reportedError {
                    reportedError = true
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            }

        }

    }
    #endif


    #if os(Linux) || os(Android) || os(FreeBSD)
    private static func copySinglePosixExtendedAttribute(
        named name: RawSpan,
        fromItemAt srcPath: FilePath,
        toItemAt dstPath: FilePath
    ) throws(LowLevelError) {

        #if os(FreeBSD)

        try InternalFS.withExtendedAttribute(
            forItemAt: srcPath,
            name: name,
            namespace: .user,
            followSymlink: false
        ) { value in
            Result { () throws(LowLevelError) in
                guard let value else { return }
                try InternalFS.setExtendedAttribute(
                    forItemAt: dstPath,
                    name: name,
                    namespace: .user,
                    value: value,
                    followSymlink: false
                )
            }
        }.get()

        #else

        try InternalFS.withExtendedAttribute(
            forItemAt: srcPath,
            name: name,
            followSymlink: false
        ) { value in
            Result { () throws(LowLevelError) in
                guard let value else { return }
                try InternalFS.setExtendedAttribute(
                    forItemAt: dstPath,
                    name: name,
                    value: value,
                    followSymlink: false
                )
            }
        }.get()

        #endif

    }


    /// Copies the extended attributes of the item at `srcPath` onto the item at `dstPath` without following symlinks,
    /// using merge semantics.
    ///
    /// Used on platforms without `O_SYMLINK` handles when copying extended attributes by path (such as symbolic links
    /// on FreeBSD). Does not temporarily widen permissions: the target is a freshly created temporary symbolic link
    /// rather than a read-only regular file.
    mutating func copyPosixExtendedAttributes(
        fromItemAt srcPath: FilePath,
        toItemAt dstPath: FilePath,
        srcMetadata: borrowing SrcMetadata
    ) throws(RecursiveCopyAbortError) {

        guard srcMetadata.membersToWrite.contains(.extendedAttributes) else { return }

        let names: PosixRawExtendedAttributeNameList
        do {
            #if os(FreeBSD)
            names = try InternalFS.listExtendedAttributes(forItemAt: srcPath, namespace: .user, followSymlink: false)
            #else
            names = try InternalFS.listExtendedAttributes(forItemAt: srcPath, followSymlink: false)
            #endif
        } catch {
            if error.kind != .unsupported {
                try errorCollector.handleError(error, operation: .copyExtendedAttributes)
            }
            return
        }

        guard !names.isEmpty else { return }

        var reportedError = false
        var iterator = names.makeIterator()

        while let name = iterator.next() {
            #if os(Linux) || os(Android)
            guard Self.isLinuxUserAttributeName(name) else { continue }
            #endif

            do {
                try Self.copySinglePosixExtendedAttribute(
                    named: name,
                    fromItemAt: srcPath,
                    toItemAt: dstPath
                )
            } catch {
                if error.kind == .unsupported { return }
                if !reportedError {
                    reportedError = true
                    try errorCollector.handleError(error, operation: .copyExtendedAttributes)
                }
            }
        }

    }
    #endif

}
#endif
