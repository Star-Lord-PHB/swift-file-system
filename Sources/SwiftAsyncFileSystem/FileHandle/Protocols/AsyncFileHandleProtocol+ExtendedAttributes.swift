import SwiftFileSystem



extension AsyncFileHandleProtocol where Self: ~Copyable & ~Escapable & AutoSynthesisAsyncFileHandleProtocol {

    /// Gets the value of an extended attribute of the item referred to by this handle.
    /// - Parameter name: The name of the extended attribute.
    /// - Returns: The attribute value as a ``ByteBuffer``, or `nil` if the attribute does not exist on the item.
    ///
    /// - Note: On OpenBSD and on file systems that do not support extended attributes, this method throws a
    ///         ``PlatformError`` with kind ``PlatformErrorKind/unsupported``.
    @concurrent
    public func extendedAttribute(
        named name: PlatformExtendedAttributeName
    ) async throws(PlatformError) -> ByteBuffer? {
        try await withSyncHandleAdapterInExecutor { adapter throws(PlatformError) in
            try adapter.extendedAttribute(named: name)
        }.getThrowingPlatformError(operation: .fetchMeta(path))
    }

    /// Sets the value of an extended attribute of the item referred to by this handle, creating or replacing it.
    /// - Parameters:
    ///   - name: The name of the extended attribute.
    ///   - value: The bytes to store for the attribute.
    ///
    /// > Attention:
    /// > Behavior varies across platforms:
    /// > * On Windows, NTFS extended attributes cannot store an empty (0-byte) value; passing an empty `value`
    /// >   throws ``PlatformErrorKind/unsupported``. Use ``removeExtendedAttribute(named:)`` to delete an attribute.
    /// > * On Windows, NTFS normalizes extended attribute names to uppercase and enforces a ~64 KiB total size
    /// >   limit across all extended attributes on an item.
    /// > * On OpenBSD and unsupported file systems, throws ``PlatformErrorKind/unsupported``.
    @concurrent
    public func setExtendedAttribute(
        named name: PlatformExtendedAttributeName,
        value: RawSpan
    ) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { adapter throws(PlatformError) in
            try adapter.setExtendedAttribute(named: name, value: value)
        }.getThrowingPlatformError(operation: .setMeta(path))
    }

    /// Sets the value of an extended attribute of the item referred to by this handle, creating or replacing it.
    /// - Parameters:
    ///   - name: The name of the extended attribute.
    ///   - value: The bytes to store for the attribute.
    @concurrent
    public func setExtendedAttribute(
        named name: PlatformExtendedAttributeName,
        value: ByteBuffer
    ) async throws(PlatformError) {
        try await setExtendedAttribute(named: name, value: value.bytes)
    }

    /// Removes an extended attribute from the item referred to by this handle.
    /// - Parameter name: The name of the extended attribute to remove.
    ///
    /// If the named attribute does not exist on the item, this method succeeds without throwing. Other errors
    /// (such as permission denial or an unsupported file system) are still thrown.
    @concurrent
    public func removeExtendedAttribute(
        named name: PlatformExtendedAttributeName
    ) async throws(PlatformError) {
        try await withSyncHandleAdapterInExecutor { adapter throws(PlatformError) in
            try adapter.removeExtendedAttribute(named: name)
        }.getThrowingPlatformError(operation: .setMeta(path))
    }

    /// Lists the names of extended attributes on the item referred to by this handle.
    /// - Parameter scope: Which extended attributes to include. Defaults to ``ExtendedAttributeScope/user``.
    /// - Returns: The extended attribute names matching `scope`.
    @concurrent
    public func extendedAttributeNames(
        scope: ExtendedAttributeScope = .user
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName] {
        try await withSyncHandleAdapterInExecutor { adapter throws(PlatformError) in
            try adapter.extendedAttributeNames(scope: scope)
        }.getThrowingPlatformError(operation: .fetchMeta(path))
    }

    /// Reads all extended attributes matching `scope` from the item referred to by this handle.
    /// - Parameter scope: Which extended attributes to include. Defaults to ``ExtendedAttributeScope/user``.
    /// - Returns: A dictionary mapping each attribute name to its value. Attributes removed concurrently
    ///            between listing and reading are omitted.
    @concurrent
    public func extendedAttributes(
        scope: ExtendedAttributeScope = .user
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {
        try await withSyncHandleAdapterInExecutor { adapter throws(PlatformError) in
            try adapter.extendedAttributes(scope: scope)
        }.getThrowingPlatformError(operation: .fetchMeta(path))
    }

    /// Reads a specified set of extended attributes from the item referred to by this handle.
    /// - Parameter names: The extended attribute names to read.
    /// - Returns: A dictionary containing the values for attributes that exist on the item; missing attributes
    ///            are omitted.
    ///
    /// When `names` is empty, returns an empty dictionary without querying the file system (except on platforms
    /// without extended attribute support, such as OpenBSD, which still throw ``PlatformErrorKind/unsupported``).
    @concurrent
    public func extendedAttributes(
        named names: some Sequence<PlatformExtendedAttributeName>
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {
        try await withSyncHandleAdapterInExecutor { adapter throws(PlatformError) in
            try adapter.extendedAttributes(named: names)
        }.getThrowingPlatformError(operation: .fetchMeta(path))
    }

}
