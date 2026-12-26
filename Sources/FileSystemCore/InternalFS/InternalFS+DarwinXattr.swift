#if canImport(Darwin)

import PlatformCLib
import SystemPackage



extension InternalFS {

    // Resolves native Darwin xattr options, letting `followSymlink` exclusively control `XATTR_NOFOLLOW`.
    private static func darwinXattrOptions(_ options: DarwinXattrOptions, followSymlink: Bool) -> CInt {
        followSymlink ? (options.rawValue & ~XATTR_NOFOLLOW) : (options.rawValue | XATTR_NOFOLLOW)
    }

    // Queries the size in bytes of the named extended attribute at `path`.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func getExtendedAttributeSize(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let nativeOptions = darwinXattrOptions(options, followSymlink: followSymlink)
        let size = path.withPlatformString { pathPtr in
            getxattr(pathPtr, name, nil, 0, position, nativeOptions)
        }
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    // Reads the value of the named extended attribute at `path` into `buffer`.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func readExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        into buffer: UnsafeMutableRawBufferPointer,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let nativeOptions = darwinXattrOptions(options, followSymlink: followSymlink)
        // XNU treats `size == 0` as a size query even with a non-null pointer. Check the actual size so an empty
        // buffer never claims to have written bytes into zero capacity.
        guard buffer.count > 0 else {
            let size = path.withPlatformString { pathPtr in
                getxattr(pathPtr, name, nil, 0, position, nativeOptions)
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
            getxattr(pathPtr, name, buffer.baseAddress, buffer.count, position, nativeOptions)
        }
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .resultTooLarge ? error.overridingKind(.insufficientBuffer) : error
        }
        return bytesRead
    }

    // Sets the value of the named extended attribute at `path`.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func setExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        value: UnsafeRawBufferPointer,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) {
        let nativeOptions = darwinXattrOptions(options, followSymlink: followSymlink)
        var placeholder = 0 as UInt8
        let result = withUnsafeBytes(of: &placeholder) { placeholderPtr in
            path.withPlatformString { pathPtr in
                setxattr(
                    pathPtr,
                    name,
                    value.baseAddress ?? placeholderPtr.baseAddress!,
                    value.count,
                    position,
                    nativeOptions
                )
            }
        }
        guard result == 0 else {
            try LowLevelError.assertError()
        }
    }

    // Removes the named extended attribute at `path`.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: UnsafePointer<CChar>,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) {
        let nativeOptions = darwinXattrOptions(options, followSymlink: followSymlink)
        let result = path.withPlatformString { pathPtr in
            removexattr(pathPtr, name, nativeOptions)
        }
        guard result == 0 else {
            try LowLevelError.assertError()
        }
    }

    // Queries the buffer size in bytes required to list all extended attribute names at `path`.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func getExtendedAttributeListSize(
        forItemAt path: FilePath,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let nativeOptions = darwinXattrOptions(options, followSymlink: followSymlink)
        let size = path.withPlatformString { pathPtr in
            listxattr(pathPtr, nil, 0, nativeOptions)
        }
        guard size >= 0 else {
            try LowLevelError.assertError()
        }
        return size
    }

    // Lists extended attribute names at `path` into `buffer` in a single system call.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        into buffer: UnsafeMutableRawBufferPointer,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        let nativeOptions = darwinXattrOptions(options, followSymlink: followSymlink)
        // XNU treats `size == 0` as a size query even with a non-null pointer.
        guard buffer.count > 0 else {
            let size = path.withPlatformString { pathPtr in
                listxattr(pathPtr, nil, 0, nativeOptions)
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
            listxattr(
                pathPtr,
                buffer.baseAddress?.assumingMemoryBound(to: CChar.self),
                buffer.count,
                nativeOptions
            )
        }
        guard bytesRead >= 0 else {
            let error = LowLevelError.fromLastError() ?? .unknown
            throw error.systemCode == .resultTooLarge ? error.overridingKind(.insufficientBuffer) : error
        }
        return bytesRead
    }

    // Lists all extended attribute names at `path` into a `PosixRawExtendedAttributeNameList`, retrying on growth.
    // Any `XATTR_NOFOLLOW` bit passed in `options` is masked out; `followSymlink` controls symlink resolution exclusively.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        try listExtendedAttributesRetrying(
            querySize: { () throws(LowLevelError) in
                try getExtendedAttributeListSize(forItemAt: path, options: options, followSymlink: followSymlink)
            },
            readInto: { buffer throws(LowLevelError) in
                try listExtendedAttributes(forItemAt: path, into: buffer, options: options, followSymlink: followSymlink)
            }
        )
    }

    // Queries the size in bytes of the named extended attribute at `path` using a `RawSpan` name.
    package static func getExtendedAttributeSize(
        forItemAt path: FilePath,
        name: RawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try getExtendedAttributeSize(
                forItemAt: path,
                name: cName,
                position: position,
                options: options,
                followSymlink: followSymlink
            )
        }
    }

    // Reads the value of the named extended attribute at `path` into a consuming `MutableRawSpan`.
    package static func readExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        into buffer: consuming MutableRawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try buffer.withUnsafeMutableBytes { rawBuf throws(LowLevelError) in
                try readExtendedAttribute(
                    forItemAt: path,
                    name: cName,
                    into: rawBuf,
                    position: position,
                    options: options,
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
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try value.withUnsafeBytes { valuePtr throws(LowLevelError) in
                try setExtendedAttribute(
                    forItemAt: path,
                    name: cName,
                    value: valuePtr,
                    position: position,
                    options: options,
                    followSymlink: followSymlink
                )
            }
        }
    }

    // Removes the named extended attribute at `path` using a `RawSpan` name.
    package static func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: RawSpan,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try removeExtendedAttribute(
                forItemAt: path,
                name: cName,
                options: options,
                followSymlink: followSymlink
            )
        }
    }

    // Lists extended attribute names at `path` into a consuming `MutableRawSpan` in a single system call.
    package static func listExtendedAttributes(
        forItemAt path: FilePath,
        into buffer: consuming MutableRawSpan,
        options: DarwinXattrOptions = [],
        followSymlink: Bool
    ) throws(LowLevelError) -> Int {
        try buffer.withUnsafeMutableBytes { rawBuf throws(LowLevelError) in
            try listExtendedAttributes(
                forItemAt: path,
                into: rawBuf,
                options: options,
                followSymlink: followSymlink
            )
        }
    }

    // Reads the named extended attribute at `path` into a temporary buffer (retrying on growth) and passes a
    // `RawSpan?` (`nil` if absent) to `body`.
    package static func withExtendedAttribute<R: ~Copyable>(
        forItemAt path: FilePath,
        name: RawSpan,
        position: UInt32 = 0,
        options: DarwinXattrOptions = [],
        followSymlink: Bool,
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {
        try withValidatedXattrNameCString(name) { cName throws(LowLevelError) in
            try withExtendedAttributeRetrying(
                querySize: { () throws(LowLevelError) in
                    try getExtendedAttributeSize(
                        forItemAt: path,
                        name: cName,
                        position: position,
                        options: options,
                        followSymlink: followSymlink
                    )
                },
                readInto: { buffer throws(LowLevelError) in
                    try readExtendedAttribute(
                        forItemAt: path,
                        name: cName,
                        into: buffer,
                        position: position,
                        options: options,
                        followSymlink: followSymlink
                    )
                },
                body
            )
        }
    }

}

#endif
