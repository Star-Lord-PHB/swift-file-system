import PlatformCLib



/// Types used at native platform API boundaries.
public enum PlatformInteropTypes {

    #if canImport(WinSDK)
    public typealias FileTime = FILETIME
    #else
    public typealias FileTime = timespec
    #endif


    #if os(Linux) || os(Android)
    public typealias FileAttribute = UInt64
    #elseif canImport(WinSDK)
    public typealias FileAttribute = DWORD
    #else
    public typealias FileAttribute = UInt32
    #endif


    #if !canImport(WinSDK)
    public typealias PosixInodeFlags = CInt
    #endif

    #if canImport(WinSDK)
    public typealias FileId = UInt128
    /// The identifier of the volume holding a file: its volume serial number
    public typealias DeviceId = UInt64
    #else
    public typealias FileId = UInt64
    /// The identifier of the device holding a file: its `st_dev` as a 64-bit value
    public typealias DeviceId = UInt64
    #endif

    #if canImport(WinSDK)
    public typealias ErrorCode = DWORD
    #else
    public typealias ErrorCode = CInt
    #endif


    /// A direct wrapper of the stat structure of each platform.
    ///
    /// Mainly aimed at providing relative uniform access to the properties and eliminating
    /// the name differences between platforms.
    ///
    /// However, this type does not works very well on Windows due to limited support of stat
    /// structure on Windows. It does works, but most of the properties may not be meaningful.
    /// Thus on Windows, it is just provided to support the unified stat function call, but not
    /// for serious file metadata access. For that, use the ``InternalFS/InternalRawFileInfo`` type
    package struct Stat {

        #if canImport(WinSDK)
        package typealias PlatformStat = _stat64
        #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        package typealias PlatformStat = stat
        #else
        package typealias PlatformStat = StatCompat
        #endif

        #if canImport(WinSDK)
        package typealias Time = Int64
        #else
        package typealias Time = timespec
        #endif

        #if canImport(WinSDK)
        package typealias mode_t = UInt16
        #endif

        package let platformStat: PlatformStat

        package var st_dev: UInt64 { .init(truncatingIfNeeded: platformStat.st_dev) }
        package var st_ino: UInt64 { .init(truncatingIfNeeded: platformStat.st_ino) }
        package var st_mode: mode_t { .init(truncatingIfNeeded: platformStat.st_mode) }
        package var st_nlink: UInt32 { .init(truncatingIfNeeded: platformStat.st_nlink) }
        package var st_rdev: UInt64 { .init(truncatingIfNeeded: platformStat.st_rdev) }
        package var st_size: UInt64 { .init(truncatingIfNeeded: platformStat.st_size) }

        #if !canImport(WinSDK)
        package var st_uid: UInt32 { platformStat.st_uid }
        package var st_gid: UInt32 { platformStat.st_gid }
        #endif

        package var st_atim: Time {
            #if canImport(WinSDK)
            return platformStat.st_atime
            #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
            return platformStat.st_atimespec
            #else
            return platformStat.st_atim
            #endif
        }

        package var st_mtim: Time {
            #if canImport(WinSDK)
            return platformStat.st_mtime
            #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
            return platformStat.st_mtimespec
            #else
            return platformStat.st_mtim
            #endif
        }

        package var st_ctim: Time {
            #if canImport(WinSDK)
            return platformStat.st_ctime
            #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
            return platformStat.st_ctimespec
            #else
            return platformStat.st_ctim
            #endif
        }

        #if canImport(Darwin) || os(FreeBSD)
        package var st_btim: Time? {
            return platformStat.st_birthtimespec
        }
        #elseif os(OpenBSD)
        package var st_btim: Time? {
            return nil
        }
        #elseif !canImport(WinSDK)
        package var st_btim: Time? {
            return platformStat.has_btime != 0 ? platformStat.st_btim : nil
        }
        #endif

        #if canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
        package var st_attributes: UInt32 {
            return platformStat.st_flags
        }
        #elseif !canImport(WinSDK)
        package var st_attributes: UInt64 {
            return platformStat.st_attributes
        }
        package var st_attributes_mask: UInt64 {
            return platformStat.st_attributes_mask
        }
        #endif

        package init(platformStat: PlatformStat = .init()) {
            self.platformStat = platformStat
        }

    }

}
