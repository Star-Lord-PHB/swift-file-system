#if os(Linux) || os(Android)

import PlatformCLib
import SystemPackage



extension InternalFS {

    // Queries the size in bytes of the named extended attribute at `path`.
    package static func getExtendedAttributeSize(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let size = path.withPlatformString { pathPtr in
            followSymlink ? getxattr(pathPtr, name, nil, 0) : lgetxattr(pathPtr, name, nil, 0)
        }
        guard size >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
        }
        return size
    }

    // Reads the value of the named extended attribute at `path` into `buffer`.
    package static func readExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        into buffer: UnsafeMutableRawBufferPointer,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        guard buffer.count > 0 else {
            let size = path.withPlatformString { pathPtr in
                followSymlink ? getxattr(pathPtr, name, nil, 0) : lgetxattr(pathPtr, name, nil, 0)
            }
            guard size >= 0 else {
                let error = LowLevelError.fromLastError() ?? .unknown
                throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
            }
            if size == 0 {
                return 0
            }
            throw .init(kind: .insufficientBuffer)
        }
        let bytesRead = path.withPlatformString { pathPtr in
            followSymlink
                ? getxattr(pathPtr, name, buffer.baseAddress, buffer.count)
                : lgetxattr(pathPtr, name, buffer.baseAddress, buffer.count)
        }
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

    // Sets the value of the named extended attribute at `path`.
    package static func setExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        value: UnsafeRawBufferPointer,
        flags: LinuxXattrSetFlags = [],
        followSymlink: Bool
    ) throws(LowLevelError) {
        var placeholder = 0 as UInt8
        let result = withUnsafeBytes(of: &placeholder) { placeholderPtr in
            path.withPlatformString { pathPtr in
                let ptr = value.baseAddress ?? placeholderPtr.baseAddress!
                return followSymlink
                    ? setxattr(pathPtr, name, ptr, value.count, flags.rawValue)
                    : lsetxattr(pathPtr, name, ptr, value.count, flags.rawValue)
            }
        }
        guard result == 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
        }
    }

    // Removes the named extended attribute at `path`.
    package static func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        followSymlink: Bool
    ) throws(LowLevelError) {
        let result = path.withPlatformString { pathPtr in
            followSymlink ? removexattr(pathPtr, name) : lremovexattr(pathPtr, name)
        }
        guard result == 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .noDataAvailable ? error.overridingKind(.extendedAttributeNotFound) : error
        }
    }

    // Queries the buffer size in bytes required to list all extended attribute names at `path`.
    package static func getExtendedAttributeListSize(
        forItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let size = path.withPlatformString { pathPtr in
            followSymlink ? listxattr(pathPtr, nil, 0) : llistxattr(pathPtr, nil, 0)
        }
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    // Lists extended attribute names at `path` into `buffer` in a single system call.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        into buffer: UnsafeMutableRawBufferPointer,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        guard buffer.count > 0 else {
            let size = path.withPlatformString { pathPtr in
                followSymlink ? listxattr(pathPtr, nil, 0) : llistxattr(pathPtr, nil, 0)
            }
            guard size >= 0 else {
                try LowLevelError.assertError()
            }
            if size == 0 {
                return 0
            }
            throw .init(kind: .insufficientBuffer)
        }
        let bytesRead = path.withPlatformString { pathPtr in
            let charPtr = buffer.baseAddress?.assumingMemoryBound(to: CChar.self)
            return followSymlink
                ? listxattr(pathPtr, charPtr, buffer.count)
                : llistxattr(pathPtr, charPtr, buffer.count)
        }
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .resultTooLarge ? error.overridingKind(.insufficientBuffer) : error
        }
        return bytesRead
    }

    // Lists all extended attribute names at `path` into a `PosixRawExtendedAttributeNameList`, retrying on growth.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        followSymlink: Bool
    ) throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        try listExtendedAttributesRetrying(
            querySize: { () throws(LowLevelError) in
                try getExtendedAttributeListSize(forItemAt: path, followSymlink: followSymlink)
            },
            readInto: { buffer throws(LowLevelError) in
                try listExtendedAttributes(forItemAt: path, into: buffer, followSymlink: followSymlink)
            }
        )
    }

    // Queries the size in bytes of the named extended attribute at `path` using a `RawSpan` name.
    package static func getExtendedAttributeSize(
        forItemAt path: FilePath,
        name: RawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try getExtendedAttributeSize(forItemAt: path, name: cName, followSymlink: followSymlink)
        }
    }

    // Reads the value of the named extended attribute at `path` into a consuming `MutableRawSpan`.
    package static func readExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        into buffer: consuming MutableRawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try buffer.withUnsafeMutableBytes { rawBuf throws(LowLevelError) in
                try readExtendedAttribute(
                    forItemAt: path,
                    name: cName,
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
        value: RawSpan,
        flags: LinuxXattrSetFlags = [],
        followSymlink: Bool
    ) throws(LowLevelError) {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try setExtendedAttribute(
                    forItemAt: path,
                    name: cName,
                    value: valuePtr,
                    flags: flags,
                    followSymlink: followSymlink
                )
            }
        }
    }

    // Removes the named extended attribute at `path` using a `RawSpan` name.
    package static func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try removeExtendedAttribute(forItemAt: path, name: cName, followSymlink: followSymlink)
        }
    }

    // Lists extended attribute names at `path` into a consuming `MutableRawSpan` in a single system call.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        into buffer: consuming MutableRawSpan,
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try buffer.withUnsafeMutableBytes { rawBuf throws(LowLevelError) in
            try listExtendedAttributes(forItemAt: path, into: rawBuf, followSymlink: followSymlink)
        }
    }

    // Reads the named extended attribute at `path` into a temporary buffer (retrying on growth) and passes a
    // `RawSpan?` (`nil` if absent) to `body`.
    package static func withExtendedAttribute<R: ~Copyable>(
        forItemAt path: FilePath,
        name: RawSpan,
        followSymlink: Bool,
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try withExtendedAttributeRetrying(
                querySize: { () throws(LowLevelError) in
                    try getExtendedAttributeSize(forItemAt: path, name: cName, followSymlink: followSymlink)
                },
                readInto: { buffer throws(LowLevelError) in
                    try readExtendedAttribute(
                        forItemAt: path,
                        name: cName,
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
