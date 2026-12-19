import PlatformCLib



/// The access that a file handle needs to read or write metadata
///
/// It only has an effect on Windows. There a handle reads or writes metadata only with the matching access, so a handle
/// without it is reopened with it. On other platforms the handle is used as it is.
public struct MetadataHandleAccess: OptionSet, Sendable {
    public let accessMask: WindowsAccessMask
    public var rawValue: WindowsAccessMask.RawValue {
        accessMask.rawValue
    }
    public init(rawValue: WindowsAccessMask.RawValue) {
        self.accessMask = .init(rawValue: rawValue)
    }
    package init(accessMask: WindowsAccessMask) {
        self.accessMask = accessMask
    }
    /// The access for each kind of metadata on Windows
    public enum Windows {
        /// Access mode for reading file attributes
        public static var readAttributes: MetadataHandleAccess { .init(accessMask: .readAttributes) }
        /// Access mode for reading file security descriptor
        public static var readControl: MetadataHandleAccess { .init(accessMask: .readControl) }
        /// Access mode for writing file attributes
        public static var writeAttributes: MetadataHandleAccess { .init(accessMask: .writeAttributes) }
        /// Access mode for writing file security descriptor
        public static var writeDAC: MetadataHandleAccess { .init(accessMask: .writeDAC) }
        /// Access mode for writing file owner
        public static var writeOwner: MetadataHandleAccess { .init(accessMask: .writeOwner) }
        /// Access mode for reading and writing SACL
        public static var accessSystemSecurity: MetadataHandleAccess { .init(accessMask: .accessSystemSecurity) }
    }
    /// Option namespace for Windows
    public static var windows: Windows.Type { Windows.self }
}



/// An ``UnsafeSystemHandle`` with what is known about its open.
public struct UnsafeHandleContext: ~Copyable {

    /// What is known about the open of a handle. A member that isn't known is `nil`.
    public struct OpenInfo: Sendable, Hashable {

        /// Whether the handle was opened with
        /// ``UnsafeSystemHandle/OpenOptions/PlatformOpenFlags/Windows/openReparsePoint``, or `nil` if it isn't known.
        public var windowsOpenReparsePoint: Bool?

        /// The access granted to the handle on Windows, or `nil` if it isn't known.
        public var windowsGrantedAccess: WindowsAccessMask?

        /// Creates the information of an open.
        ///
        /// - Parameters:
        ///   - windowsOpenReparsePoint: Whether the handle was opened with
        ///     ``UnsafeSystemHandle/OpenOptions/PlatformOpenFlags/Windows/openReparsePoint``.
        ///   - windowsGrantedAccess: The access granted to the handle on Windows.
        public init(windowsOpenReparsePoint: Bool? = nil, windowsGrantedAccess: WindowsAccessMask? = nil) {
            self.windowsOpenReparsePoint = windowsOpenReparsePoint
            self.windowsGrantedAccess = windowsGrantedAccess
        }


        // On Windows, fills in the access granted to `handle` when it isn't known. A failed read leaves it unknown.
        fileprivate func completingMissingGrantedAccess(of handle: borrowing UnsafeSystemHandle) -> OpenInfo {
            #if canImport(WinSDK)
            guard windowsGrantedAccess == nil else {
                return self
            }
            var openInfo = self
            openInfo.windowsGrantedAccess = try? handle.grantedAccess()
            return openInfo
            #else
            return self
            #endif
        }

    }


    /// The handle.
    public let systemHandle: UnsafeSystemHandle
    /// What is known about the open of ``systemHandle``.
    public let openInfo: OpenInfo

    /// A view of the handle with what is known about its open.
    public var view: View {
        @_lifetime(borrow self)
        get {
            .init(handle: systemHandle, openInfo: openInfo)
        }
    }


    /// Creates a context that owns a handle.
    ///
    /// - Parameters:
    ///   - handle: The handle.
    ///   - openInfo: What is known about the open of `handle`. On Windows, the context reads the access granted to
    ///     `handle` when `openInfo` doesn't give it.
    public init(handle: consuming UnsafeSystemHandle, openInfo: OpenInfo = .init()) {
        self.openInfo = openInfo.completingMissingGrantedAccess(of: handle)
        self.systemHandle = handle
    }


    package init(handle: consuming UnsafeSystemHandle, openOptions: UnsafeSystemHandle.OpenOptions) {
        #if canImport(WinSDK)
        let openInfo = OpenInfo(windowsOpenReparsePoint: openOptions.flags.contains(.windows.openReparsePoint))
        #else
        let openInfo = OpenInfo()
        #endif
        self.init(handle: handle, openInfo: openInfo)
    }


    /// Access the handle in a closure.
    ///
    /// - Parameter body: A closure for accessing the ``UnsafeSystemHandle``.
    ///
    /// - Seealso: ``View/withUnsafeSystemHandle(_:)``
    public func withUnsafeSystemHandle<R: ~Copyable, E: Error>(
        _ body: (borrowing UnsafeSystemHandle) throws(E) -> R
    ) throws(E) -> R {
        try body(systemHandle)
    }


    /// Access a potentially re-opened handle with the required metadata access permissions in a closure.
    ///
    /// - Parameters:
    ///   - metadataAccess: The required metadata access permissions granted to the handle.
    ///   - body: A closure for accessing the ``UnsafeSystemHandle``.
    ///
    /// - Seealso: ``View/withUnsafeMetadataHandle(requiringAccess:_:)``
    public func withUnsafeMetadataHandle<R: ~Copyable>(
        requiringAccess metadataAccess: MetadataHandleAccess,
        _ body: (borrowing UnsafeSystemHandle) throws(LowLevelError) -> R
    ) throws(LowLevelError) -> R {
        try view.withUnsafeMetadataHandle(requiringAccess: metadataAccess, body)
    }


    /// Closes the handle.
    public consuming func close() throws(LowLevelError) {
        try systemHandle.close()
    }

}



extension UnsafeHandleContext {

    /// An unowned view of an ``UnsafeSystemHandle`` with what is known about its open.
    public struct View: ~Escapable {

        // Lends the unowned raw handle as an `UnsafeSystemHandle` without ever closing it. The temporary owning
        // handle lives in a box whose deinit consumes it through `take()`: when the caller throws while a `_read`
        // access is active, the coroutine is aborted and the code after `yield` never runs, but the locals alive
        // at the yield are still destroyed, so the box's deinit is the one cleanup that runs on both paths.
        private struct NonClosingHandleBox: ~Copyable {
            let handle: UnsafeSystemHandle
            init(_ handle: consuming UnsafeSystemHandle) {
                self.handle = handle
            }
            deinit {
                _ = handle.take()
            }
        }

        package let unownedSystemHandle: UnsafeUnownedSystemHandle
        /// What is known about the open of ``systemHandle``.
        public let openInfo: OpenInfo

        /// Gets the ``UnsafeSystemHandle`` itself.
        public var systemHandle: UnsafeSystemHandle {
            _read {
                let box = NonClosingHandleBox(.init(owningRawHandle: unownedSystemHandle.unsafeRawHandle))
                yield box.handle
            }
        }


        /// Creates a view of a handle.
        ///
        /// - Parameters:
        ///   - handle: The handle.
        ///   - openInfo: What is known about the open of `handle`. On Windows, the view reads the access granted to
        ///     `handle` when `openInfo` doesn't give it.
        @_lifetime(borrow handle)
        public init(handle: borrowing UnsafeSystemHandle, openInfo: OpenInfo = .init()) {
            self.unownedSystemHandle = handle.unownedHandle()
            self.openInfo = openInfo.completingMissingGrantedAccess(of: handle)
        }


        /// Access the underlying ``UnsafeSystemHandle`` in a closure.
        /// - Parameter body: A closure for accessing the ``UnsafeSystemHandle``.
        public func withUnsafeSystemHandle<R: ~Copyable, E: Error>(
            _ body: (borrowing UnsafeSystemHandle) throws(E) -> R
        ) throws(E) -> R {
            try unownedSystemHandle.withOwnedHandle(body)
        }


        /// Access a potentially re-opened ``UnsafeSystemHandle`` with the required metadata access permissions
        /// in a closure.
        /// - Parameters:
        ///   - metadataAccess: The required metadata access permissions granted to the handle.
        ///   - body: A closure for accessing the ``UnsafeSystemHandle``.
        /// 
        /// On Posix, the handle is never re-opened since a simple read-only handle is already capable of 
        /// accessing metadata. However, on Windows, access permissions for metadata must be explicitly requested, so 
        /// a handle may not have all the required access. The handle itself is lent when
        /// ``OpenInfo/windowsGrantedAccess`` covers the required access. Otherwise, including when that access isn't
        /// known, the handle will be re-opened with the required access requested. The reopen resolves the item the
        /// way the open did, following reparse points or not as ``OpenInfo/windowsOpenReparsePoint`` tells; when that
        /// isn't known, the reopen decides from the reparse tag of the item.
        public func withUnsafeMetadataHandle<R: ~Copyable>(
            requiringAccess metadataAccess: MetadataHandleAccess,
            _ body: (borrowing UnsafeSystemHandle) throws(LowLevelError) -> R
        ) throws(LowLevelError) -> R {

            #if canImport(WinSDK)

            let grantedAccess = openInfo.windowsGrantedAccess ?? []

            if grantedAccess.isSuperset(of: metadataAccess.accessMask) {
                return try unownedSystemHandle.withOwnedHandle(body)
            }

            // The reopen resolves the item the way the open did. Following reparse points fails relative to a handle on
            // a link or an item whose reparse tag no filter handles, and on a local volume relative to a handle on a
            // junction; over SMB, where the reopen is rebuilt from the name the handle was opened with, following a
            // junction or not decides which item it reaches. `openInfo.windowsOpenReparsePoint` tells whether the open
            // followed reparse points. When it isn't known, the reparse tag of the item tells: a handle refers to a
            // name surrogate, such as a link or a junction, only when it was opened on the reparse point itself. Any
            // other item, or one whose tag cannot be read, is reopened following reparse points, and without following
            // them once that fails with `ERROR_CANT_ACCESS_FILE`: no filter handles the tag of the item, so the handle
            // can only refer to the reparse point itself.
            let newHandle: UnsafeSystemHandle
            if let openReparsePoint = openInfo.windowsOpenReparsePoint {
                newHandle = try unownedSystemHandle.reOpen(
                    withAccess: metadataAccess.accessMask,
                    openOptions: openReparsePoint ? .openReparsePoint : []
                )
            } else {
                var tagInfo = _FILE_ATTRIBUTE_TAG_INFO()
                let tagRead = GetFileInformationByHandleEx(
                    unownedSystemHandle.unsafeRawHandle,
                    FileAttributeTagInfo,
                    &tagInfo,
                    DWORD(MemoryLayout<_FILE_ATTRIBUTE_TAG_INFO>.size)
                )
                let refersToNameSurrogate = tagRead
                    && FileKind(windowsFileAttributes: tagInfo.FileAttributes, reparseTag: tagInfo.ReparseTag).isNameSurrogate
                do {
                    newHandle = try unownedSystemHandle.reOpen(
                        withAccess: metadataAccess.accessMask,
                        openOptions: refersToNameSurrogate ? .openReparsePoint : []
                    )
                } catch where !refersToNameSurrogate && error.systemCode?.rawValue == DWORD(ERROR_CANT_ACCESS_FILE) {
                    newHandle = try unownedSystemHandle.reOpen(
                        withAccess: metadataAccess.accessMask,
                        openOptions: .openReparsePoint
                    )
                }
            }
            return try body(newHandle)

            #else

            return try unownedSystemHandle.withOwnedHandle(body)

            #endif

        }

    }

}
