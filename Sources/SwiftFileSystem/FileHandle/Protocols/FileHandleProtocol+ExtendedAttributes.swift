import FileSystemCore



extension FileHandleProtocol where Self: ~Copyable & ~Escapable, Self: SystemHandleSupportedFileHandleProtocol {

    /// Gets the value of an extended attribute of the item referred to by this handle.
    /// - Parameter name: The name of the extended attribute.
    /// - Returns: The attribute value as a ``ByteBuffer``, or `nil` if the attribute does not exist on the item.
    ///
    /// - Note: On OpenBSD and on file systems that do not support extended attributes, this method throws a
    ///         ``PlatformError`` with kind ``PlatformErrorKind/unsupported``.
    public func extendedAttribute(
        named name: PlatformExtendedAttributeName
    ) throws(PlatformError) -> ByteBuffer? {

        #if canImport(WinSDK)
        try catchLowLevelError(operation: .fetchExtendedAttribute(openedPath: path, attributeName: name)) { () throws(LowLevelError) in
            try name.validateWindowsName()
        }
        #endif

        return try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readExtendedAttrs,
            operation: .fetchExtendedAttribute(openedPath: path, attributeName: name)
        ) { handle throws(LowLevelError) in
            try Self.readSingleExtendedAttribute(from: handle, name: name)
        }

    }


    /// Reads the value of an extended attribute of the item referred to by this handle into a temporary buffer and
    /// passes it to a closure.
    /// - Parameters:
    ///   - name: The name of the extended attribute.
    ///   - body: A closure that receives a `RawSpan` of the attribute value, or `nil` if the attribute does not
    ///           exist on the item. The span is valid only for the duration of the closure call.
    /// - Returns: The value returned by `body`.
    ///
    /// This method manages buffer sizing and retrying internally, avoiding heap allocation when the attribute value
    /// is small. `body` is called once if reading succeeds (with `nil` when the attribute is absent), and is not
    /// called if the file system operation fails.
    ///
    /// Errors from the file system operation are thrown as ``PlatformError``; errors thrown by `body` are
    /// propagated unchanged.
    ///
    /// - Note: On OpenBSD and on file systems that do not support extended attributes, this method throws a
    ///         ``PlatformError`` with kind ``PlatformErrorKind/unsupported`` without invoking `body`.
    public func withExtendedAttribute<R: ~Copyable>(
        named name: PlatformExtendedAttributeName,
        _ body: (RawSpan?) throws -> R
    ) throws -> R {

        #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD) || canImport(WinSDK)

        #if canImport(WinSDK)
        try catchLowLevelError(operation: .fetchExtendedAttribute(openedPath: path, attributeName: name)) { () throws(LowLevelError) in
            try name.validateWindowsName()
        }
        #endif

        let bodyResult = try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readExtendedAttrs,
            operation: .fetchExtendedAttribute(openedPath: path, attributeName: name)
        ) { handle throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android)

            return try handle.withExtendedAttribute(named: name.rawBytes) { span in
                Result { try body(span) }
            }

            #elseif os(FreeBSD)

            return try handle.withExtendedAttribute(named: name.rawBytes, in: name.freebsdNamespace) { span in
                Result { try body(span) }
            }

            #elseif canImport(WinSDK)

            return try handle.withExtendedAttributesList { listView in
                Result {
                    if let entry = listView.first(where: { name.matchesWindowsName($0.name) }) {
                        return try body(entry.value)
                    }
                    return try body(nil)
                }
            }

            #endif

        }

        return try bodyResult.get()

        #else

        throw PlatformError(lowLevelError: .init(kind: .unsupported), operation: .fetchExtendedAttribute(openedPath: path, attributeName: name))

        #endif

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
    public func setExtendedAttribute(
        named name: PlatformExtendedAttributeName,
        value: RawSpan
    ) throws(PlatformError) {

        #if canImport(WinSDK)
        try catchLowLevelError(operation: .setExtendedAttribute(openedPath: path, attributeName: name)) { () throws(LowLevelError) in
            try name.validateWindowsName()
            guard value.byteCount > 0 else {
                throw .init(kind: .unsupported)
            }
        }
        #endif

        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .writeExtendedAttrs,
            operation: .setExtendedAttribute(openedPath: path, attributeName: name)
        ) { handle throws(LowLevelError) in
            #if canImport(Darwin) || os(Linux) || os(Android)
            try handle.setExtendedAttribute(named: name.rawBytes, value: value)
            #elseif os(FreeBSD)
            try handle.setExtendedAttribute(named: name.rawBytes, in: name.freebsdNamespace, value: value)
            #elseif canImport(WinSDK)
            var list = WindowsRawExtendedAttributeList()
            try list.append(name: name.rawBytes, value: value)
            try handle.setExtendedAttributes(list)
            #else
            throw .init(kind: .unsupported)
            #endif
        }

    }


    /// Sets the value of an extended attribute of the item referred to by this handle, creating or replacing it.
    /// - Parameters:
    ///   - name: The name of the extended attribute.
    ///   - value: The bytes to store for the attribute.
    public func setExtendedAttribute(
        named name: PlatformExtendedAttributeName,
        value: ByteBuffer
    ) throws(PlatformError) {
        try setExtendedAttribute(named: name, value: value.bytes)
    }


    /// Removes an extended attribute from the item referred to by this handle.
    /// - Parameter name: The name of the extended attribute to remove.
    ///
    /// If the named attribute does not exist on the item, this method succeeds without throwing. Other errors
    /// (such as permission denial or an unsupported file system) are still thrown.
    public func removeExtendedAttribute(
        named name: PlatformExtendedAttributeName
    ) throws(PlatformError) {

        #if canImport(WinSDK)
        try catchLowLevelError(operation: .removeExtendedAttribute(openedPath: path, attributeName: name)) { () throws(LowLevelError) in
            try name.validateWindowsName()
        }
        #endif

        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .writeExtendedAttrs,
            operation: .removeExtendedAttribute(openedPath: path, attributeName: name)
        ) { handle throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android)

            do throws(LowLevelError) {
                try handle.removeExtendedAttribute(named: name.rawBytes)
            } catch where error.kind == .extendedAttributeNotFound {
                return
            }

            #elseif os(FreeBSD)

            do throws(LowLevelError) {
                try handle.removeExtendedAttribute(named: name.rawBytes, in: name.freebsdNamespace)
            } catch where error.kind == .extendedAttributeNotFound {
                return
            }

            #elseif canImport(WinSDK)

            var list = WindowsRawExtendedAttributeList()
            try list.appendDeletion(for: name.rawBytes)
            try handle.setExtendedAttributes(list)

            #else

            throw .init(kind: .unsupported)

            #endif

        }

    }


    /// Lists the names of extended attributes on the item referred to by this handle.
    /// - Parameter scope: Which extended attributes to include. Defaults to ``ExtendedAttributeScope/user``.
    /// - Returns: The extended attribute names matching `scope`.
    public func extendedAttributeNames(
        scope: ExtendedAttributeScope = .user
    ) throws(PlatformError) -> [PlatformExtendedAttributeName] {
        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readExtendedAttrs,
            operation: .listExtendedAttributeNames(openedPath: path, scope: scope)
        ) { handle throws(LowLevelError) in
            try Self.listExtendedAttributeNames(from: handle, scope: scope)
        }
    }


    /// Reads all extended attributes matching `scope` from the item referred to by this handle.
    /// - Parameter scope: Which extended attributes to include. Defaults to ``ExtendedAttributeScope/user``.
    /// - Returns: A dictionary mapping each attribute name to its value. Attributes removed concurrently
    ///            between listing and reading are omitted.
    public func extendedAttributes(
        scope: ExtendedAttributeScope = .user
    ) throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {

        try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readExtendedAttrs,
            operation: .fetchExtendedAttributes(openedPath: path, scope: scope)
        ) { handle throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

            let names = try Self.listExtendedAttributeNames(from: handle, scope: scope)
            var result = [PlatformExtendedAttributeName: ByteBuffer]()
            result.reserveCapacity(names.count)
            for name in names {
                if let value = try Self.readSingleExtendedAttribute(from: handle, name: name) {
                    result[name] = value
                }
            }
            return result

            #elseif canImport(WinSDK)

            let list = try handle.extendedAttributes()
            var result = [PlatformExtendedAttributeName: ByteBuffer]()
            list.forEach { entry in
                let entryName = PlatformExtendedAttributeName(rawBytes: entry.name)
                result[entryName] = ByteBuffer(entry.value)
            }
            return result

            #else

            throw .init(kind: .unsupported)

            #endif

        }

    }


    /// Reads a specified set of extended attributes from the item referred to by this handle.
    /// - Parameter names: The extended attribute names to read.
    /// - Returns: A dictionary containing the values for attributes that exist on the item; missing attributes
    ///            are omitted.
    ///
    /// When `names` is empty, returns an empty dictionary without querying the file system (except on platforms
    /// without extended attribute support, such as OpenBSD, which still throw ``PlatformErrorKind/unsupported``).
    public func extendedAttributes(
        named names: some Sequence<PlatformExtendedAttributeName>
    ) throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {

        #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

        return try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readExtendedAttrs,
            operation: .fetchExtendedAttributes(openedPath: path)
        ) { handle throws(LowLevelError) in
            var seen = Set<PlatformExtendedAttributeName>()
            var result = [PlatformExtendedAttributeName: ByteBuffer]()
            for name in names {
                guard seen.insert(name).inserted else { continue }
                if let value = try Self.readSingleExtendedAttribute(from: handle, name: name) {
                    result[name] = value
                }
            }
            return result
        }

        #elseif canImport(WinSDK)

        var iterator = names.makeIterator()
        guard let first = iterator.next() else {
            return [:]
        }
        let requested = try catchLowLevelError(operation: .fetchExtendedAttributes(openedPath: path)) { () throws(LowLevelError) in
            var result = Set<PlatformExtendedAttributeName>()
            try first.validateWindowsName()
            result.insert(first)
            while let name = iterator.next() {
                try name.validateWindowsName()
                result.insert(name)
            }
            return result
        }

        return try withUnsafeSystemHandleForMetadata(
            requiringWindowsAccess: .readExtendedAttrs,
            operation: .fetchExtendedAttributes(openedPath: path)
        ) { handle throws(LowLevelError) in
            let list = try handle.extendedAttributes()
            var result = [PlatformExtendedAttributeName: ByteBuffer]()
            list.forEach { entry in
                let entryName = PlatformExtendedAttributeName(rawBytes: entry.name)
                if requested.contains(entryName) {
                    result[entryName] = ByteBuffer(entry.value)
                }
            }
            return result
        }

        #else

        throw .init(lowLevelError: .init(kind: .unsupported), operation: .fetchExtendedAttributes(openedPath: path))

        #endif

    }

}



extension FileHandleProtocol where Self: ~Copyable & ~Escapable, Self: SystemHandleSupportedFileHandleProtocol {

    // Reads a single extended attribute value from `handle`, returning `nil` if absent.
    private static func readSingleExtendedAttribute(
        from handle: borrowing UnsafeSystemHandle,
        name: PlatformExtendedAttributeName
    ) throws(LowLevelError) -> ByteBuffer? {

        #if canImport(Darwin) || os(Linux) || os(Android)

        return try InternalFS.readExtendedAttributeRetrying(
            querySize: { () throws(LowLevelError) in
                try handle.extendedAttributeSize(for: name.rawBytes)
            },
            readInto: { buffer throws(LowLevelError) in
                try handle.readExtendedAttribute(named: name.rawBytes, into: buffer)
            }
        )

        #elseif os(FreeBSD)

        return try InternalFS.readExtendedAttributeRetrying(
            querySize: { () throws(LowLevelError) in
                try handle.extendedAttributeSize(for: name.rawBytes, in: name.freebsdNamespace)
            },
            readInto: { buffer throws(LowLevelError) in
                try handle.readExtendedAttribute(named: name.rawBytes, in: name.freebsdNamespace, into: buffer)
            }
        )

        #elseif canImport(WinSDK)

        try name.validateWindowsName()
        let list = try handle.extendedAttributes()
        if let entry = list.first(where: { name.matchesWindowsName($0.name) }) {
            return ByteBuffer(entry.value)
        }
        return nil

        #else

        throw .init(kind: .unsupported)

        #endif

    }


    // Lists extended attribute names from `handle` filtered by `scope`.
    private static func listExtendedAttributeNames(
        from handle: borrowing UnsafeSystemHandle,
        scope: ExtendedAttributeScope
    ) throws(LowLevelError) -> [PlatformExtendedAttributeName] {

        #if canImport(Darwin)

        let list = try handle.listExtendedAttributes()
        return list.map { PlatformExtendedAttributeName(rawBytes: $0) }

        #elseif os(Linux) || os(Android)

        let list = try handle.listExtendedAttributes()
        switch scope {
            case .user:
                return list.compactMap { rawName in
                    let candidate = PlatformExtendedAttributeName(rawBytes: rawName)
                    return candidate.isLinuxUserNamespace ? candidate : nil
                }
            case .all:
                return list.map { PlatformExtendedAttributeName(rawBytes: $0) }
        }

        #elseif os(FreeBSD)

        var names = [PlatformExtendedAttributeName]()

        let userList = try handle.listExtendedAttributes(in: .user)
        userList.forEach { rawName in
            names.append(PlatformExtendedAttributeName(rawBytes: rawName, freebsdNamespace: .user))
        }

        if scope == .all {
            do throws(LowLevelError) {
                let systemList = try handle.listExtendedAttributes(in: .system)
                systemList.forEach { rawName in
                    names.append(PlatformExtendedAttributeName(rawBytes: rawName, freebsdNamespace: .system))
                }
            } catch where error.kind == .permissionDenied {
                // Non-privileged processes cannot list the system namespace; mirror Linux `flistxattr` by omitting it.
            }
        }

        return names

        #elseif canImport(WinSDK)

        let list = try handle.extendedAttributes()
        return list.map { PlatformExtendedAttributeName(rawBytes: $0.name) }

        #else

        throw .init(kind: .unsupported)

        #endif

    }

}
