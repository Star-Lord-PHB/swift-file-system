#if os(FreeBSD)

import PlatformCLib
import SystemPackage



extension InternalFS {

    // Queries the size in bytes of the named extended attribute at `path`. FreeBSD hasn't been built or tested yet.
    package static func getExtendedAttributeSize(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let size = path.withPlatformString { pathPtr in
            followSymlink
                ? extattr_get_file(pathPtr, namespace.rawValue, name, nil, 0)
                : extattr_get_link(pathPtr, namespace.rawValue, name, nil, 0)
        }
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    // Reads the value of the named extended attribute at `path` into `buffer`. FreeBSD hasn't been built or tested yet.
    package static func readExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        namespace: FreeBSDExtattrNamespace,
        into buffer: UnsafeMutableRawBufferPointer,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        var placeholder = 0 as UInt8
        let bytesRead = withUnsafeMutableBytes(of: &placeholder) { placeholderPtr in
            path.withPlatformString { pathPtr in
                let ptr = buffer.baseAddress ?? placeholderPtr.baseAddress!
                return followSymlink
                    ? extattr_get_file(pathPtr, namespace.rawValue, name, ptr, buffer.count)
                    : extattr_get_link(pathPtr, namespace.rawValue, name, ptr, buffer.count)
            }
        }
        guard bytesRead >= 0 else {
            try LowLevelError.assertError()
        }
        return bytesRead
    }

    // Sets the value of the named extended attribute at `path`. FreeBSD hasn't been built or tested yet.
    package static func setExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        namespace: FreeBSDExtattrNamespace,
        value: UnsafeRawBufferPointer,
        followSymlink: Bool
    ) throws(LowLevelError) {
        var placeholder = 0 as UInt8
        let written = withUnsafeBytes(of: &placeholder) { placeholderPtr in
            path.withPlatformString { pathPtr in
                let ptr = value.baseAddress ?? placeholderPtr.baseAddress!
                return followSymlink
                    ? extattr_set_file(pathPtr, namespace.rawValue, name, ptr, value.count)
                    : extattr_set_link(pathPtr, namespace.rawValue, name, ptr, value.count)
            }
        }
        guard written >= 0 else {
            try LowLevelError.assertError()
        }
        guard written == value.count else {
            throw .unknown
        }
    }

    // Removes the named extended attribute at `path`. FreeBSD hasn't been built or tested yet.
    package static func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool
    ) throws(LowLevelError) {
        let result = path.withPlatformString { pathPtr in
            followSymlink
                ? extattr_delete_file(pathPtr, namespace.rawValue, name)
                : extattr_delete_link(pathPtr, namespace.rawValue, name)
        }
        guard result == 0 else {
            try LowLevelError.assertError()
        }
    }

    // Queries the buffer size in bytes required to list all extended attribute names at `path`.
    // FreeBSD hasn't been built or tested yet.
    package static func getExtendedAttributeListSize(
        forItemAt path: FilePath,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let size = path.withPlatformString { pathPtr in
            followSymlink
                ? extattr_list_file(pathPtr, namespace.rawValue, nil, 0)
                : extattr_list_link(pathPtr, namespace.rawValue, nil, 0)
        }
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    // Lists extended attribute names at `path` into `buffer` in a single system call.
    // FreeBSD hasn't been built or tested yet.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        namespace: FreeBSDExtattrNamespace,
        into buffer: UnsafeMutableRawBufferPointer,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        var placeholder = 0 as UInt8
        let bytesRead = withUnsafeMutableBytes(of: &placeholder) { placeholderPtr in
            path.withPlatformString { pathPtr in
                let ptr = buffer.baseAddress ?? placeholderPtr.baseAddress!
                return followSymlink
                    ? extattr_list_file(pathPtr, namespace.rawValue, ptr, buffer.count)
                    : extattr_list_link(pathPtr, namespace.rawValue, ptr, buffer.count)
            }
        }
        guard bytesRead >= 0 else {
            try LowLevelError.assertError()
        }
        return bytesRead
    }

    // Lists all extended attribute names at `path` into a `PosixRawExtendedAttributeNameList`, retrying on growth.
    // FreeBSD hasn't been built or tested yet.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool
    ) throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        try listExtendedAttributesRetrying(
            querySize: { () throws(LowLevelError) in
                try getExtendedAttributeListSize(forItemAt: path, namespace: namespace, followSymlink: followSymlink)
            },
            readInto: { buffer throws(LowLevelError) in
                try listExtendedAttributes(forItemAt: path, namespace: namespace, into: buffer, followSymlink: followSymlink)
            }
        )
    }

    // Queries the size in bytes of the named extended attribute at `path` using a `RawSpan` name.
    package static func getExtendedAttributeSize(
        forItemAt path: FilePath,
        name: RawSpan,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try getExtendedAttributeSize(
                forItemAt: path,
                name: cName,
                namespace: namespace,
                followSymlink: followSymlink
            )
        }
    }

    // Reads the value of the named extended attribute at `path` into a consuming `MutableRawSpan`.
    package static func readExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        namespace: FreeBSDExtattrNamespace,
        into buffer: consuming MutableRawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try buffer.withUnsafeMutableBytes { rawBuf throws(LowLevelError) in
                try readExtendedAttribute(
                    forItemAt: path,
                    name: cName,
                    namespace: namespace,
                    into: rawBuf,
                    followSymlink: followSymlink
                )
            }
        }
    }

    // Sets the value of the named extended attribute at `path` using `RawSpan` name and value.
    package static func setExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        namespace: FreeBSDExtattrNamespace,
        value: RawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try setExtendedAttribute(
                    forItemAt: path,
                    name: cName,
                    namespace: namespace,
                    value: valuePtr,
                    followSymlink: followSymlink
                )
            }
        }
    }

    // Removes the named extended attribute at `path` using a `RawSpan` name.
    package static func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool
    ) throws(LowLevelError) {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try removeExtendedAttribute(
                forItemAt: path,
                name: cName,
                namespace: namespace,
                followSymlink: followSymlink
            )
        }
    }

    // Lists extended attribute names at `path` into a consuming `MutableRawSpan` in a single system call.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        namespace: FreeBSDExtattrNamespace,
        into buffer: consuming MutableRawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try buffer.withUnsafeMutableBytes { rawBuf throws(LowLevelError) in
            try listExtendedAttributes(
                forItemAt: path,
                namespace: namespace,
                into: rawBuf,
                followSymlink: followSymlink
            )
        }
    }

    // Reads the named extended attribute at `path` into a temporary buffer (retrying on growth) and passes a
    // `RawSpan?` (`nil` if absent) to `body`.
    package static func withExtendedAttribute<R: ~Copyable>(
        forItemAt path: FilePath,
        name: RawSpan,
        namespace: FreeBSDExtattrNamespace,
        followSymlink: Bool,
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try withExtendedAttributeRetrying(
                querySize: { () throws(LowLevelError) in
                    try getExtendedAttributeSize(
                        forItemAt: path,
                        name: cName,
                        namespace: namespace,
                        followSymlink: followSymlink
                    )
                },
                readInto: { buffer throws(LowLevelError) in
                    try readExtendedAttribute(
                        forItemAt: path,
                        name: cName,
                        namespace: namespace,
                        into: buffer,
                        followSymlink: followSymlink
                    )
                },
                body
            )
        }
    }

}

#endif
