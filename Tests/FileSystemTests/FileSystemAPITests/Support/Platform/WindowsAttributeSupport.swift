#if canImport(WinSDK)

import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



/// Native writes of Windows file attributes through `SetFileAttributesW`, which acts on a symbolic
/// link itself, never on its target.
extension FileSystemTestSupport {

    /// Replaces all attributes of the item at `path` with `attributes`.
    static func setNativeWindowsAttributes(
        _ attributes: PlatformFileAttributes,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let success = path.withPlatformString { pathPointer in
            SetFileAttributesW(pathPointer, attributes.rawValue)
        }
        let error = GetLastError()
        try #require(
            success,
            "SetFileAttributesW failed with error \(error)",
            sourceLocation: sourceLocation
        )
    }


    /// Adds the attributes to the item's current ones, the usual read-modify-write shape.
    static func addNativeWindowsAttributes(
        _ additions: PlatformFileAttributes,
        at path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let current = try ItemMetadata.captureAttributes(
            at: path,
            sourceLocation: sourceLocation
        ).values
        try setNativeWindowsAttributes(
            current.subtracting(.windows(.isNormal)).union(additions),
            at: path,
            sourceLocation: sourceLocation
        )
    }


    /// Clears all attributes of the item at `path`. READONLY blocks deletion and would break the
    /// workspace cleanup; call from a `defer`.
    static func clearNativeWindowsAttributes(at path: FilePath) {
        _ = path.withPlatformString { pathPointer in
            SetFileAttributesW(pathPointer, PlatformFileAttributes.windows(.isNormal).rawValue)
        }
    }

}

#endif
