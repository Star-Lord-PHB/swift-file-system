import SystemPackage
import FileSystemCore
import BasicContainers
import PlatformCLib



extension CopyItemHandler {

    struct CopyDirContext: ~Copyable {

        #if canImport(WinSDK)
        /// What the commit of a directory needs to finish its permissions: the DACL it is to end with, or the one an
        /// existing directory had before the copy widened it.
        struct DirPermissionsState: ~Copyable {
            let finalPermissions: ItemFinalPermissions
        }
        #else
        /// What entering a directory of the copy did to its mode, kept until the directory is committed.
        struct DirPermissionsState {
            /// The owner bits (u+rwx) the copy added so that the entries could be copied into the directory, removed
            /// again from the mode it has at its commit.
            let addedOwnerPermissionBits: FilePermissions
            /// Whether the directory lost set-ID bits when the owner bits were added: a kernel that does not count the
            /// process in the group of the directory (another file system group id, an id unmapped in a user namespace)
            /// silently drops its set-group-ID.
            let existingSetIDBitsLost: Bool
        }
        #endif


        struct DirState: ~Copyable {
            let cachedAttrs: CachedCopySrcItemAttrs
            let permissionsState: DirPermissionsState
            /// Whether the directory was there before the copy, merged into or skipped, rather than made by it.
            let isExistingDir: Bool
            let dstHandle: UnsafeSystemHandle
            consuming func close() throws(LowLevelError) {
                try dstHandle.close()
            }
        }


        struct DstDirStack: ~Copyable {

            fileprivate private(set) var stateStack: UniqueArray<DirState> = .init()
            fileprivate private(set) var currDirRelativePath: FilePath = .init(root: nil)

            var isEmpty: Bool { stateStack.isEmpty }
            var isNotEmpty: Bool { !isEmpty }
            var currentDepth: Int { stateStack.count }

            fileprivate mutating func push(name: FilePath.Component?, state: consuming DirState) {
                if self.isEmpty {
                    assert(name == nil, "Internal error: Unexpected non-empty name when pushing to an empty dirStack")
                } else {
                    assert(name != nil, "Internal error: Unexpected empty name when pushing to a non-empty dirStack")
                }
                stateStack.append(state)
                if let name {
                    currDirRelativePath.append(name)
                }
            }

            fileprivate mutating func removeTopAndPerform(
                _ action: (_ dirName: ItemName, _ state: consuming DirState) throws(RecursiveCopyAbortError) -> PendingDirCommit?
            ) throws(RecursiveCopyAbortError) -> PendingDirCommit? {
                assert(isNotEmpty, "Internal error: Unexpected empty dirStack when removing top")
                let state = stateStack.removeLast()
                defer { currDirRelativePath.removeLastComponent() }
                return try action(.init(currDirRelativePath.lastComponent), state)
            }

        }


        /// The commit of a directory whose entries are all copied, while its named streams are copied one block per
        /// step before its metadata is written. Only made on Windows.
        struct PendingDirCommit: ~Copyable {
            let srcAttrs: CachedCopySrcItemAttrs
            let permissionsState: DirPermissionsState
            /// Whether the directory was there before the copy, which keeps its own owner and group.
            let isExistingDir: Bool
            /// Whether closing the commit writes back the access time cached for the source, once the source has been
            /// read (`contentContext.srcContentRead`): a named stream of it opened, or, for a commit through a duplicate
            /// of the enumeration handle, the enumeration, which read the directory through the same file object. Set
            /// by ``removeTopAndPerform(_:)`` from ``CopyDirContext/restoresSrcAccessTime``, as is the latter kind of
            /// read.
            var restoresSrcAccessTime: Bool = false
            var contentContext: CopyItemContentContext

            /// Closes the handles of the directory on both sides, writing back the access time cached for the source
            /// when `restoresSrcAccessTime` asks for it and the copy has read the source.
            consuming func close() throws(LowLevelError) {
                let shouldRestoreSrcAccessTime = restoresSrcAccessTime && contentContext.srcContentRead
                try CopyItemHandler.closeSrcHandle(
                    contentContext.srcHandle,
                    restoringAccessTimeWith: shouldRestoreSrcAccessTime ? srcAttrs.basicInfo : nil
                )
                try contentContext.dstHandle.close()
            }
        }


        enum SrcHandleState: ~Escapable {
            /// Src is the copy root whose handle is not opened
            case none
            /// Handle of the src directory is available
            case handle(UnsafeUnownedSystemHandle)
            /// Handle of the parent of the src directory is available
            case parentHandle(UnsafeUnownedSystemHandle)
            var handle: UnsafeUnownedSystemHandle? {
                @_lifetime(borrow self) get {
                    switch self {
                        case .none, .parentHandle: nil
                        case .handle(let handle): handle
                    }
                }
            }
            var parentHandle: UnsafeUnownedSystemHandle? {
                @_lifetime(borrow self) get {
                    switch self {
                        case .none, .handle: nil
                        case .parentHandle(let handle): handle
                    }
                }
            }
        }


        private var dirStack: DstDirStack = .init()
        private var enumerator: DirectoryEntryRecursiveEnumerator
        /// The identifier of the source root, read before the root is copied. No existing destination directory the
        /// copy merges or skips into is to be it (``requireNotSrcRootDir(_:)``).
        private let srcRootDirIdentifier: CheckedFileIdentifier
        /// The identifier of the destination root, from the handle held on it once it is pushed
        /// (``push(name:state:)``): `nil` until then, or when it cannot be read. No directory the enumeration of the
        /// source reaches is to be it (``requireNotDstRootDir(_:)``).
        private var dstRootDirIdentifier: CheckedFileIdentifier? = nil
        /// Whether removing a directory the enumerator entered from the stack writes back the access time cached for
        /// its source (`preserveSrcAccessTime`), see ``removeTopAndPerform(_:)``.
        let restoresSrcAccessTime: Bool
        /// Don't enter the dir ready to be entered. Only effective when previously yielded entry is a directory.
        var skipDescendants: Bool = false
        /// The commit of the directory last left, while its named streams are copied: no entry is enumerated meanwhile.
        var pendingDirCommit: PendingDirCommit? = nil
        /// The enumerator yielded a directory entry, but not yet entered until the next call to `nextSrcEntry()`.
        private var srcEnteringDir: Bool = false

        var isStackEmpty: Bool { dirStack.isEmpty }
        var isStackNotEmpty: Bool { !isStackEmpty }
        var currentDirRelativePath: FilePath { dirStack.currDirRelativePath }

        init(enumerator: consuming DirectoryEntryRecursiveEnumerator, srcRootDirIdentifier: CheckedFileIdentifier, restoresSrcAccessTime: Bool) {
            self.enumerator = enumerator
            self.srcRootDirIdentifier = srcRootDirIdentifier
            self.restoresSrcAccessTime = restoresSrcAccessTime
        }

        /// The handle of the src directory on top of the stack, with value provided by the src enumerator.
        /// 
        /// It may lag behind the `stackTopDstDirHandle` when a new directory is emitted by not yet entered by 
        /// the src enumerator. In this case, it is the handle of the parent dir of the src dir to enter and 
        /// `srcEnteringDir` is true
        var stackTopSrcDirHandle: UnsafeUnownedSystemHandle? {
            @_lifetime(borrow self) get { 
                if let handle = enumerator.delayedStreamHandle {
                    return handle
                }
                return enumerator.stackTopDirHandle
            }
        }

        /// The handle of the dst directory on top of the stack.
        var stackTopDstDirHandle: UnsafeUnownedSystemHandle? {
            @_lifetime(borrow self) get {
                func value(_ state: borrowing DirState) -> UnsafeUnownedSystemHandle {
                    state.dstHandle.unownedHandle()
                }
                guard dirStack.isNotEmpty else { return nil }
                return value(dirStack.stateStack[dirStack.stateStack.count - 1])
            }
        }

        #if canImport(WinSDK)
        var stackTopHasPermissionsInheritanceFinalized: Bool {
            func value(_ state: borrowing DirState) -> Bool {
                state.permissionsState.finalPermissions.isInheritanceFinalized
            }
            guard dirStack.isNotEmpty else { return true }
            return value(dirStack.stateStack[dirStack.stateStack.count - 1])
        }

        var stackTopFinalPermissions: WindowsRawSecurityDescriptor.View? {
            @_lifetime(borrow self) get {
                @_lifetime(borrow state)
                func value(_ state: borrowing DirState) -> WindowsRawSecurityDescriptor.View? {
                    state.permissionsState.finalPermissions.finalPermissions
                }
                guard dirStack.isNotEmpty else { return nil }
                return _overrideLifetime(value(dirStack.stateStack[dirStack.stateStack.count - 1]), borrowing: self)
            }
        }
        #endif


        /// Throws `.invalidInput` when `identifier`, that of an existing destination directory the copy is about to
        /// merge or skip into, is known to be the source root. Passes when it is not known to be: `nil`, or either file
        /// id unknown.
        ///
        /// The caller checks this before changing anything on the directory. The destination root being the source root
        /// is the root copied onto itself: the copy ends at once without reporting it, the tree being its own copy
        /// already, and keeps what reading the source root reported before. Any other directory of the destination
        /// being the source root is reported and left out with what the source has for it: the entries merged or added
        /// into it would be written into the source root while it is being copied.
        func requireNotSrcRootDir(_ identifier: CheckedFileIdentifier?) throws(LowLevelError) {
            guard let identifier else { return }
            if !identifier.isKnownSame(as: srcRootDirIdentifier) { return }
            throw .init(kind: .invalidInput)
        }


        /// Throws `.invalidInput` when `identifier`, that of a directory the enumeration of the source has reached, is
        /// known to be the destination root: the source has reached the copy itself, which is not to be copied into
        /// itself. The caller reports it and leaves the directory out. Passes when either identifier is unknown, and
        /// until the root is pushed.
        func requireNotDstRootDir(_ identifier: CheckedFileIdentifier?) throws(LowLevelError) {
            guard let dstRootDirIdentifier, let identifier else { return }
            if !identifier.isKnownSame(as: dstRootDirIdentifier) { return }
            throw .init(kind: .invalidInput)
        }


        /// Add a new directory to the stack, `state` holding the handle of its dst side: the directory the copy
        /// created, or the existing one it merges or skips into. The root, pushed first (`name` `nil`), gives
        /// ``dstRootDirIdentifier`` from that handle, so that it identifies the directory the copy writes into.
        mutating func push(name: FilePath.Component?, state: consuming DirState) {
            precondition(enumerator.currentDepth == dirStack.currentDepth)
            precondition(enumerator.dirEntering?.name == name)
            precondition(enumerator.delayedStreamHandle == nil)
            if name == nil {
                #if canImport(WinSDK)
                dstRootDirIdentifier = try? .init(
                    state.dstHandle.identifier(),
                    treatZeroFileIdAsValid: IsRootDirectory(state.dstHandle.unsafeRawHandle)
                )
                #else
                dstRootDirIdentifier = try? .init(state.dstHandle.info().fileIdentifier)
                #endif
            }
            dirStack.push(name: name, state: state)
            srcEnteringDir = true
        }


        /// Get the next src entry. 
        mutating func nextSrcEntry() throws(LowLevelError) -> DirectoryEntryRecursiveEnumerator.Element? {

            if srcEnteringDir {
                // A src dir is yielded but not entered (after getting a .entry(dir)).
                // Enter failure case (after getting a .subTreeError) is not reachable here, which should 
                // have been handled in `removeTopAndPerform`
                precondition(enumerator.dirEntering != nil)
                precondition(enumerator.delayedStreamHandle == nil)
                precondition(enumerator.currentDepth + 1 == dirStack.currentDepth)
            } else {
                // During enumeration of a dir (between .entry(dir) and .leavingDir)
                precondition(enumerator.delayedStreamHandle == nil)
                precondition(enumerator.currentDepth == dirStack.currentDepth)
            }

            defer { skipDescendants = false }

            let entryResult = Result { () throws(LowLevelError) in 
                try enumerator.next(skipDescendants: skipDescendants) 
            }
            switch entryResult {
                // .subTreeError means failing to enter a src dir, we keep srcEnteringDir being true so that
                // `removeTopAndPerform` and handle src stack top handle correctly.
                case .success(.subTreeError) where srcEnteringDir: break
                // Throwing an error means error in the root of the src dir, and if no delayedStreamHandle 
                // present in this case, it means failing to enter the root (.subTreeError for root). So we 
                // also keep srcEnteringDir staying true
                case .failure where enumerator.delayedStreamHandle == nil: break
                default: srcEnteringDir = false
            }
            return try entryResult.get()
            
        }


        /// Removes the directory on top of the stack and performs `action` on it, given its name, the handle state of
        /// its source and its state: the commit of its copy. The commit `action` returns, while named streams of the
        /// directory are left to copy, is stored in `pendingDirCommit`, which must be empty, with its
        /// `restoresSrcAccessTime` set from that of the context.
        ///
        /// With `restoresSrcAccessTime`, the access time cached for the source of a directory the enumerator entered,
        /// and so read, is written back once `action` is done, whether it throws or not, through
        /// ``CopyItemHandler/restoreSrcAccessTime(forHandle:srcBasicInfo:)``: only when the source is still the
        /// directory it was cached from and its access time has moved since. A directory yet to be entered, or that
        /// failed to be, has not been read by the enumerator and is left as it is: a commit through a handle of its own
        /// writes back what reading its named streams did when it is closed.
        ///
        /// On POSIX the time is written through the enumeration handle, before it is closed. On Windows it is written
        /// once the enumeration handle is closed, through a reopen taken before, as for the source of a file: unless
        /// the returned commit holds a duplicate of it, which is then the last handle of the file object that read the
        /// directory. The commit is marked as having read its source (`srcContentRead`) and writes the time back itself
        /// when it is closed: once its named streams are copied, or on the cancellation or abort that stops them.
        mutating func removeTopAndPerform(
            _ action: (_ dirName: ItemName, _ srcHandleState: SrcHandleState, _ state: consuming DirState) throws(RecursiveCopyAbortError) -> PendingDirCommit?
        ) throws(RecursiveCopyAbortError) {

            precondition(dirStack.isNotEmpty, "Internal error: Unexpected empty dirAttrsStack when removing top")
            precondition(pendingDirCommit == nil, "Internal error: Unexpected pending directory commit when removing top")

            if srcEnteringDir {
                // A src dir is yielded but not entered (after getting a .entry(dir)) or failed to enter (after getting a .subTreeError)
                precondition(enumerator.delayedStreamHandle == nil)
                precondition(enumerator.currentDepth + 1 == dirStack.currentDepth)
            } else if enumerator.delayedStreamHandle != nil {
                // A src dir is just leaved (after getting a .leavingDir)
                precondition(enumerator.dirEntering == nil)
                precondition(enumerator.currentDepth + 1 == dirStack.currentDepth)
            } else {
                // During enumeration of a dir (between .entry(dir) and .leavingDir).
                precondition(enumerator.currentDepth == dirStack.currentDepth)
            }

            // The cached info of the source dir being popped, assigned by the closure given to
            // `dirStack.removeTopAndPerform` below before it calls `action`: nothing before it throws, so the defer
            // always finds it set.
            var srcBasicInfo: BasicInfo!

            defer {
                if !srcEnteringDir, enumerator.delayedStreamHandle == nil {
                    // A src dir is entered but not yet left
                    // Should only reached during abort / cancellation, so we need to sync the src enumerator 
                    // by moving back to the parent dir
                    switch try? enumerator.next(skipCurrentDir: true, skipDescendants: true) {
                        case .none, .leavingDir: break
                        default: preconditionFailure("poping src enumerator should not yield element other than nil or leavingDir")
                    }
                }
                srcEnteringDir = false
                // Here the src dir is either left (with handle in `delayedStreamHandle`) or never entered (no handle)
                #if canImport(WinSDK)
                // A pending commit has named streams of the directory left to copy, whose reads may move its access
                // time again (over SMB opening one does), so the time is written back after them, by the commit when
                // it is closed. That also covers what the enumeration read: a commit made through the enumeration
                // handle holds a duplicate of it, the last handle of the file object that read the directory once the
                // enumeration handle is closed below.
                let srcTimesHandle = if restoresSrcAccessTime, pendingDirCommit == nil, let handle = enumerator.delayedStreamHandle {
                    try? CopyItemHandler.reOpenHandleBestEffort(
                        handle,
                        requiredAccess: .writeAttributes,
                        bestEffortAccess: [.readAttributes],
                        options: .openReparsePoint
                    )
                } else {
                    nil as UnsafeSystemHandle?
                }
                try? enumerator.closeDelayedClosingStream()
                if let srcTimesHandle {
                    CopyItemHandler.restoreSrcAccessTime(forHandle: srcTimesHandle, srcBasicInfo: srcBasicInfo)
                }
                #else
                // POSIX never creates a PendingDirCommit (`_commitDirCopy` returns `nil`), so it is not checked here
                if restoresSrcAccessTime, let handle = enumerator.delayedStreamHandle {
                    handle.withOwnedHandle { ownedHandle in
                        CopyItemHandler.restoreSrcAccessTime(forHandle: ownedHandle, srcBasicInfo: srcBasicInfo)
                    }
                }
                try? enumerator.closeDelayedClosingStream()
                #endif
            }

            try { (enumerator) throws(RecursiveCopyAbortError) in

                let srcDirHandleState = switch (srcEnteringDir, enumerator.delayedStreamHandle, enumerator.stackTopDirHandle) {
                    case (true, _, .some(let handle)): .parentHandle(handle)
                    case (true, _, .none): .none
                    case (false, .some(let handle), _): .handle(handle)
                    case (false, .none, .some(let handle)): .handle(handle)
                    case (false, .none, .none): .none
                } as SrcHandleState

                let commit = try dirStack.removeTopAndPerform { (dirName, state) throws(RecursiveCopyAbortError) in
                    srcBasicInfo = state.cachedAttrs.basicInfo
                    return try action(dirName, srcDirHandleState, state)
                }
                guard var commit else { return }

                if case .handle = srcDirHandleState {
                    // The src dir is already entered and read
                    commit.contentContext.srcContentRead = true
                }
                commit.restoresSrcAccessTime = restoresSrcAccessTime

                self.pendingDirCommit = .some(commit)

            }(self.enumerator)

        }

    }

}
