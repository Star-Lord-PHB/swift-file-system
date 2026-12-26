#if os(Linux) || os(Android)

import PlatformCLib



extension UnsafeSystemHandle {

    /// Queries the size in bytes of the named extended attribute.
    ///
    /// - Parameter name: A NUL-terminated C string naming the extended attribute, including its namespace prefix
    ///   (such as `user.foo`).
    /// - Returns: The size of the attribute value in bytes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/extendedAttributeNotFound`` (`ENODATA`) if the
    ///   attribute doesn't exist. On Linux, an `O_PATH` descriptor fails with `EBADF` (on Android, Bionic falls back
    ///   through `/proc/self/fd`).
    ///
    /// - Seealso: [fgetxattr(2)][linux-getxattr]
    ///
    /// [linux-getxattr]: https://man7.org/linux/man-pages/man2/getxattr.2.html
    public func extendedAttributeSize(for name: UnsafePointer<CChar>) throws(LowLevelError) -> Int {
        let size = fgetxattr(unsafeRawHandle, name, nil, 0)
        guard size >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
        }
        return size
    }

    /// Queries the size in bytes of the named extended attribute.
    ///
    /// - Parameter name: The attribute name as raw bytes, including its namespace prefix and containing no NUL byte.
    /// - Returns: The size of the attribute value in bytes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` if `name` contains a NUL byte, or
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENODATA`) if the attribute doesn't exist.
    ///
    /// - Seealso: [fgetxattr(2)][linux-getxattr]
    ///
    /// [linux-getxattr]: https://man7.org/linux/man-pages/man2/getxattr.2.html
    public func extendedAttributeSize(for name: RawSpan) throws(LowLevelError) -> Int {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try extendedAttributeSize(for: cName)
        }
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute, including its namespace prefix.
    ///   - buffer: The buffer to receive the attribute bytes.
    /// - Returns: The number of bytes read into `buffer`.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/insufficientBuffer`` (`ERANGE`, or without a system
    ///   error code when `buffer` is empty and the attribute is non-empty) if `buffer` is too small, or
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENODATA`) if the attribute doesn't exist.
    ///
    /// Unlike raw `fgetxattr`, passing an empty buffer doesn't return the attribute's size when the attribute is
    /// non-empty; use `extendedAttributeSize(for:)` to query the size.
    ///
    /// - Seealso: [fgetxattr(2)][linux-getxattr]
    ///
    /// [linux-getxattr]: https://man7.org/linux/man-pages/man2/getxattr.2.html
    public func readExtendedAttribute(
        named name: UnsafePointer<CChar>,
        into buffer: UnsafeMutableRawBufferPointer
    ) throws(LowLevelError) -> Int {
        guard buffer.count > 0 else {
            let size = fgetxattr(unsafeRawHandle, name, nil, 0)
            guard size >= 0 else {
                let error = LowLevelError.fromLastError() ?? .unknown
                throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
            }
            if size == 0 {
                return 0
            }
            throw .init(kind: .insufficientBuffer)
        }
        let bytesRead = fgetxattr(unsafeRawHandle, name, buffer.baseAddress, buffer.count)
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            switch error.systemCode {
                case .noDataAvailable: throw error.overridingKind(.extendedAttributeNotFound)
                case .resultTooLarge: throw error.overridingKind(.insufficientBuffer)
                default: throw error
            }
        }
        return bytesRead
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, including its namespace prefix and containing no NUL byte.
    ///   - buffer: The buffer to receive the attribute bytes.
    /// - Returns: The number of bytes read into `buffer`.
    ///
    /// - Seealso: [fgetxattr(2)][linux-getxattr]
    ///
    /// [linux-getxattr]: https://man7.org/linux/man-pages/man2/getxattr.2.html
    @_lifetime(buffer: copy buffer)
    public func readExtendedAttribute(
        named name: RawSpan,
        into buffer: inout MutableRawSpan
    ) throws(LowLevelError) -> Int {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
                try readExtendedAttribute(named: cName, into: ptr)
            }
        }
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, including its namespace prefix and containing no NUL byte.
    ///   - buffer: The buffer to receive the attribute bytes.
    /// - Returns: The number of bytes read into `buffer`.
    ///
    /// - Seealso: [fgetxattr(2)][linux-getxattr]
    ///
    /// [linux-getxattr]: https://man7.org/linux/man-pages/man2/getxattr.2.html
    public func readExtendedAttribute(
        named name: RawSpan,
        into buffer: consuming MutableRawSpan
    ) throws(LowLevelError) -> Int {
        try readExtendedAttribute(named: name, into: &buffer)
    }

    /// Sets the value of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute, including its namespace prefix.
    ///   - value: The bytes to store. Empty values are allowed.
    ///   - flags: Native Linux xattr set flags, such as ``LinuxXattrSetFlags/create`` or ``LinuxXattrSetFlags/replace``.
    ///
    /// - Seealso: [fsetxattr(2)][linux-setxattr]
    ///
    /// [linux-setxattr]: https://man7.org/linux/man-pages/man2/setxattr.2.html
    public func setExtendedAttribute(
        named name: UnsafePointer<CChar>,
        value: UnsafeRawBufferPointer,
        flags: LinuxXattrSetFlags = []
    ) throws(LowLevelError) {
        var placeholder = 0 as UInt8
        let result = withUnsafeBytes(of: &placeholder) { placeholderPtr in
            fsetxattr(
                unsafeRawHandle,
                name,
                value.baseAddress ?? placeholderPtr.baseAddress!,
                value.count,
                flags.rawValue
            )
        }
        guard result == 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
        }
    }

    /// Sets the value of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, including its namespace prefix and containing no NUL byte.
    ///   - value: The bytes to store. Empty values are allowed.
    ///   - flags: Native Linux xattr set flags, such as ``LinuxXattrSetFlags/create`` or ``LinuxXattrSetFlags/replace``.
    ///
    /// - Seealso: [fsetxattr(2)][linux-setxattr]
    ///
    /// [linux-setxattr]: https://man7.org/linux/man-pages/man2/setxattr.2.html
    public func setExtendedAttribute(
        named name: RawSpan,
        value: RawSpan,
        flags: LinuxXattrSetFlags = []
    ) throws(LowLevelError) {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try setExtendedAttribute(named: cName, value: valuePtr, flags: flags)
            }
        }
    }

    /// Removes the named extended attribute.
    ///
    /// - Parameter name: A NUL-terminated C string naming the extended attribute, including its namespace prefix.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/extendedAttributeNotFound`` (`ENODATA`) if the
    ///   attribute doesn't exist.
    ///
    /// - Seealso: [fremovexattr(2)][linux-removexattr]
    ///
    /// [linux-removexattr]: https://man7.org/linux/man-pages/man2/removexattr.2.html
    public func removeExtendedAttribute(named name: UnsafePointer<CChar>) throws(LowLevelError) {
        let result = fremovexattr(unsafeRawHandle, name)
        guard result == 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
        }
    }

    /// Removes the named extended attribute.
    ///
    /// - Parameter name: The attribute name as raw bytes, including its namespace prefix and containing no NUL byte.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` if `name` contains a NUL byte, or
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENODATA`) if the attribute doesn't exist.
    ///
    /// - Seealso: [fremovexattr(2)][linux-removexattr]
    ///
    /// [linux-removexattr]: https://man7.org/linux/man-pages/man2/removexattr.2.html
    public func removeExtendedAttribute(named name: RawSpan) throws(LowLevelError) {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try removeExtendedAttribute(named: cName)
        }
    }

    /// Queries the buffer size in bytes required to list all extended attribute names.
    ///
    /// - Returns: The size of the NUL-separated name list in bytes, or `0` if there are no extended attributes.
    ///
    /// - Seealso: [flistxattr(2)][linux-listxattr]
    ///
    /// [linux-listxattr]: https://man7.org/linux/man-pages/man2/listxattr.2.html
    public func extendedAttributeListSize() throws(LowLevelError) -> Int {
        let size = flistxattr(unsafeRawHandle, nil, 0)
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameter buffer: The buffer to receive the NUL-separated attribute names.
    /// - Returns: The number of bytes written into `buffer`. Parse the filled prefix with
    ///   ``PosixRawExtendedAttributeNameList/View/init(rawBytes:)``.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/insufficientBuffer`` (`ERANGE`, or without a system
    ///   error code when `buffer` is empty and extended attributes exist) if `buffer` is too small.
    ///
    /// Unlike raw `flistxattr`, passing an empty buffer doesn't return the list size when attributes exist; use
    /// `extendedAttributeListSize()` to query the size.
    ///
    /// - Seealso: [flistxattr(2)][linux-listxattr]
    ///
    /// [linux-listxattr]: https://man7.org/linux/man-pages/man2/listxattr.2.html
    public func listExtendedAttributes(into buffer: UnsafeMutableRawBufferPointer) throws(LowLevelError) -> Int {
        guard buffer.count > 0 else {
            let size = flistxattr(unsafeRawHandle, nil, 0)
            guard size >= 0 else {
                try LowLevelError.assertError()
            }
            if size == 0 {
                return 0
            }
            throw .init(kind: .insufficientBuffer)
        }
        let bytesRead = flistxattr(
            unsafeRawHandle,
            buffer.baseAddress?.assumingMemoryBound(to: CChar.self),
            buffer.count
        )
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .resultTooLarge ? error.overridingKind(.insufficientBuffer) : error
        }
        return bytesRead
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameter buffer: The buffer to receive the NUL-separated attribute names.
    /// - Returns: The number of bytes written into `buffer`. Parse the filled prefix with
    ///   ``PosixRawExtendedAttributeNameList/View/init(rawBytes:)``.
    ///
    /// - Seealso: [flistxattr(2)][linux-listxattr]
    ///
    /// [linux-listxattr]: https://man7.org/linux/man-pages/man2/listxattr.2.html
    @_lifetime(buffer: copy buffer)
    public func listExtendedAttributes(into buffer: inout MutableRawSpan) throws(LowLevelError) -> Int {
        try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
            try listExtendedAttributes(into: ptr)
        }
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameter buffer: The buffer to receive the NUL-separated attribute names.
    /// - Returns: The number of bytes written into `buffer`.
    ///
    /// - Seealso: [flistxattr(2)][linux-listxattr]
    ///
    /// [linux-listxattr]: https://man7.org/linux/man-pages/man2/listxattr.2.html
    public func listExtendedAttributes(into buffer: consuming MutableRawSpan) throws(LowLevelError) -> Int {
        try listExtendedAttributes(into: &buffer)
    }

    /// Lists all extended attribute names into a ``PosixRawExtendedAttributeNameList``.
    ///
    /// - Returns: A list owning the NUL-separated attribute names (empty if the item has none).
    ///
    /// Internally queries the required size and retries if the list grows between calls.
    ///
    /// - Seealso: [flistxattr(2)][linux-listxattr]
    ///
    /// [linux-listxattr]: https://man7.org/linux/man-pages/man2/listxattr.2.html
    public func listExtendedAttributes() throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        try InternalFS.listExtendedAttributesRetrying(
            querySize: { () throws(LowLevelError) in
                try extendedAttributeListSize()
            },
            readInto: { buffer throws(LowLevelError) in
                try listExtendedAttributes(into: buffer)
            }
        )
    }

    // Reads the named extended attribute into a temporary buffer (retrying on growth) and passes a `RawSpan?`
    // (`nil` if absent) to `body`.
    package func withExtendedAttribute<R: ~Copyable>(
        named name: RawSpan,
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try InternalFS.withExtendedAttributeRetrying(
                querySize: { () throws(LowLevelError) in
                    try extendedAttributeSize(for: cName)
                },
                readInto: { buffer throws(LowLevelError) in
                    try readExtendedAttribute(named: cName, into: buffer)
                },
                body
            )
        }
    }

}

#endif
