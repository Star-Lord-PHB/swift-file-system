#if os(FreeBSD)

import PlatformCLib



extension UnsafeSystemHandle {

    /// Queries the size in bytes of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - namespace: The FreeBSD extended attribute namespace.
    /// - Returns: The size of the attribute value in bytes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the
    ///   attribute doesn't exist.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_get_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func extendedAttributeSize(
        for name: UnsafePointer<CChar>,
        in namespace: FreeBSDExtattrNamespace
    ) throws(LowLevelError) -> Int {
        let size = extattr_get_fd(unsafeRawHandle, namespace.rawValue, name, nil, 0)
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    /// Queries the size in bytes of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - namespace: The FreeBSD extended attribute namespace.
    /// - Returns: The size of the attribute value in bytes.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_get_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func extendedAttributeSize(
        for name: RawSpan,
        in namespace: FreeBSDExtattrNamespace
    ) throws(LowLevelError) -> Int {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try extendedAttributeSize(for: cName, in: namespace)
        }
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - buffer: The buffer to receive the attribute bytes.
    /// - Returns: The number of bytes read into `buffer`.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_get_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func readExtendedAttribute(
        named name: UnsafePointer<CChar>,
        in namespace: FreeBSDExtattrNamespace,
        into buffer: UnsafeMutableRawBufferPointer
    ) throws(LowLevelError) -> Int {
        var placeholder = 0 as UInt8
        let bytesRead = withUnsafeMutableBytes(of: &placeholder) { placeholderPtr in
            extattr_get_fd(
                unsafeRawHandle,
                namespace.rawValue,
                name,
                buffer.baseAddress ?? placeholderPtr.baseAddress!,
                buffer.count
            )
        }
        guard bytesRead >= 0 else {
            try LowLevelError.assertError()
        }
        return bytesRead
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - buffer: The buffer to receive the attribute bytes.
    /// - Returns: The number of bytes read into `buffer`.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_get_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    @_lifetime(buffer: copy buffer)
    public func readExtendedAttribute(
        named name: RawSpan,
        in namespace: FreeBSDExtattrNamespace,
        into buffer: inout MutableRawSpan
    ) throws(LowLevelError) -> Int {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
                try readExtendedAttribute(named: cName, in: namespace, into: ptr)
            }
        }
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - buffer: The buffer to receive the attribute bytes.
    /// - Returns: The number of bytes read into `buffer`.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_get_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func readExtendedAttribute(
        named name: RawSpan,
        in namespace: FreeBSDExtattrNamespace,
        into buffer: consuming MutableRawSpan
    ) throws(LowLevelError) -> Int {
        try readExtendedAttribute(named: name, in: namespace, into: &buffer)
    }

    /// Sets the value of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - value: The bytes to store.
    /// - Throws: ``LowLevelError`` if `extattr_set_fd` fails, or ``LowLevelError/unknown`` (without a system error
    ///   code) if fewer bytes than `value.count` are reported as written.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_set_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func setExtendedAttribute(
        named name: UnsafePointer<CChar>,
        in namespace: FreeBSDExtattrNamespace,
        value: UnsafeRawBufferPointer
    ) throws(LowLevelError) {
        var placeholder = 0 as UInt8
        let written = withUnsafeBytes(of: &placeholder) { placeholderPtr in
            extattr_set_fd(
                unsafeRawHandle,
                namespace.rawValue,
                name,
                value.baseAddress ?? placeholderPtr.baseAddress!,
                value.count
            )
        }
        guard written >= 0 else {
            try LowLevelError.assertError()
        }
        guard written == value.count else {
            throw .unknown
        }
    }

    /// Sets the value of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - value: The bytes to store.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_set_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func setExtendedAttribute(
        named name: RawSpan,
        in namespace: FreeBSDExtattrNamespace,
        value: RawSpan
    ) throws(LowLevelError) {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try setExtendedAttribute(named: cName, in: namespace, value: valuePtr)
            }
        }
    }

    /// Removes the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_delete_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func removeExtendedAttribute(
        named name: UnsafePointer<CChar>,
        in namespace: FreeBSDExtattrNamespace
    ) throws(LowLevelError) {
        let result = extattr_delete_fd(unsafeRawHandle, namespace.rawValue, name)
        guard result == 0 else {
            try LowLevelError.assertError()
        }
    }

    /// Removes the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_delete_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func removeExtendedAttribute(
        named name: RawSpan,
        in namespace: FreeBSDExtattrNamespace
    ) throws(LowLevelError) {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try removeExtendedAttribute(named: cName, in: namespace)
        }
    }

    /// Queries the buffer size in bytes required to list all extended attribute names.
    ///
    /// - Parameter namespace: The FreeBSD extended attribute namespace.
    /// - Returns: The size of the length-prefixed name list in bytes, or `0` if there are none.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_list_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func extendedAttributeListSize(in namespace: FreeBSDExtattrNamespace) throws(LowLevelError) -> Int {
        let size = extattr_list_fd(unsafeRawHandle, namespace.rawValue, nil, 0)
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameters:
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - buffer: The buffer to receive the length-prefixed attribute names.
    /// - Returns: The number of bytes written into `buffer`. Parse the filled prefix with
    ///   ``PosixRawExtendedAttributeNameList/View/init(rawBytes:)``.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_list_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func listExtendedAttributes(
        in namespace: FreeBSDExtattrNamespace,
        into buffer: UnsafeMutableRawBufferPointer
    ) throws(LowLevelError) -> Int {
        var placeholder = 0 as UInt8
        let bytesRead = withUnsafeMutableBytes(of: &placeholder) { placeholderPtr in
            extattr_list_fd(
                unsafeRawHandle,
                namespace.rawValue,
                buffer.baseAddress ?? placeholderPtr.baseAddress!,
                buffer.count
            )
        }
        guard bytesRead >= 0 else {
            try LowLevelError.assertError()
        }
        return bytesRead
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameters:
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - buffer: The buffer to receive the length-prefixed attribute names.
    /// - Returns: The number of bytes written into `buffer`.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_list_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    @_lifetime(buffer: copy buffer)
    public func listExtendedAttributes(
        in namespace: FreeBSDExtattrNamespace,
        into buffer: inout MutableRawSpan
    ) throws(LowLevelError) -> Int {
        try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
            try listExtendedAttributes(in: namespace, into: ptr)
        }
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameters:
    ///   - namespace: The FreeBSD extended attribute namespace.
    ///   - buffer: The buffer to receive the length-prefixed attribute names.
    /// - Returns: The number of bytes written into `buffer`.
    ///
    /// FreeBSD hasn't been built or tested yet.
    ///
    /// - Seealso: [extattr_list_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func listExtendedAttributes(
        in namespace: FreeBSDExtattrNamespace,
        into buffer: consuming MutableRawSpan
    ) throws(LowLevelError) -> Int {
        try listExtendedAttributes(in: namespace, into: &buffer)
    }

    /// Lists all extended attribute names into a ``PosixRawExtendedAttributeNameList``.
    ///
    /// - Parameter namespace: The FreeBSD extended attribute namespace.
    /// - Returns: A list owning the length-prefixed attribute names (empty if the item has none).
    ///
    /// Internally queries the required size and retries if the list grows between calls. FreeBSD hasn't been built
    /// or tested yet.
    ///
    /// - Seealso: [extattr_list_fd(2)][freebsd-extattr]
    ///
    /// [freebsd-extattr]: https://man.freebsd.org/cgi/man.cgi?query=extattr&sektion=2
    public func listExtendedAttributes(
        in namespace: FreeBSDExtattrNamespace
    ) throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        try InternalFS.listExtendedAttributesRetrying(
            querySize: { () throws(LowLevelError) in
                try extendedAttributeListSize(in: namespace)
            },
            readInto: { buffer throws(LowLevelError) in
                try listExtendedAttributes(in: namespace, into: buffer)
            }
        )
    }

    // Reads the named extended attribute into a temporary buffer (retrying on growth) and passes a `RawSpan?`
    // (`nil` if absent) to `body`.
    package func withExtendedAttribute<R: ~Copyable>(
        named name: RawSpan,
        in namespace: FreeBSDExtattrNamespace,
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try InternalFS.withExtendedAttributeRetrying(
                querySize: { () throws(LowLevelError) in
                    try extendedAttributeSize(for: cName, in: namespace)
                },
                readInto: { buffer throws(LowLevelError) in
                    try readExtendedAttribute(named: cName, in: namespace, into: buffer)
                },
                body
            )
        }
    }

}

#endif
