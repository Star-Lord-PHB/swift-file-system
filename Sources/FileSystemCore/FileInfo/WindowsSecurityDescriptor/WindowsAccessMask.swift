import PlatformCLib



/// Wrapper for Windows `ACCESS_MASK`
/// 
/// - Note: This type is intended to be available on all platforms to allow some APIs to be cross-platform, but still
///         it is only meaningful on Windows. On other platforms, the pre-defined static constants all have a value of 0.
public struct WindowsAccessMask: OptionSet, Sendable, Equatable, Hashable, CustomStringConvertible {

    #if !canImport(WinSDK)
    public typealias ACCESS_MASK = UInt32
    #endif

    /// The native ACCESS_MASK value
    public let rawValue: ACCESS_MASK

    @inlinable
    public var description: String {
        let allWithNameAsArray = [
            (.readData, "readData"), (.listDirectory, "listDirectory"), (.writeData, "writeData"),
            (.addFile, "addFile"), (.appendData, "appendData"), (.addSubdirectory, "addSubdirectory"),
            (.readExtendedAttrs, "readExtendedAttrs"), (.writeExtendedAttrs, "writeExtendedAttrs"),
            (.execute, "execute"), (.traverse, "traverse"), (.deleteChild, "deleteChild"),
            (.readAttributes, "readAttributes"), (.writeAttributes, "writeAttributes"),
            (.delete, "delete"), (.readControl, "readControl"), (.writeDAC, "writeDAC"),
            (.writeOwner, "writeOwner"), (.synchronize, "synchronize"), (.accessSystemSecurity, "accessSystemSecurity"), 
            (.genericRead, "genericRead"), (.genericWrite, "genericWrite"), (.genericExecute, "genericExecute"), 
            (.genericAll, "genericAll"), (.mappedGenericRead, "mappedGenericRead"), 
            (.mappedGenericWrite, "mappedGenericWrite"), (.mappedGenericExecute, "mappedGenericExecute"),
        ] as [(WindowsAccessMask, StaticString)]
        let flagDescriptions = allWithNameAsArray
            .compactMap { (flag, name) in
                self.contains(flag) ? name.description : nil
            }
            .joined(separator: ", ")
        return "0x\(String(rawValue, radix: 16)) [\(flagDescriptions)]"
    }

    /// Creates from the native ACCESS_MASK value
    @inlinable
    public init(rawValue: ACCESS_MASK) {
        self.rawValue = rawValue
    }

    #if canImport(WinSDK)

    /// `FILE_READ_DATA`
    public static var readData: WindowsAccessMask { .init(rawValue: .init(FILE_READ_DATA)) }
    /// `FILE_LIST_DIRECTORY`
    public static var listDirectory: WindowsAccessMask { .init(rawValue: .init(FILE_LIST_DIRECTORY)) }
    /// `FILE_WRITE_DATA`
    public static var writeData: WindowsAccessMask { .init(rawValue: .init(FILE_WRITE_DATA)) }
    /// `FILE_ADD_FILE`
    public static var addFile: WindowsAccessMask { .init(rawValue: .init(FILE_ADD_FILE)) }
    /// `FILE_APPEND_DATA`
    public static var appendData: WindowsAccessMask { .init(rawValue: .init(FILE_APPEND_DATA)) }
    /// `FILE_ADD_SUBDIRECTORY`
    public static var addSubdirectory: WindowsAccessMask { .init(rawValue: .init(FILE_ADD_SUBDIRECTORY)) }
    /// `FILE_READ_EA`
    public static var readExtendedAttrs: WindowsAccessMask { .init(rawValue: .init(FILE_READ_EA)) }
    /// `FILE_WRITE_EA`
    public static var writeExtendedAttrs: WindowsAccessMask { .init(rawValue: .init(FILE_WRITE_EA)) }
    /// `FILE_EXECUTE`
    public static var execute: WindowsAccessMask { .init(rawValue: .init(FILE_EXECUTE)) }
    /// `FILE_TRAVERSE`
    public static var traverse: WindowsAccessMask { .init(rawValue: .init(FILE_TRAVERSE)) }
    /// `FILE_DELETE_CHILD`
    public static var deleteChild: WindowsAccessMask { .init(rawValue: .init(FILE_DELETE_CHILD)) }
    /// `FILE_READ_ATTRIBUTES`
    public static var readAttributes: WindowsAccessMask { .init(rawValue: .init(FILE_READ_ATTRIBUTES)) }
    /// `FILE_WRITE_ATTRIBUTES`
    public static var writeAttributes: WindowsAccessMask { .init(rawValue: .init(FILE_WRITE_ATTRIBUTES)) }

    /// `DELETE`
    public static var delete: WindowsAccessMask { .init(rawValue: .init(DELETE)) }
    /// `READ_CONTROL`
    public static var readControl: WindowsAccessMask { .init(rawValue: .init(READ_CONTROL)) }
    /// `WRITE_DAC`
    public static var writeDAC: WindowsAccessMask { .init(rawValue: .init(WRITE_DAC)) }
    /// `WRITE_OWNER`
    public static var writeOwner: WindowsAccessMask { .init(rawValue: .init(WRITE_OWNER)) }
    /// `SYNCHRONIZE`
    public static var synchronize: WindowsAccessMask { .init(rawValue: .init(SYNCHRONIZE)) }

    /// `ACCESS_SYSTEM_SECURITY`
    public static var accessSystemSecurity: WindowsAccessMask { .init(rawValue: .init(ACCESS_SYSTEM_SECURITY)) }

    /// `GENERIC_READ`
    public static var genericRead: WindowsAccessMask { .init(rawValue: .init(GENERIC_READ)) }
    /// `GENERIC_WRITE`
    public static var genericWrite: WindowsAccessMask { .init(rawValue: .init(GENERIC_WRITE)) }
    /// `GENERIC_EXECUTE`
    public static var genericExecute: WindowsAccessMask { .init(rawValue: .init(GENERIC_EXECUTE)) }
    /// `GENERIC_ALL`
    public static var genericAll: WindowsAccessMask { .init(rawValue: .init(GENERIC_ALL)) }

    /// `FILE_GENERIC_READ`
    public static var mappedGenericRead: WindowsAccessMask { .init(rawValue: .init(FILE_GENERIC_READ)) }
    /// `FILE_GENERIC_WRITE`
    public static var mappedGenericWrite: WindowsAccessMask { .init(rawValue: .init(FILE_GENERIC_WRITE)) }
    /// `FILE_GENERIC_EXECUTE`
    public static var mappedGenericExecute: WindowsAccessMask { .init(rawValue: .init(FILE_GENERIC_EXECUTE)) }

    #else

    public static var readData: WindowsAccessMask { .init(rawValue: 0) }
    public static var listDirectory: WindowsAccessMask { .init(rawValue: 0) }
    public static var writeData: WindowsAccessMask { .init(rawValue: 0) }
    public static var addFile: WindowsAccessMask { .init(rawValue: 0) }
    public static var appendData: WindowsAccessMask { .init(rawValue: 0) }
    public static var addSubdirectory: WindowsAccessMask { .init(rawValue: 0) }
    public static var readExtendedAttrs: WindowsAccessMask { .init(rawValue: 0) }
    public static var writeExtendedAttrs: WindowsAccessMask { .init(rawValue: 0) }
    public static var execute: WindowsAccessMask { .init(rawValue: 0) }
    public static var traverse: WindowsAccessMask { .init(rawValue: 0) }
    public static var deleteChild: WindowsAccessMask { .init(rawValue: 0) }
    public static var readAttributes: WindowsAccessMask { .init(rawValue: 0) }
    public static var writeAttributes: WindowsAccessMask { .init(rawValue: 0) }

    public static var delete: WindowsAccessMask { .init(rawValue: 0) }
    public static var readControl: WindowsAccessMask { .init(rawValue: 0) }
    public static var writeDAC: WindowsAccessMask { .init(rawValue: 0) }
    public static var writeOwner: WindowsAccessMask { .init(rawValue: 0) }
    public static var synchronize: WindowsAccessMask { .init(rawValue: 0) }

    public static var accessSystemSecurity: WindowsAccessMask { .init(rawValue: 0) }

    public static var genericRead: WindowsAccessMask { .init(rawValue: 0) }
    public static var genericWrite: WindowsAccessMask { .init(rawValue: 0) }
    public static var genericExecute: WindowsAccessMask { .init(rawValue: 0) }
    public static var genericAll: WindowsAccessMask { .init(rawValue: 0) }

    public static var mappedGenericRead: WindowsAccessMask { .init(rawValue: 0) }
    public static var mappedGenericWrite: WindowsAccessMask { .init(rawValue: 0) }
    public static var mappedGenericExecute: WindowsAccessMask { .init(rawValue: 0) }

    #endif

}
