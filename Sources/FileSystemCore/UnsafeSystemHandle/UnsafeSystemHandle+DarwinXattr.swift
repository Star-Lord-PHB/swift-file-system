#if canImport(Darwin)

import PlatformCLib



extension UnsafeSystemHandle {

    /// Queries the size in bytes of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The size of the attribute value in bytes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the
    ///   attribute doesn't exist.
    ///
    /// - Seealso: [fgetxattr(2)][darwin-getxattr]
    ///
    /// [darwin-getxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getxattr.2.html
    public func extendedAttributeSize(
        for name: UnsafePointer<CChar>,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        let size = fgetxattr(unsafeRawHandle, name, nil, 0, position, options.rawValue)
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    /// Queries the size in bytes of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The size of the attribute value in bytes.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` if `name` contains a NUL byte, or
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the attribute doesn't exist.
    ///
    /// - Seealso: [fgetxattr(2)][darwin-getxattr]
    ///
    /// [darwin-getxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getxattr.2.html
    public func extendedAttributeSize(
        for name: RawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try extendedAttributeSize(for: cName, position: position, options: options)
        }
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - buffer: The buffer to receive the attribute bytes.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The number of bytes read into `buffer`.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/insufficientBuffer`` (`ERANGE`, or without a system
    ///   error code when `buffer` is empty and the attribute is non-empty) if `buffer` is too small, or
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the attribute doesn't exist.
    ///
    /// Unlike raw `fgetxattr`, passing an empty buffer doesn't return the attribute's size when the attribute is
    /// non-empty; use `extendedAttributeSize(for:position:options:)` to query the size.
    ///
    /// - Seealso: [fgetxattr(2)][darwin-getxattr]
    ///
    /// [darwin-getxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getxattr.2.html
    public func readExtendedAttribute(
        named name: UnsafePointer<CChar>,
        into buffer: UnsafeMutableRawBufferPointer,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        // XNU treats `size == 0` as a size query even with a non-null pointer. Check the actual size so an empty
        // buffer never claims to have written bytes into zero capacity.
        guard buffer.count > 0 else {
            let size = fgetxattr(unsafeRawHandle, name, nil, 0, position, options.rawValue)
            guard size >= 0 else {
                try LowLevelError.assertError()
            }
            if size == 0 {
                return 0
            }
            throw .init(kind: .insufficientBuffer)
        }
        let bytesRead = fgetxattr(
            unsafeRawHandle,
            name,
            buffer.baseAddress,
            buffer.count,
            position,
            options.rawValue
        )
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .resultTooLarge ? error.overridingKind(.insufficientBuffer) : error
        }
        return bytesRead
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - buffer: The buffer to receive the attribute bytes.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The number of bytes read into `buffer`.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/insufficientBuffer`` (`ERANGE`, or without a system
    ///   error code when `buffer` is empty and the attribute is non-empty) if `buffer` is too small,
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the attribute doesn't exist, or
    ///   ``PlatformErrorKind/invalidInput`` if `name` contains a NUL byte.
    ///
    /// - Seealso: [fgetxattr(2)][darwin-getxattr]
    ///
    /// [darwin-getxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getxattr.2.html
    @_lifetime(buffer: copy buffer)
    public func readExtendedAttribute(
        named name: RawSpan,
        into buffer: inout MutableRawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
                try readExtendedAttribute(named: cName, into: ptr, position: position, options: options)
            }
        }
    }

    /// Reads the value of the named extended attribute into `buffer`.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - buffer: The buffer to receive the attribute bytes.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The number of bytes read into `buffer`.
    ///
    /// - Seealso: [fgetxattr(2)][darwin-getxattr]
    ///
    /// [darwin-getxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getxattr.2.html
    public func readExtendedAttribute(
        named name: RawSpan,
        into buffer: consuming MutableRawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        try readExtendedAttribute(named: name, into: &buffer, position: position, options: options)
    }

    /// Sets the value of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - value: The bytes to store. Empty values are allowed.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options, such as ``DarwinXattrOptions/create`` or ``DarwinXattrOptions/replace``.
    ///
    /// - Seealso: [fsetxattr(2)][darwin-setxattr]
    ///
    /// [darwin-setxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/setxattr.2.html
    public func setExtendedAttribute(
        named name: UnsafePointer<CChar>,
        value: UnsafeRawBufferPointer,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) {
        var placeholder = 0 as UInt8
        let result = withUnsafeBytes(of: &placeholder) { placeholderPtr in
            fsetxattr(
                unsafeRawHandle,
                name,
                value.baseAddress ?? placeholderPtr.baseAddress!,
                value.count,
                position,
                options.rawValue
            )
        }
        guard result == 0 else {
            try LowLevelError.assertError()
        }
    }

    /// Sets the value of the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - value: The bytes to store. Empty values are allowed.
    ///   - position: The byte offset within the attribute. Must be `0` except for `com.apple.ResourceFork`.
    ///   - options: Native Darwin xattr options, such as ``DarwinXattrOptions/create`` or ``DarwinXattrOptions/replace``.
    ///
    /// - Seealso: [fsetxattr(2)][darwin-setxattr]
    ///
    /// [darwin-setxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/setxattr.2.html
    public func setExtendedAttribute(
        named name: RawSpan,
        value: RawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try setExtendedAttribute(named: cName, value: valuePtr, position: position, options: options)
            }
        }
    }

    /// Removes the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: A NUL-terminated C string naming the extended attribute.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the
    ///   attribute doesn't exist.
    ///
    /// - Seealso: [fremovexattr(2)][darwin-removexattr]
    ///
    /// [darwin-removexattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/removexattr.2.html
    public func removeExtendedAttribute(
        named name: UnsafePointer<CChar>,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) {
        let result = fremovexattr(unsafeRawHandle, name, options.rawValue)
        guard result == 0 else {
            try LowLevelError.assertError()
        }
    }

    /// Removes the named extended attribute.
    ///
    /// - Parameters:
    ///   - name: The attribute name as raw bytes, containing no NUL byte.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/invalidInput`` if `name` contains a NUL byte, or
    ///   ``PlatformErrorKind/extendedAttributeNotFound`` (`ENOATTR`) if the attribute doesn't exist.
    ///
    /// - Seealso: [fremovexattr(2)][darwin-removexattr]
    ///
    /// [darwin-removexattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/removexattr.2.html
    public func removeExtendedAttribute(
        named name: RawSpan,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try removeExtendedAttribute(named: cName, options: options)
        }
    }

    /// Queries the buffer size in bytes required to list all extended attribute names.
    ///
    /// - Parameter options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The size of the NUL-separated name list in bytes, or `0` if there are no extended attributes.
    ///
    /// - Seealso: [flistxattr(2)][darwin-listxattr]
    ///
    /// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
    public func extendedAttributeListSize(
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        let size = flistxattr(unsafeRawHandle, nil, 0, options.rawValue)
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameters:
    ///   - buffer: The buffer to receive the NUL-separated attribute names.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The number of bytes written into `buffer`. Parse the filled prefix with
    ///   ``PosixRawExtendedAttributeNameList/View/init(rawBytes:)``.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/insufficientBuffer`` (`ERANGE`, or without a system
    ///   error code when `buffer` is empty and extended attributes exist) if `buffer` is too small.
    ///
    /// Unlike raw `flistxattr`, passing an empty buffer doesn't return the list size when attributes exist; use
    /// `extendedAttributeListSize(options:)` to query the size.
    ///
    /// - Seealso: [flistxattr(2)][darwin-listxattr]
    ///
    /// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
    public func listExtendedAttributes(
        into buffer: UnsafeMutableRawBufferPointer,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        // XNU treats `size == 0` as a size query even with a non-null pointer.
        guard buffer.count > 0 else {
            let size = flistxattr(unsafeRawHandle, nil, 0, options.rawValue)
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
            buffer.count,
            options.rawValue
        )
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .resultTooLarge ? error.overridingKind(.insufficientBuffer) : error
        }
        return bytesRead
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameters:
    ///   - buffer: The buffer to receive the NUL-separated attribute names.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The number of bytes written into `buffer`. Parse the filled prefix with
    ///   ``PosixRawExtendedAttributeNameList/View/init(rawBytes:)``.
    /// - Throws: ``LowLevelError`` with kind ``PlatformErrorKind/insufficientBuffer`` (`ERANGE`, or without a system
    ///   error code when `buffer` is empty and extended attributes exist) if `buffer` is too small.
    ///
    /// - Seealso: [flistxattr(2)][darwin-listxattr]
    ///
    /// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
    @_lifetime(buffer: copy buffer)
    public func listExtendedAttributes(
        into buffer: inout MutableRawSpan,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        try buffer.withUnsafeMutableBytes { ptr throws(LowLevelError) in
            try listExtendedAttributes(into: ptr, options: options)
        }
    }

    /// Lists extended attribute names into `buffer` in a single system call.
    ///
    /// - Parameters:
    ///   - buffer: The buffer to receive the NUL-separated attribute names.
    ///   - options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: The number of bytes written into `buffer`.
    ///
    /// - Seealso: [flistxattr(2)][darwin-listxattr]
    ///
    /// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
    public func listExtendedAttributes(
        into buffer: consuming MutableRawSpan,
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> Int {
        try listExtendedAttributes(into: &buffer, options: options)
    }

    /// Lists all extended attribute names into a ``PosixRawExtendedAttributeNameList``.
    ///
    /// - Parameter options: Native Darwin xattr options. Defaults to empty.
    /// - Returns: A list owning the NUL-separated attribute names (empty if the item has none).
    ///
    /// Internally queries the required size and retries if the list grows between calls.
    ///
    /// - Seealso: [flistxattr(2)][darwin-listxattr]
    ///
    /// [darwin-listxattr]: https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/listxattr.2.html
    public func listExtendedAttributes(
        options: DarwinXattrOptions = []
    ) throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        try InternalFS.listExtendedAttributesRetrying(
            querySize: { () throws(LowLevelError) in
                try extendedAttributeListSize(options: options)
            },
            readInto: { buffer throws(LowLevelError) in
                try listExtendedAttributes(into: buffer, options: options)
            }
        )
    }

    // Reads the named extended attribute into a temporary buffer (retrying on growth) and passes a `RawSpan?`
    // (`nil` if absent) to `body`.
    package func withExtendedAttribute<R: ~Copyable>(
        named name: RawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {
        try InternalFS.withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try InternalFS.withExtendedAttributeRetrying(
                querySize: { () throws(LowLevelError) in
                    try extendedAttributeSize(for: cName, position: position, options: options)
                },
                readInto: { buffer throws(LowLevelError) in
                    try readExtendedAttribute(named: cName, into: buffer, position: position, options: options)
                },
                body
            )
        }
    }

}

#endif
