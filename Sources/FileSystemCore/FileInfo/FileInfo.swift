import PlatformCLib
import SystemPackage
import CFileSystem



/// Metadata of a file
public struct FileInfo: Sendable, Equatable, Hashable {

    /// The size of the file in bytes
    public let size: UInt64

    /// The type of the file
    public let type: FileKind

    /// The access / modification / change / creation times of the file
    public let times: FileTimes

    /// The unique identifier of the file (include the device identifier)
    public let fileIdentifier: FileIdentifier

    /// The file attributes of the file, such as hidden or immutable
    ///
    /// - Seealso: ``PlatformFileAttributes``
    public let attributes: PlatformFileAttributes
    /// The file attributes whose values ``attributes`` reports for this file
    ///
    /// On Linux and Android, these are the ones that the file system supports (`stx_attributes_mask`). For an
    /// attribute outside them, ``attributes`` does not tell whether the file has it. On other platforms, this is
    /// always ``PlatformFileAttributes/all``.
    public let supportedAttributes: PlatformFileAttributes

}



extension FileInfo: CustomStringConvertible {

    @inlinable
    public var description: String {
        """
        File(\
        type: \(type), size: \(size) bytes, \
        last accessed: \(times.lastAccess), \
        last modified: \(times.lastModification), \
        last status changed: \(times.lastChange), \
        \(times.creation.map { "created: \($0)," } ?? "") \
        attributes: \(attributes))
        """
    }

}



extension FileInfo {

    #if !canImport(WinSDK)
    package init(stat: PlatformInteropTypes.Stat) {
        self.type = .init(mode: stat.st_mode)
        self.size = .init(stat.st_size)
        self.fileIdentifier = .init(fileId: stat.st_ino, deviceId: stat.st_dev)

        self.times = .init(
            lastAccess: .init(platformFileTime: stat.st_atim), 
            lastModification: .init(platformFileTime: stat.st_mtim), 
            lastChange: .init(platformFileTime: stat.st_ctim), 
            creation: stat.st_btim.map { .init(platformFileTime: $0) }
        )

        self.attributes = .init(unsafeRawValue: stat.st_attributes)

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        self.supportedAttributes = .all
        #else 
        self.supportedAttributes = .init(unsafeRawValue: stat.st_attributes_mask)
        #endif
    }
    #endif

}
