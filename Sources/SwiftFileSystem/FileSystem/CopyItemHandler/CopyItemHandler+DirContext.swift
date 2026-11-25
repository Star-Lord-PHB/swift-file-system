import SystemPackage
import FileSystemCore
import BasicContainers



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

            fileprivate mutating func removeTopAndPerform<R: ~Copyable, E: Error>(
                _ action: (_ dirName: ItemName, _ state: consuming DirState) throws(E) -> R
            ) throws(E) -> R {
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
            var contentContext: CopyItemContentContext

            /// Closes the handles of the directory on both sides.
            consuming func close() throws(LowLevelError) {
                try contentContext.close()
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
        /// Don't enter the dir ready to be entered. Only effective when previously yielded entry is a directory.
        var skipDescendants: Bool = false
        /// The commit of the directory last left, while its named streams are copied: no entry is enumerated meanwhile.
        var pendingDirCommit: PendingDirCommit? = nil
        /// The enumerator yielded a directory entry, but not yet entered until the next call to `nextSrcEntry()`.
        private var srcEnteringDir: Bool = false

        var isStackEmpty: Bool { dirStack.isEmpty }
        var isStackNotEmpty: Bool { !isStackEmpty }
        var currentDirRelativePath: FilePath { dirStack.currDirRelativePath }

        init(enumerator: consuming DirectoryEntryRecursiveEnumerator) {
            self.enumerator = enumerator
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


        /// Add a new directory to the stack, which should have been created and opened on the dst side.
        mutating func push(name: FilePath.Component?, state: consuming DirState) {
            precondition(enumerator.currentDepth == dirStack.currentDepth)
            precondition(enumerator.dirEntering?.name == name)
            precondition(enumerator.delayedStreamHandle == nil)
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


        mutating func removeTopAndPerform<R: ~Copyable, E: Error>(
            _ action: (_ dirName: ItemName, _ srcHandleState: SrcHandleState, _ state: consuming DirState) throws(E) -> R
        ) throws(E) -> R {

            precondition(dirStack.isNotEmpty, "Internal error: Unexpected empty dirAttrsStack when removing top")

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

            func perform(_ dirStack: inout DstDirStack, _ enumerator: borrowing DirectoryEntryRecursiveEnumerator) throws(E) -> R {
                let stackTopSrcDirHandle = switch (srcEnteringDir, enumerator.delayedStreamHandle, enumerator.stackTopDirHandle) {
                    case (true, _, .some(let handle)): .parentHandle(handle)
                    case (true, _, .none): .none
                    case (false, .some(let handle), _): .handle(handle)
                    case (false, .none, .some(let handle)): .handle(handle)
                    case (false, .none, .none): .none
                } as SrcHandleState
                return try dirStack.removeTopAndPerform { (dirName, state) throws(E) in
                    return try action(dirName, stackTopSrcDirHandle, state)
                }
            }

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
                try? enumerator.closeDelayedClosingStream()
            }

            return try perform(&dirStack, enumerator)

        }

    }

}
