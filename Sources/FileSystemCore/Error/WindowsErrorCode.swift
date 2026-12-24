#if canImport(WinSDK)
import WinSDK


extension SystemErrorCode {

    /// `ERROR_INVALID_FUNCTION`
    public static var invalidFunction: Self { .init(rawValue: .init(ERROR_INVALID_FUNCTION)) }
    /// `ERROR_FILE_NOT_FOUND`
    public static var fileNotFound: Self { .init(rawValue: .init(ERROR_FILE_NOT_FOUND)) }
    /// `ERROR_PATH_NOT_FOUND`
    public static var pathNotFound: Self { .init(rawValue: .init(ERROR_PATH_NOT_FOUND)) }
    /// `ERROR_ACCESS_DENIED`
    public static var accessDenied: Self { .init(rawValue: .init(ERROR_ACCESS_DENIED)) }
    /// `ERROR_INVALID_DRIVE`
    public static var invalidDrive: Self { .init(rawValue: .init(ERROR_INVALID_DRIVE)) }
    /// `ERROR_BAD_PATHNAME`
    public static var badPathName: Self { .init(rawValue: .init(ERROR_BAD_PATHNAME)) }
    /// `ERROR_FILENAME_EXCED_RANGE`
    public static var fileNameTooLong: Self { .init(rawValue: .init(ERROR_FILENAME_EXCED_RANGE)) }
    /// `ERROR_INVALID_NAME`
    public static var invalidFileName: Self { .init(rawValue: .init(ERROR_INVALID_NAME)) }
    /// `ERROR_DIRECTORY`
    public static var invalidDirectoryName: Self { .init(rawValue: .init(ERROR_DIRECTORY)) }
    /// `ERROR_SHARING_VIOLATION`
    public static var sharingViolation: Self { .init(rawValue: .init(ERROR_SHARING_VIOLATION)) }
    /// `ERROR_LOCK_VIOLATION`
    public static var lockViolation: Self { .init(rawValue: .init(ERROR_LOCK_VIOLATION)) }
    /// `ERROR_CANNOT_MAKE`
    public static var cannotCreateFile: Self { .init(rawValue: .init(ERROR_CANNOT_MAKE)) }
    /// `ERROR_WRITE_PROTECT`
    public static var writeProtect: Self { .init(rawValue: .init(ERROR_WRITE_PROTECT)) }
    /// `ERROR_USER_MAPPED_FILE`
    public static var userMappedFile: Self { .init(rawValue: .init(ERROR_USER_MAPPED_FILE)) }
    /// `ERROR_FILE_EXISTS`
    public static var fileExists: Self { .init(rawValue: .init(ERROR_FILE_EXISTS)) }
    /// `ERROR_ALREADY_EXISTS`
    public static var alreadyExists: Self { .init(rawValue: .init(ERROR_ALREADY_EXISTS)) }
    /// `ERROR_OPEN_FAILED`
    public static var openFailed: Self { .init(rawValue: .init(ERROR_OPEN_FAILED)) }
    /// `ERROR_DISK_FULL`
    public static var diskFull: Self { .init(rawValue: .init(ERROR_DISK_FULL)) }
    /// `ERROR_WRITE_FAULT`
    public static var writeFault: Self { .init(rawValue: .init(ERROR_WRITE_FAULT)) }
    /// `ERROR_READ_FAULT`
    public static var readFault: Self { .init(rawValue: .init(ERROR_READ_FAULT)) }
    /// `ERROR_INVALID_HANDLE`
    public static var invalidHandle: Self { .init(rawValue: .init(ERROR_INVALID_HANDLE)) }
    /// `ERROR_FILE_CORRUPT`
    public static var fileCorrupt: Self { .init(rawValue: .init(ERROR_FILE_CORRUPT)) }
    /// `ERROR_DISK_CORRUPT`
    public static var diskCorrupt: Self { .init(rawValue: .init(ERROR_DISK_CORRUPT)) }
    /// `ERROR_HANDLE_EOF`
    public static var handleEOF: Self { .init(rawValue: .init(ERROR_HANDLE_EOF)) }
    /// `ERROR_BROKEN_PIPE`
    public static var brokenPipe: Self { .init(rawValue: .init(ERROR_BROKEN_PIPE)) }
    /// `ERROR_DIR_NOT_EMPTY`
    public static var directoryNotEmpty: Self { .init(rawValue: .init(ERROR_DIR_NOT_EMPTY)) }
    /// `ERROR_NEGATIVE_SEEK`
    public static var negativeSeek: Self { .init(rawValue: .init(ERROR_NEGATIVE_SEEK)) }
    /// `ERROR_BAD_ARGUMENTS`
    public static var badArguments: Self { .init(rawValue: .init(ERROR_BAD_ARGUMENTS)) }
    /// `ERROR_NOT_SUPPORTED`
    public static var notSupported: Self { .init(rawValue: .init(ERROR_NOT_SUPPORTED)) }
    /// `ERROR_INSUFFICIENT_BUFFER`
    public static var insufficientBuffer: Self { .init(rawValue: .init(ERROR_INSUFFICIENT_BUFFER)) }
    /// `ERROR_BAD_LENGTH`
    public static var badLength: Self { .init(rawValue: .init(ERROR_BAD_LENGTH)) }
    /// `ERROR_MORE_DATA`
    public static var moreData: Self { .init(rawValue: .init(ERROR_MORE_DATA)) }
    /// `ERROR_EA_LIST_INCONSISTENT`
    public static var eaListInconsistent: Self { .init(rawValue: .init(ERROR_EA_LIST_INCONSISTENT)) }
    /// `ERROR_EA_TABLE_FULL`
    public static var eaTableFull: Self { .init(rawValue: .init(ERROR_EA_TABLE_FULL)) }
    /// `ERROR_EAS_NOT_SUPPORTED`
    public static var easNotSupported: Self { .init(rawValue: .init(ERROR_EAS_NOT_SUPPORTED)) }
    /// `ERROR_ARITHMETIC_OVERFLOW`
    public static var arithmeticOverflow: Self { .init(rawValue: .init(ERROR_ARITHMETIC_OVERFLOW)) }
    /// `ERROR_CANT_RESOLVE_FILENAME`
    public static var cannotResolveFilename: Self { .init(rawValue: .init(ERROR_CANT_RESOLVE_FILENAME)) }
    /// `ERROR_NOT_A_REPARSE_POINT`
    public static var notAReparsePoint: Self { .init(rawValue: .init(ERROR_NOT_A_REPARSE_POINT)) }
    /// `ERROR_INVALID_PARAMETER`
    public static var invalidParameter: Self { .init(rawValue: .init(ERROR_INVALID_PARAMETER)) }
    /// `ERROR_PIPE_BUSY`
    public static var pipeBusy: Self { .init(rawValue: .init(ERROR_PIPE_BUSY)) }
    /// `ERROR_NO_DATA`
    public static var noData: Self { .init(rawValue: .init(ERROR_NO_DATA)) }
    /// `ERROR_PIPE_NOT_CONNECTED`
    public static var pipeNotConnected: Self { .init(rawValue: .init(ERROR_PIPE_NOT_CONNECTED)) }
    /// `ERROR_OPERATION_ABORTED`
    public static var operationAborted: Self { .init(rawValue: .init(ERROR_OPERATION_ABORTED)) }
    /// `ERROR_CANCELLED`
    public static var cancelled: Self { .init(rawValue: .init(ERROR_CANCELLED)) }
    /// `ERROR_REQUEST_ABORTED`
    public static var requestAborted: Self { .init(rawValue: .init(ERROR_REQUEST_ABORTED)) }


    package var defaultMappedErrorKind: PlatformErrorKind {
        switch self {
            case .fileNotFound, .pathNotFound: .notFound
            case .accessDenied: .permissionDenied
            case .alreadyExists, .fileExists: .alreadyExists
            case .badArguments, .invalidParameter: .invalidInput
            case .invalidDirectoryName: .notADirectory
            case .notAReparsePoint: .notASymlink
            case .directoryNotEmpty: .notEmptyDirectory
            case .invalidHandle: .invalidHandle 
            case .diskFull: .noEnoughSpace
            case .fileNameTooLong: .nameTooLong
            case .notSupported, .easNotSupported: .unsupported
            case .insufficientBuffer: .insufficientBuffer
            case .arithmeticOverflow: .arithmeticOverflow
            case .cannotResolveFilename: .pathResolutionFailed
            case .brokenPipe, .noData, .pipeNotConnected: .brokenPipe
            case .operationAborted, .cancelled, .requestAborted: .cancelled
            default: .unknown
        }
    }

}

#endif
