#if !canImport(WinSDK)

import PlatformCLib


extension SystemErrorCode {

    /// `EPERM`
    public static var operationNotPermitted: Self { .init(rawValue: EPERM) }
    /// `ENOENT`
    public static var noSuchFileOrDirectory: Self { .init(rawValue: ENOENT) }
    /// `ESRCH`
    public static var noSuchProcess: Self { .init(rawValue: ESRCH) }
    /// `EINTR`
    public static var interruptedSystemCall: Self { .init(rawValue: EINTR) }
    /// `EIO`
    public static var ioError: Self { .init(rawValue: EIO) }
    /// `ENXIO`
    public static var noSuchDeviceOrAddress: Self { .init(rawValue: ENXIO) }
    /// `E2BIG`
    public static var argumentListTooLong: Self { .init(rawValue: E2BIG) }
    /// `EBADF`
    public static var badFileDescriptor: Self { .init(rawValue: EBADF) }
    /// `EAGAIN`
    public static var resourceTemporarilyUnavailable: Self { .init(rawValue: EAGAIN) }
    /// `EACCES`
    public static var permissionDenied: Self { .init(rawValue: EACCES) }
    /// `EFAULT`
    public static var badAddress: Self { .init(rawValue: EFAULT) }
    /// `ENOTBLK`
    public static var blockDeviceRequired: Self { .init(rawValue: ENOTBLK) }
    /// `EBUSY`
    public static var deviceOrResourceBusy: Self { .init(rawValue: EBUSY) }
    /// `EEXIST`
    public static var fileExists: Self { .init(rawValue: EEXIST) }
    /// `EXDEV`
    public static var crossDeviceLink: Self { .init(rawValue: EXDEV) }
    /// `ENODEV`
    public static var noSuchDevice: Self { .init(rawValue: ENODEV) }
    /// `ENOTDIR`
    public static var notADirectory: Self { .init(rawValue: ENOTDIR) }
    /// `EISDIR`
    public static var isADirectory: Self { .init(rawValue: EISDIR) }
    /// `EINVAL`
    public static var invalidArgument: Self { .init(rawValue: EINVAL) }
    /// `ENFILE`
    public static var tooManyOpenFilesInSystem: Self { .init(rawValue: ENFILE) }
    /// `EMFILE`
    public static var tooManyOpenFiles: Self { .init(rawValue: EMFILE) }
    /// `ETXTBSY`
    public static var textFileBusy: Self { .init(rawValue: ETXTBSY) }
    /// `EFBIG`
    public static var fileTooLarge: Self { .init(rawValue: EFBIG) }
    /// `ENOSPC`
    public static var noSpaceLeftOnDevice: Self { .init(rawValue: ENOSPC) }
    /// `ESPIPE`
    public static var illegalSeek: Self { .init(rawValue: ESPIPE) }
    /// `EROFS`
    public static var readOnlyFileSystem: Self { .init(rawValue: EROFS) }
    /// `EMLINK`
    public static var tooManyLinks: Self { .init(rawValue: EMLINK) }
    /// `EPIPE`
    public static var brokenPipe: Self { .init(rawValue: EPIPE) }
    /// `EDEADLK`
    public static var resourceDeadlockAvoided: Self { .init(rawValue: EDEADLK) }
    /// `ENAMETOOLONG`
    public static var fileNameTooLong: Self { .init(rawValue: ENAMETOOLONG) }
    /// `ENOLCK`
    public static var noLocksAvailable: Self { .init(rawValue: ENOLCK) }
    /// `ENOSYS`
    public static var functionNotImplemented: Self { .init(rawValue: ENOSYS) }
    /// `ENOTEMPTY`
    public static var directoryNotEmpty: Self { .init(rawValue: ENOTEMPTY) }
    /// `ELOOP`
    public static var tooManyLevelSymbolicLinks: Self { .init(rawValue: ELOOP) }
    /// `EOVERFLOW`
    public static var valueTooLarge: Self { .init(rawValue: EOVERFLOW) }
    /// `ESTALE`
    public static var staleFileHandle: Self { .init(rawValue: ESTALE) }
    /// `ENOSPC`
    public static var noEnoughSpace: Self { .init(rawValue: ENOSPC) }
    /// `ENOTSUP`
    public static var operationNotSupported: Self { .init(rawValue: ENOTSUP) }
    /// `EOPNOTSUPP`
    public static var operationNotSupportedOnSocket: Self { .init(rawValue: EOPNOTSUPP) }
    /// `ECANCELED`
    public static var operationCanceled: Self { .init(rawValue: ECANCELED) }
    /// `ERANGE`
    public static var resultTooLarge: Self { .init(rawValue: ERANGE) }

    #if os(Linux) || os(Android)
    /// `ENODATA`
    public static var noDataAvailable: Self { .init(rawValue: ENODATA) }
    /// `ENOMEDIUM`
    public static var noMediumFound: Self { .init(rawValue: ENOMEDIUM) }
    /// `EMEDIUMTYPE`
    public static var wrongMediumType: Self { .init(rawValue: EMEDIUMTYPE) }
    #elseif canImport(Darwin) || os(FreeBSD) || os(OpenBSD)
    /// `EFTYPE`
    public static var fileTypeNotSupported: Self { .init(rawValue: EFTYPE) }
    #endif

    #if canImport(Darwin) || os(FreeBSD)
    /// `ENOATTR`
    public static var attributeNotFound: Self { .init(rawValue: ENOATTR) }
    #endif

    /// `EAGAIN`
    public static var wouldBlock: Self { .resourceTemporarilyUnavailable }


    package var defaultMappedErrorKind: PlatformErrorKind {
        switch self {
            case .noSuchFileOrDirectory: .notFound
            case .permissionDenied, .operationNotPermitted: .permissionDenied
            case .fileExists: .alreadyExists
            case .invalidArgument: .invalidInput
            case .isADirectory: .isADirectory
            case .notADirectory: .notADirectory
            case .directoryNotEmpty: .notEmptyDirectory
            case .badFileDescriptor: .invalidHandle
            case .noEnoughSpace: .noEnoughSpace
            case .fileNameTooLong: .nameTooLong
            case .operationNotSupported, .operationNotSupportedOnSocket, .functionNotImplemented: .unsupported
            case .valueTooLarge: .arithmeticOverflow
            case .tooManyLevelSymbolicLinks: .pathResolutionFailed
            case .brokenPipe: .brokenPipe
            case .operationCanceled: .cancelled
            #if canImport(Darwin) || os(FreeBSD)
            case .attributeNotFound: .extendedAttributeNotFound
            #endif
            default: .unknown
        }
    }

}

#endif
