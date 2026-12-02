#if canImport(WinSDK)

import FileSystemCore
import SystemPackage
import PlatformCLib



// The owner, group and DACL the copy gives its items on Windows.
//
// They are written together, through the handle the item keeps open until its commit, at the point where the DACL
// alone was written before: a successful write of the owner turns every OWNER RIGHTS entry of the DACL inherit-only
// (even when the owner does not change), unless the same write brings the DACL along. So the owner is only written
// together with a DACL whenever the DACL has such entries: the final one when the DACL rules give the item one, its
// current one otherwise. When the DACL cannot be written, neither is the owner, and those entries keep their effect.
//
// Only the members that differ from the current ones are written, all in one call, which either takes as a whole or
// changes nothing. A failure is retried without the owner (group and final DACL together), then with the group and
// the final DACL apart, so that an owner the process may not assign costs neither the group nor the DACL. Writing the
// owner and group takes `WRITE_OWNER`, which the creation handle of a temp file or a new directory asks for: the
// creation grants it whatever DACL the item gets, except under an inheritable OWNER RIGHTS entry withholding it, which
// takes it away silently. Where the volume refuses it outright (a mounted VHD, to a non-administrator), the creation
// is retried without it. The copy enables no privilege.
//
// The owner and group are left alone on a volume without security descriptors (FAT), either side, and on an existing
// directory the copy merges into, which keeps its whole security descriptor as it keeps its DACL.

extension CopyItemHandler {

    enum WindowsItemFinalPermissions: ~Copyable {

        case finalized(WindowsRawSecurityDescriptor?)
        case inheritanceFinalized(WindowsRawSecurityDescriptor?)
        case none
        case some(WindowsRawSecurityDescriptor)
        case recovery(WindowsRawSecurityDescriptor)
        case recoveryWithInheritanceFinalized(WindowsRawSecurityDescriptor)

        var isInheritanceFinalized: Bool {
            switch self {
                case .finalized: return true
                case .inheritanceFinalized: return true
                case .recoveryWithInheritanceFinalized: return true
                default: return false
            }
        }

        var hasNonFinalizedPermissions: Bool {
            self.nonFinalizedPermissions != nil
        }

        var isRecovery: Bool {
            switch self {
                case .recovery: return true
                case .recoveryWithInheritanceFinalized: return true
                default: return false
            }
        }

        var finalPermissions: WindowsRawSecurityDescriptor.View? {
            @_lifetime(borrow self)
            get {
                switch self {
                    case .finalized(.some(let permissions)): return _overrideLifetime(permissions.view, borrowing: self)
                    case .finalized(.none): return nil
                    case .inheritanceFinalized(.some(let permissions)): return _overrideLifetime(permissions.view, borrowing: self)
                    case .inheritanceFinalized(.none): return nil
                    case .recovery(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .recoveryWithInheritanceFinalized(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .some(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .none: return nil
                }
            }
        }

        /// The DACL still to be written to the item, `nil` when it has its final one: the final DACL of the copy, or the
        /// one an existing directory had before the copy widened it.
        var nonFinalizedPermissions: WindowsRawSecurityDescriptor.View? {
            @_lifetime(borrow self)
            get {
                switch self {
                    case .some(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .inheritanceFinalized(.some(let permissions)): return _overrideLifetime(permissions.view, borrowing: self)
                    case .recovery(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    case .recoveryWithInheritanceFinalized(let permissions): return _overrideLifetime(permissions.view, borrowing: self)
                    default: return nil
                }
            }
        }

        init(_ permissions: consuming WindowsRawSecurityDescriptor?, isFinalized: Bool = false, isInheritanceFinalized: Bool = false, isRecovery: Bool = false) {
            switch consume permissions {
                case .some(let permissions) where isFinalized: self = .finalized(permissions)
                case .some(let permissions) where isRecovery && isInheritanceFinalized: self = .recoveryWithInheritanceFinalized(permissions)
                case .some(let permissions) where isRecovery: self = .recovery(permissions)
                case .some(let permissions) where isInheritanceFinalized: self = .inheritanceFinalized(permissions)
                case .some(let permissions): self = .some(permissions)
                case .none where isFinalized: self = .finalized(nil)
                case .none where isInheritanceFinalized: self = .inheritanceFinalized(nil)
                case .none: self = .none
            }
        }

    }

    /// The owner and group of a source item, read along with its DACL. A member missing from its security descriptor is
    /// `nil`: it is reported when the source is read, and is not written.
    struct WindowsOwnership {
        let owner: WindowsSid?
        let group: WindowsSid?
        var isComplete: Bool { owner != nil && group != nil }
        var isNotEmpty: Bool { owner != nil || group != nil }
        init(owner: WindowsSid? = nil, group: WindowsSid? = nil) {
            self.owner = owner
            self.group = group
        }
    }


    /// What the read of the security descriptor of a source item gives the copy: the descriptor for the DACL rules, and
    /// the owner and group to write.
    struct WindowsSecurityResult: ~Copyable {
        let sd: WindowsRawSecurityDescriptor?
        let ownership: WindowsOwnership
        init(sd: consuming WindowsRawSecurityDescriptor? = nil, ownership: WindowsOwnership = .init()) {
            self.sd = sd
            self.ownership = ownership
        }
    }


    /// Reads what the copy needs from the security descriptor of a source item in one read: the
    /// DACL with ``FileOperationOptions/MetadataCopyOptions/permissions``, the owner and group with
    /// ``FileOperationOptions/MetadataCopyOptions/ownership``. Returns the descriptor read, `nil` when nothing is to be
    /// read or the read fails, and the owner and group of the source to write, neither when they are not to be copied,
    /// cannot be read, or the volume of the source stores none.
    ///
    /// A failed read is reported once for each of the two options it serves, with the same error. A source on a volume
    /// without security descriptors has no owner and group to read or report: what such a volume gives (Everyone for
    /// both) is not the identity of the item. A member missing from the descriptor is reported as `.unsupported`, once,
    /// and the other one is still written.
    mutating func readWindowsSrcSecurityForCopy(
        forHandle handle: borrowing UnsafeSystemHandle
    ) throws(RecursiveCopyAbortError) -> WindowsSecurityResult {

        let permissionCopyRequired = options.metadataCopyOptions.contains(.permissions)
        let ownershipCopyRequired = options.metadataCopyOptions.contains(.ownership) && windowsSrcVolumeStoresAcls()

        var flags = [] as FileOperationOptions.WindowsSecurityInfoFlags
        if permissionCopyRequired { flags.insert(.dacl) }
        if ownershipCopyRequired { flags.insert([.owner, .group]) }
        guard !flags.isEmpty else { return .init() }

        let sd: WindowsRawSecurityDescriptor
        do {
            if options.windowsPreserveExactDacl {
                sd = try handle.kernelObjectSecurity(flags)
            } else {
                sd = try handle.securityInfo(flags)
            }
        } catch {
            // One read for both options, so each one reports it
            if permissionCopyRequired {
                try errorCollector.handleError(error, operation: .copyPermissions)
            }
            if ownershipCopyRequired {
                try errorCollector.handleError(error, operation: .copyOwnership)
            }
            return .init()
        }

        if ownershipCopyRequired {
            // Copies of the SIDs, the descriptor itself goes on to the DACL rules
            let srcOwnership = WindowsOwnership(owner: sd.owner, group: sd.group)
            // Reported here once, and the member that is there still gets written
            if srcOwnership.owner == nil || srcOwnership.group == nil {
                try errorCollector.handleError(.init(kind: .unsupported), operation: .copyOwnership)
            }
            return .init(sd: sd, ownership: srcOwnership)
        }

        return .init(sd: sd)

    }


    /// Whether the volume behind `handle` stores security descriptors (`FILE_PERSISTENT_ACLS`). FAT32 and exFAT do not:
    /// they give every item Everyone as its owner and group and no DACL, and take any write without effect. When it
    /// cannot be told, the volume is assumed to store them, and the writes and reads back tell.
    static func windowsVolumeStoresAcls(forHandle handle: borrowing UnsafeSystemHandle) -> Bool {
        var fileSystemFlags = 0 as DWORD
        guard GetVolumeInformationByHandleW(handle.unsafeRawHandle, nil, 0, nil, nil, &fileSystemFlags, nil, 0) else {
            return true
        }
        return fileSystemFlags & DWORD(FILE_PERSISTENT_ACLS) != 0
    }

}



// MARK: - Write Owner, group and DACL

extension CopyItemHandler {

    /// Writes the owner, group and DACL of the item behind `handle`, then reports what does not take: the owner and
    /// group of `srcMetadata`, and the DACL `finalPermissions` still holds.
    ///
    /// Once the DACL has been tried through the handle, it is not written again, whether it took or not and whether a
    /// report aborts the copy: the handle is the one the item was created with, or the one an existing directory was
    /// opened or widened with.
    ///
    /// The owner and group are not written when they are not to be copied or not known, on an existing directory, and on
    /// a volume without security descriptors. Otherwise:
    ///
    /// 1. The current owner, group and DACL are read through the handle, in one read. Only the owner and group that
    ///    differ from the source are written: writing the same owner again still flips the OWNER RIGHTS entries.
    /// 2. The DACL written along is the final one when there is one, the current one when the owner is written and the
    ///    DACL has OWNER RIGHTS entries, and none otherwise.
    /// 3. Everything is written at once. When that fails, the owner is left out, and with it the current DACL, which
    ///    only goes along to protect those entries from the owner; the group and the final DACL are written together.
    ///    When that fails too, or when the first write had no owner, they are written apart. A failure does not tell
    ///    which member is refused, so the error code is not looked at.
    /// 4. When the owner and group that were to be written are, they are read back, whatever happened to the final
    ///    DACL. An owner or group that is not the source's, or OWNER RIGHTS entries read back unlike those written along
    ///    with the owner, are reported as `.permissionDenied`.
    ///
    /// At most one failure is reported with ``RecursiveCopyResult/ItemOperation/copyOwnership``: that of the owner when
    /// it does not take, then that of the group, then that of the read back. None when the read of the source already
    /// reported a missing member. The DACL reports as it does without the owner and group.
    mutating func writeOwnershipAndPermissions(
        forHandle handle: borrowing UnsafeSystemHandle,
        srcMetadata: borrowing SrcMetadata,
        finalPermissions: borrowing WindowsItemFinalPermissions,
        isExistingDir: Bool = false
    ) throws(RecursiveCopyAbortError) {

        let srcOwnership = srcMetadata.ownership

        // An existing directory keeps its own security descriptor, and a volume without any takes nothing
        guard 
            srcOwnership.isNotEmpty,
            !isExistingDir,
            Self.windowsVolumeStoresAcls(forHandle: handle)
        else {
            try writeWindowsNonFinalizedPermissions(forHandle: handle, finalPermissions)
            return
        }

        // Owner, group and DACL in one read, through the handle: the DACL is what a new owner would flip, and only the
        // members that differ get written
        let currentSD: WindowsRawSecurityDescriptor
        do {
            currentSD = try handle.kernelObjectSecurity([.owner, .group, .dacl])
        } catch {
            try writeWindowsNonFinalizedPermissions(forHandle: handle, finalPermissions)
            if srcOwnership.isComplete {
                try errorCollector.handleError(error, operation: .copyOwnership)
            }
            return
        }

        // Even the same owner flips the OWNER RIGHTS entries, so only what differs
        let ownerToWrite = Self.windowsSid(srcOwnership.owner, ifDifferentFrom: currentSD.view.owner)
        let groupToWrite = Self.windowsSid(srcOwnership.group, ifDifferentFrom: currentSD.view.group)

        guard ownerToWrite != nil || groupToWrite != nil else {
            try writeWindowsNonFinalizedPermissions(forHandle: handle, finalPermissions)
            return
        }

        let (ownershipFailure, permissionsFailure) = Self.writeOwnershipAndPermissionsRetryingApart(
            forHandle: handle, 
            owner: ownerToWrite, group: groupToWrite,
            finalPermissions: finalPermissions, 
            currentSD: currentSD
        )

        // Read back once the owner and group to write are written. The owner only takes in the first write, so when it
        // did, the DACL written along with it did too
        var readBackFailure: LowLevelError? = nil
        if ownershipFailure == nil {
            do throws(LowLevelError) {
                let readBack = try handle.kernelObjectSecurity([.owner, .group, .dacl])
                let readBackView = readBack.view
                var readsBackAsWritten = Self.windowsSid(ownerToWrite, readsBackAs: readBackView.owner)
                    && Self.windowsSid(groupToWrite, readsBackAs: readBackView.group)
                if ownerToWrite != nil, let nonFinalizedPermissions = finalPermissions.nonFinalizedPermissions {
                    readsBackAsWritten = readsBackAsWritten && Self.ownerRightsEntriesMatch(sd: nonFinalizedPermissions, readBack: readBackView)
                } else if ownerToWrite != nil {
                    let currentSDView = currentSD.view
                    readsBackAsWritten = readsBackAsWritten && Self.ownerRightsEntriesMatch(sd: currentSDView, readBack: readBackView)
                }
                if !readsBackAsWritten {
                    readBackFailure = .init(kind: .permissionDenied)
                }
            } catch {
                readBackFailure = error
            }
        }

        // Report last: the owner first, then the group, then the read back, one of them at most
        if srcOwnership.isComplete, let failure = ownershipFailure ?? readBackFailure {
            try errorCollector.handleError(failure, operation: .copyOwnership)
        }
        if let permissionsFailure, !finalPermissions.isRecovery {
            try errorCollector.handleError(permissionsFailure, operation: .copyPermissions)
        }

    }


    /// Writes `owner` and `group` (`nil` when they need no writing) with the DACL that goes along, retrying the members
    /// apart as step 3 of ``writeOwnershipAndPermissions(forHandle:srcMetadata:finalPermissions:isExistingDir:)``
    /// describes: the owner is then left out, not retried alone. Returns the failure of the owner (that of the first
    /// write) or else of the group (that of the last write with it), and that of the final DACL (that of the last write
    /// with it).
    fileprivate static func writeOwnershipAndPermissionsRetryingApart(
        forHandle handle: borrowing UnsafeSystemHandle,
        owner: WindowsSid?,
        group: WindowsSid?,
        finalPermissions: borrowing WindowsItemFinalPermissions,
        currentSD: borrowing WindowsRawSecurityDescriptor
    ) -> (ownershipError: LowLevelError?, permissionsError: LowLevelError?) {

        var permissionsError: LowLevelError? = nil
        var ownershipError: LowLevelError? = nil

        var lastError: LowLevelError? = nil

        do {
            if let nonFinalizedPermissions = finalPermissions.nonFinalizedPermissions {
                try setSecurity(forHandle: handle, owner: owner, group: group, daclOf: nonFinalizedPermissions)
            } else if owner != nil, Self.hasOwnerRightsEntries(inDaclOf: currentSD.view) {
                try setSecurity(forHandle: handle, owner: owner, group: group, daclOf: currentSD.view)
            } else {
                try setSecurity(forHandle: handle, owner: owner, group: group, daclOf: nil)
            }
            return (nil, nil)
        } catch {
            lastError = error
        }

        if owner != nil {
            // try again without the owner
            ownershipError = lastError
            if group != nil || finalPermissions.hasNonFinalizedPermissions {
                do {
                    try setSecurity(forHandle: handle, owner: nil, group: group, daclOf: finalPermissions.nonFinalizedPermissions)
                    return (ownershipError, nil)
                } catch {
                    lastError = error
                }
            } else {
                return (ownershipError, nil)
            }
        }

        if group != nil, finalPermissions.hasNonFinalizedPermissions {
            // Group and DACL apart. Only when both are left: with one of them, the last write was that one alone already
            do throws(LowLevelError) {
                try setSecurity(forHandle: handle, owner: nil, group: group, daclOf: nil)
            } catch {
                ownershipError = ownershipError ?? error
            }
            do throws(LowLevelError) {
                try setSecurity(forHandle: handle, owner: nil, group: nil, daclOf: finalPermissions.nonFinalizedPermissions)
            } catch {
                permissionsError = error
            }
        } else {
            if group != nil, ownershipError == nil {
                ownershipError = lastError
            }
            if finalPermissions.hasNonFinalizedPermissions {
                permissionsError = lastError
            }
        }

        return (ownershipError, permissionsError)

    }


    /// Writes the DACL `finalPermissions` still holds through `handle`, as it is written without the owner and group: a
    /// failure is reported unless the DACL only restores the item.
    fileprivate mutating func writeWindowsNonFinalizedPermissions(
        forHandle handle: borrowing UnsafeSystemHandle,
        _ finalPermissions: borrowing WindowsItemFinalPermissions
    ) throws(RecursiveCopyAbortError) {
        guard let permissions = finalPermissions.nonFinalizedPermissions else {
            return
        }
        do {
            try Self.setDacl(forHandle: handle, with: permissions)
        } catch {
            if !finalPermissions.isRecovery {
                try errorCollector.handleError(error, operation: .copyPermissions)
            }
        }
    }


    /// Writes through `handle`, ignoring errors, the DACL `finalPermissions` still holds: the one a directory of the copy
    /// is still to get, or the one an existing directory had before the copy widened it. Only for a directory whose DACL
    /// its commit does not try: a skipped existing directory, and one an abort or a cancellation leaves before its
    /// commit writes the DACL.
    static func writeWindowsNonFinalizedPermissionsNoReport(
        forHandle handle: borrowing UnsafeSystemHandle, 
        finalPermissions: borrowing WindowsItemFinalPermissions
    ) {
        guard let permissions = finalPermissions.nonFinalizedPermissions else { return }
        try? Self.setDacl(forHandle: handle, with: permissions)
    }


    /// Writes `owner`, `group` and the DACL of `sd` through `handle` in one call, leaving out the `nil` members. The
    /// owner and group `sd` may have are not written. A DACL marked auto-inherited is written with
    /// `SE_DACL_AUTO_INHERIT_REQ`, as without the owner and group.
    fileprivate static func setSecurity(
        forHandle handle: borrowing UnsafeSystemHandle,
        owner: WindowsSid?,
        group: WindowsSid?,
        daclOf sd: WindowsRawSecurityDescriptor.View?
    ) throws(LowLevelError) {
        var flags = [] as FileOperationOptions.WindowsSecurityInfoFlags
        if owner != nil { flags.insert(.owner) }
        if group != nil { flags.insert(.group) }
        var descriptor = WindowsRawSecurityDescriptor(owner: owner, group: group)
        if let sd {
            flags.insert(.dacl)
            descriptor.control = sd.control
            if descriptor.control.contains(.daclAutoInherited) {
                descriptor.control.insert(.daclAutoInheritReq)
            }
            descriptor.dacl = sd.dacl.detach()
        }
        try handle.setKernelObjectSecurity(flags, descriptor: descriptor.view)
    }


    /// `sid`, unless it is `current`: `nil` when there is nothing to write. A missing current one differs from any.
    fileprivate static func windowsSid(_ sid: WindowsSid?, ifDifferentFrom current: WindowsSid.View?) -> WindowsSid? {
        guard let sid else { return nil }
        guard let current else { return sid }
        return sid.view == current ? nil : sid
    }


    /// Whether `readBack` is the `written` SID, or nothing was written.
    fileprivate static func windowsSid(_ written: WindowsSid?, readsBackAs readBack: WindowsSid.View?) -> Bool {
        guard let written else { return true }
        guard let readBack else { return false }
        return written.view == readBack
    }

}



// MARK: - OWNER RIGHTS entries helpers

extension CopyItemHandler {

    /// The OWNER RIGHTS (`S-1-3-4`) entries of the DACL of `sd`, in order, each one as its bytes.
    ///
    /// Any type of entry counts, whatever its inheritance flags: allow and deny, object, callback and callback object
    /// ones, a compound one with OWNER RIGHTS as either SID. So does an entry of a type whose layout this does not know,
    /// and a compound one whose client SID cannot be read: in doubt, the DACL goes along with the owner, which only
    /// costs a write. The SIDs of the other types are read as they are, the ACL having passed `IsValidAcl`.
    fileprivate static func ownerRightsEntries(inDaclOf sd: WindowsRawSecurityDescriptor.View) -> [[UInt8]] {
        guard let dacl = sd.dacl.value else { return [] }
        return dacl.compactMap { ace in
            isOwnerRightsEntry(ace) ? Array(UnsafeRawBufferPointer(start: ace.pace.unsafeRawPtr, count: ace.size)) : nil
        }
    }


    fileprivate static func hasOwnerRightsEntries(inDaclOf sd: WindowsRawSecurityDescriptor.View) -> Bool {
        guard let dacl = sd.dacl.value else { return false }
        return dacl.first(where: { isOwnerRightsEntry($0) }) != nil
    }


    /// Whether `ace` grants or denies OWNER RIGHTS, or is of a type whose SID this cannot read.
    fileprivate static func isOwnerRightsEntry(_ ace: WindowsRawAceView) -> Bool {
        switch ace.type {
            case .accessAllowed, .accessDenied, .accessAllowedObject, .accessDeniedObject,
                 .accessAllowedCallBack, .accessDeniedCallBack, .accessAllowedCallBackObject, .accessDeniedCallBackObject:
                return isOwnerRightsSid(ace.permission.sid)
            case .accessAllowedCompound:
                return isOwnerRightsSid(ace.permission.sid) || compoundAceClientSidIsOwnerRights(ace)
            default:
                return true
        }
    }


    /// Whether the client SID of the compound ACE `ace`, after its server SID, is OWNER RIGHTS. One that cannot be read
    /// within the ACE counts as such.
    fileprivate static func compoundAceClientSidIsOwnerRights(_ ace: WindowsRawAceView) -> Bool {
        // COMPOUND_ACCESS_ALLOWED_ACE (ntifs.h): the mask, two USHORTs, the server SID, then the client SID
        let serverSidOffset = MemoryLayout<ACE_HEADER>.size + MemoryLayout<ACCESS_MASK>.size + 2 * MemoryLayout<USHORT>.size
        let serverSidLength = ace.permission.sid.withUnsafePSid { psid in Int(GetLengthSid(psid)) }
        let clientSidOffset = serverSidOffset + serverSidLength
        guard clientSidOffset + Int(GetSidLengthRequired(0)) <= ace.size else { return true }
        let clientSid = ace.pace.unsafelyCastedMutableRawPtr + clientSidOffset
        guard IsValidSid(clientSid), clientSidOffset + Int(GetLengthSid(clientSid)) <= ace.size else { return true }
        return IsWellKnownSid(clientSid, WinCreatorOwnerRightsSid)
    }


    fileprivate static func isOwnerRightsSid(_ sid: WindowsSid.View) -> Bool {
        sid.withUnsafePSid { psid in IsWellKnownSid(psid, WinCreatorOwnerRightsSid) }
    }


    fileprivate static func ownerRightsEntriesMatch(
        sd: WindowsRawSecurityDescriptor.View,
        readBack: WindowsRawSecurityDescriptor.View
    ) -> Bool {
        let originalEntries = Self.ownerRightsEntries(inDaclOf: sd)
        guard !originalEntries.isEmpty else { return true }
        return originalEntries == Self.ownerRightsEntries(inDaclOf: readBack)
    }

}



// MARK: - Helpers
extension CopyItemHandler {

    static func setDacl(
        forHandle handle: borrowing UnsafeSystemHandle, 
        with sdView: WindowsRawSecurityDescriptor.View
    ) throws(LowLevelError) {
        var tmpSD = sdView.tempAbsoluteView
        if tmpSD.control.contains(.daclAutoInherited) {
            tmpSD.control.insert(.daclAutoInheritReq)
        }
        try tmpSD.withSdView { view throws(LowLevelError) in
            try handle.setKernelObjectSecurity(.dacl, descriptor: view)
        }
    }


    static func effectiveAccessMaskForCurrentProcess(whenAccessing securityDescriptor: borrowing WindowsRawSecurityDescriptor) throws(LowLevelError) -> WindowsAccessMask {
        return try InternalPlatformAPI.effectiveAccessMaskForCurrentProcess(whenAccessing: securityDescriptor.view)
    }


    /// Whether the DACL of `sd` has an entry that applies to the item itself (not inherit-only) other than a plain
    /// allow or deny entry, on which Authz may find access sufficient that the kernel denies: it evaluates the
    /// conditions of callback entries without the resource attributes of the SACL, and, given no object type list,
    /// skips a deny object entry naming an object type, which the kernel applies to the whole item. The kernel has to
    /// judge those. Any other type counts as well, in doubt (conditions Authz judges alike, compound entries): it only
    /// costs the kernel's check, an open of an existing directory, or the placeholder path for an item being created
    /// and its subtree, one more DACL write per item.
    static func daclHasEntriesAuthzMayMisjudge(_ sd: borrowing WindowsRawSecurityDescriptor) -> Bool {
        guard let dacl = sd.view.dacl.value else { return false }
        return dacl.first(where: { ace in
            !ace.flags.contains(.inheritOnly) && ace.type != .accessAllowed && ace.type != .accessDenied
        }) != nil
    }


    @_lifetime(borrow sd)
    static func makeOptionalSDView(_ sd: borrowing WindowsRawSecurityDescriptor?) -> WindowsRawSecurityDescriptor.View? {
        return switch sd {
            case .some(let sd): sd.view
            case .none: nil
        }
    }

}

#endif
