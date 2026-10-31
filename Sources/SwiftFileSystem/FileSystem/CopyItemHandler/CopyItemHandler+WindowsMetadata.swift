#if canImport(WinSDK)

import FileSystemCore
import SystemPackage
import PlatformCLib



extension CopyItemHandler {

    func hasExplicitAces(in acl: WindowsRawAcl.View) -> Bool {
        return acl.first(where: { $0.flags.contains(.inherited) == false }) != nil
    }


    func hasExplicitAces(in sd: WindowsSecurityDescriptorView) -> Bool {
        guard let dacl = sd.dacl else { return false }
        return hasExplicitAces(in: dacl)
    }


    func daclHasExplicitAcesOrIsEmpty(_ sd: WindowsSecurityDescriptorView) -> Bool {
        guard let dacl = sd.dacl else { return false }
        return dacl.aceCount == 0 || hasExplicitAces(in: dacl)
    }


    func effectiveAccessMaskForCurrentProcess(whenAccessing securityDescriptor: borrowing WindowsAbsoluteSecurityDescriptor) throws(LowLevelError) -> WindowsAccessMask {
        return try InternalPlatformAPI.effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }

    func effectiveAccessMaskForCurrentProcess(whenAccessing securityDescriptor: borrowing WindowsSelfRelativeSecurityDescriptor) throws(LowLevelError) -> WindowsAccessMask {
        return try InternalPlatformAPI.effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }


    @discardableResult
    fileprivate func addExplicitAces(from srcAcl: WindowsRawAcl.View, toDefaultAcl dstAclState: inout WindowsRawAclState) -> Bool {

        guard srcAcl.aceCount > 0 else { return false }

        var newAclState = WindowsRawAclState.absent

        srcAcl.forEach { ace in
            guard !ace.flags.contains(.inherited) else { return }
            newAclState.appendAce(ace)
        }

        if let dstAcl = dstAclState.value {
            newAclState.appendAceList(from: dstAcl, range: 0...)
        }

        if !newAclState.isAbsent {
            dstAclState = newAclState
            return true
        }

        return false

    }


    func createPrivateObjectSecurity(
        withDescriptor sd: WindowsSecurityDescriptorView?,
        inDirWithSD parentDirSD: WindowsSecurityDescriptorView,
        isDir: Bool,
        flags: ULONG = ULONG(SEF_AVOID_PRIVILEGE_CHECK) | ULONG(SEF_AVOID_OWNER_CHECK)
    ) throws(LowLevelError) -> WindowsSelfRelativeSecurityDescriptor {

        let currentProcessToken = try WindowsProcessToken.current()

        var genericMapping = GENERIC_MAPPING()
        genericMapping.GenericRead = DWORD(FILE_GENERIC_READ)
        genericMapping.GenericWrite = DWORD(FILE_GENERIC_WRITE)
        genericMapping.GenericExecute = DWORD(FILE_GENERIC_EXECUTE)
        genericMapping.GenericAll = DWORD(FILE_ALL_ACCESS)

        var flags = flags
        if parentDirSD.control.contains(.daclAutoInherited) {
            flags |= ULONG(SEF_DACL_AUTO_INHERIT)
        }

        var defaultSD = nil as PSECURITY_DESCRIPTOR?

        try execThrowingCFunction {
            CreatePrivateObjectSecurityEx(
                parentDirSD.psd.unsafelyCastedMutableRawPtr,
                sd?.psd.unsafelyCastedMutableRawPtr,
                &defaultSD,
                nil,
                isDir,
                flags,
                currentProcessToken.handle.unsafeResourcePtr,
                &genericMapping
            )
        }

        guard let defaultSD else { try LowLevelError.assertError() }

        return .init(
            unsafeOwningSdPtr: defaultSD, 
            allocator: .custom { ptr in
                // DestroyPrivateObjectSecurity requires a pointer to pointer.
                var tmpPtr = ptr as PSECURITY_DESCRIPTOR?
                DestroyPrivateObjectSecurity(&tmpPtr)
            }
        )

    }


    @discardableResult
    func mergedSecurityDescriptor(
        _ srcSD: WindowsSecurityDescriptorView, 
        intoDefaultSD dstSD: inout WindowsAbsoluteSecurityDescriptor
    ) -> Bool {
        if let dacl = srcSD.dacl {
            return addExplicitAces(from: dacl, toDefaultAcl: &dstSD.dacl)
        }
        return false
    }


    func getCreationSecurityDescriptor(
        withDescriptor sd: WindowsSecurityDescriptorView?,
        inheritingFrom dirSD: WindowsSecurityDescriptorView,
        isDir: Bool
    ) throws(LowLevelError) -> WindowsAbsoluteSecurityDescriptor {
        var result = try createPrivateObjectSecurity(withDescriptor: nil, inDirWithSD: dirSD, isDir: isDir).makeAbsolute()
        if let sd, let dacl = sd.dacl, dacl.aceCount == 0 || hasExplicitAces(in: sd) {
            if let dirDacl = dirSD.dacl {
                let firstInheritableAce = dirDacl.first { ace in
                    (!isDir && ace.flags.contains(.objectInherit)) 
                    || (isDir && ace.flags.contains(.containerInherit))
                    || (isDir && ace.flags.contains(.objectInherit) && !ace.flags.contains(.noPropagateInherit))
                }
                if firstInheritableAce == nil {
                    result.dacl = .acl(.emptyAcl)
                }
            } else {
                result.dacl = .acl(.emptyAcl)
            }
        }
        if let sd {
            mergedSecurityDescriptor(sd, intoDefaultSD: &result)
        }
        return result
    }

}



extension CopyItemHandler {

    func makeWindowsOwnerRightSecurityDescriptor() -> WindowsAbsoluteSecurityDescriptor {
        let dacl = WindowsRawAcl(entries: [
            .init(
                permission: .genericAll, 
                inheritance: .noInheritance, 
                trustee: try! .init(sid: .createWellKnownSid(type: WinCreatorOwnerRightsSid), type: .unknown)
            )
        ])
        return .init(control: .daclProtected, dacl: .acl(dacl))
    }


    func setSecurityDescriptor(
        forHandle handle: borrowing UnsafeSystemHandle, 
        with sdView: WindowsSecurityDescriptorView
    ) throws(LowLevelError) {
        var tmpSD = sdView.tempAbsoluteView
        if tmpSD.control.contains(.daclAutoInherited) {
            tmpSD.control.insert(.daclAutoInheritReq)
        }
        let securityInformation = tmpSD.control.contains(.daclProtected)
            ? [.dacl, .init(rawValue: DWORD(PROTECTED_DACL_SECURITY_INFORMATION))]
            : .dacl
            as FileOperationOptions.WindowsSecurityInfoMembers
        try tmpSD.withSdView { view throws(LowLevelError) in
            try handle.setKernelObjectSecurity(securityInformation, descriptor: view)
        }
    }


    func setSecurityDescriptor(
        forItemAt path: FilePath,
        with sdView: WindowsSecurityDescriptorView
    ) throws(LowLevelError) {
        var tmpSD = sdView.tempAbsoluteView
        if tmpSD.control.contains(.daclAutoInherited) {
            tmpSD.control.insert(.daclAutoInheritReq)
        }
        let securityInformation = tmpSD.control.contains(.daclProtected)
            ? [.dacl, .init(rawValue: DWORD(PROTECTED_DACL_SECURITY_INFORMATION))]
            : .dacl
            as FileOperationOptions.WindowsSecurityInfoMembers
        try tmpSD.withSdView { view throws(LowLevelError) in
            try InternalFS.setFileSecurity(forItemAt: path, setting: securityInformation, descriptor: view, followSymlink: false)
        }
    }

}



/// Every extended attribute of a file, kept opaque: the `FILE_FULL_EA_INFORMATION` chain `NtQueryEaFile` returns,
/// which `NtSetEaFile` accepts unchanged.
struct OpaqueExtendedAttributeList: ~Copyable {
    /// The chain, `ULONG`-aligned as `NtSetEaFile` requires.
    let buffer: UnsafeOwnedMutableRawAutoPointer
    /// The length of the chain in bytes, never 0.
    let byteCount: Int
}



extension CopyItemHandler {

    /// Reads every extended attribute of the file behind `handle`, or `nil` when it has none. The handle needs
    /// `FILE_READ_EA`.
    ///
    /// A file system without extended attributes fails with kind `.unsupported`.
    func getWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(LowLevelError) -> OpaqueExtendedAttributeList? {

        var lastError = LowLevelError.unknown
        var lastSize = 0 as ULONG

        // The attributes may grow between the size query and the read, which then fails for lack of room, and a
        // file system may report a size smaller than the chain needs. Each further round queries the size again
        // and at least doubles the buffer, up to well beyond the NTFS maximum of about 114 KiB.
        for _ in 0 ..< 4 {

            var reportedSize = 0 as ULONG
            do {
                try execThrowingCFunction {
                    GetFileExtendedAttributesSize(handle.unsafeRawHandle, &reportedSize)
                }
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_EAS_NOT_SUPPORTED))
                || error.systemCode == .invalidFunction {
                // File systems without extended attributes report STATUS_EAS_NOT_SUPPORTED, or reject the request
                // altogether with STATUS_INVALID_DEVICE_REQUEST.
                throw error.overridingKind(.unsupported)
            }
            guard reportedSize > 0 else { return nil }
            let size = max(reportedSize, min(lastSize * 2, 1 << 20))
            lastSize = size

            let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(
                byteCount: Int(size),
                alignment: MemoryLayout<ULONG>.alignment
            )
            var bytesReturned = 0 as ULONG

            do {
                try execThrowingCFunction {
                    QueryFileExtendedAttributes(handle.unsafeRawHandle, buffer.unsafeRawPtr, size, &bytesReturned)
                }
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_MORE_DATA))
                || error.systemCode == .insufficientBuffer
                || error.systemCode == SystemErrorCode(rawValue: .init(ERROR_BAD_LENGTH)) {
                lastError = error
                continue
            } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_EAS_NOT_SUPPORTED))
                || error.systemCode == .invalidFunction {
                throw error.overridingKind(.unsupported)
            }

            guard bytesReturned > 0 else { return nil }
            return .init(buffer: buffer, byteCount: Int(bytesReturned))

        }

        throw lastError

    }


    /// Writes the extended attributes in `list` to the file behind `handle`. Each one replaces the attribute of
    /// the same name; the others are kept. The handle needs `FILE_WRITE_EA`.
    ///
    /// Names starting with `$Kernel.` belong to kernel mode and are skipped silently. A file system without
    /// extended attributes fails with kind `.unsupported`.
    func setWindowsExtendedAttributes(
        forHandle handle: borrowing UnsafeSystemHandle,
        with list: borrowing OpaqueExtendedAttributeList
    ) throws(LowLevelError) {
        do {
            try execThrowingCFunction {
                SetFileExtendedAttributes(handle.unsafeRawHandle, list.buffer.unsafeRawPtr, ULONG(list.byteCount))
            }
        } catch where error.systemCode == SystemErrorCode(rawValue: .init(ERROR_EAS_NOT_SUPPORTED))
            || error.systemCode == .invalidFunction {
            throw error.overridingKind(.unsupported)
        }
    }

}

#endif
