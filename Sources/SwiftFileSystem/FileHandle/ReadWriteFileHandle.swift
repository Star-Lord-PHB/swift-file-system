import SystemPackage
import FileSystemCore



/// A file handle for positionally reading and writing a file.
public struct ReadWriteFileHandle
: ~Copyable, @unchecked Sendable
, PositionalReadFileHandleProtocol
, PositionalWriteFileHandleProtocol, PersistentFileHandleProtocol
, SystemHandleSupportedFileHandleProtocol {

    fileprivate let context: UnsafeHandleContext
    public let path: FilePath


    init(unsafeHandleContext: consuming UnsafeHandleContext, path: FilePath) {
        self.context = unsafeHandleContext
        self.path = path
    }

}



extension ReadWriteFileHandle {

    /// Opens a file handle for the file at the specified path.
    /// - Parameters:
    ///   - path: The path of the file to open.
    ///   - options: The options for opening the file handle.
    ///   - creationPermissions: The permissions to use when creating the file,
    ///                          or `nil` for default permissions. An open that doesn't create the file ignores them.
    /// 
    /// The default permissions being used when `creationPermissions` is not specified are `0o644` for Posix
    /// and inheriting from parent directory for Windows.
    /// 
    /// - Attention: Windows does not support Posix style permissions directly, so this API will try to map
    ///              the Posix permissions to Windows DACL with best effort. If more fine-grained control is 
    ///              required, use the overloads that accept Windows security descriptors.
    /// 
    /// - Seealso: ``FileHandleOpenOptions/Writing``
    public init(
        forFileAt path: FilePath,
        options: FileHandleOpenOptions.Writing = .editFile(),
        creationPermissions: FilePermissions? = nil
    ) throws(PlatformError) {

        #if canImport(WinSDK)

        try self.init(path: path, options: options, creationPermissions: .init(creationPermissions))

        #else

        let openOptions = UnsafeSystemHandle.OpenOptions(
            access: .readWrite,
            creation: .init(options.createFile, truncate: options.truncate),
            flags: options.noFollow ? .posix.noFollow : [],
            closeOnExec: options.closeOnExec
        )

        let handle = try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
            try UnsafeSystemHandle.open(
                at: path, 
                openOptions: openOptions, 
                creationPermissions: creationPermissions
            )
        }

        self.init(unsafeHandleContext: .init(handle: handle, openOptions: openOptions), path: path)

        #endif

    }


    #if canImport(WinSDK)
    /// Opens a file handle for the file at the specified path.
    /// - Parameters:
    ///   - path: The path of the file to open.
    ///   - options: The options for opening the file handle.
    ///   - creationPermissions: The security descriptor specifying the permissions to use when creating the 
    ///                          file. An open that doesn't create the file ignores it.
    /// 
    /// - Seealso: ``FileHandleOpenOptions/Writing``
    public init(
        forFileAt path: FilePath, 
        options: FileHandleOpenOptions.Writing = .editFile(), 
        creationPermissions: WindowsRawSecurityDescriptor.View
    ) throws(PlatformError) {
        try self.init(path: path, options: options, creationPermissions: .securityDescriptor(creationPermissions))
    }

    /// Opens a file handle for the file at the specified path.
    /// - Parameters:
    ///   - path: The path of the file to open.
    ///   - options: The options for opening the file handle.
    ///   - creationPermissions: The security descriptor specifying the permissions to use when creating the 
    ///                          file. An open that doesn't create the file ignores it.
    /// 
    /// - Seealso: ``FileHandleOpenOptions/Writing``
    public init(
        forFileAt path: FilePath, 
        options: FileHandleOpenOptions.Writing = .editFile(), 
        creationPermissions: borrowing WindowsRawSecurityDescriptor
    ) throws(PlatformError) {
        try self.init(forFileAt: path, options: options, creationPermissions: creationPermissions.view)
    }

    private init(
        path: FilePath,
        options: FileHandleOpenOptions.Writing,
        creationPermissions: WindowsCreationPermissions
    ) throws(PlatformError) {

        // With `noFollow` the item is opened itself, and is truncated only after its type is checked, so that only a
        // regular file is truncated.
        let defersTruncation = options.noFollow && options.truncate && options.createFile != .assertMissing

        let openOptions = UnsafeSystemHandle.OpenOptions(
            access: .readWrite, 
            creation: .init(options.createFile, truncate: options.truncate && !defersTruncation),
            flags: options.noFollow ? .symlinkItself : [], 
            closeOnExec: options.closeOnExec
        )

        let handle = try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
            return switch creationPermissions {
                case .inheritFromParent:
                    try UnsafeSystemHandle.open(at: path, openOptions: openOptions)
                case .posix(let permissions):
                    try UnsafeSystemHandle.open(at: path, openOptions: openOptions, creationPermissions: permissions)
                case .securityDescriptor(let descriptor):
                    try UnsafeSystemHandle.open(at: path, openOptions: openOptions, creationPermissions: descriptor)
            }
        } kindConversion: { error in 
            switch error.systemCode {
                case .accessDenied: .windows.permissionDeniedOrIsADirectory
                default: error.kind
            }
        }

        let type = try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
            try handle.type()
        }
        try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
            switch type {
                case .symlink: throw .init(kind: .pathResolutionFailed)
                case .directory: throw .init(kind: .isADirectory)
                default: break
            }
        }

        if defersTruncation && type == .regular {
            try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
                try handle.setAllocationSizeToZero()
            }
        }

        self.init(
            unsafeHandleContext: .init(handle: handle, openOptions: openOptions),
            path: path,
        )

    }
    #endif


    package consuming func takeUnsafeHandleContext() -> UnsafeHandleContext {
        self.context
    }


    /// Closes the file handle, releases resources and ends the lifetime.
    public consuming func close() throws(PlatformError) {
        do {
            try context.close()
        } catch {
            throw .init(lowLevelError: error, operation: .closeHandle(openedPath: path))
        }
    }


    public var unsafeHandleContext: UnsafeHandleContext.View {
        @_lifetime(borrow self) get { context.view }
    }


    /// Gets a sequential accessor for this file handle.
    @_lifetime(borrow self)
    public func sequentialAccessor() -> SequentialAccessor {
        .init(readWriteHandle: self)
    }

}




extension ReadWriteFileHandle {

    /// A sequential accessor for both reading and writing supported by a positional read-write file handle.
    /// 
    /// The sequential read/write operations provided by this accessor are based on a manually maintained 
    /// file pointer instead of relying on the one provided by the underlying file system. As a result, each 
    /// instance have independent file pointer.
    public struct SequentialAccessor
    : ~Escapable
    , MutatingSequentialReadFileHandleProtocol
    , MutatingSequentialWriteFileHandleProtocol, MutatingSeekableFileHandleProtocol
    , ResizableFileHandleProtocol, PersistentFileHandleProtocol
    , SystemHandleSupportedFileHandleProtocol {

        private var accessor: PositionalHandleAccessor

        public var path: FilePath { accessor.path }
        public var currentOffset: Int64 { accessor.currentOffset }


        @_lifetime(borrow readWriteHandle)
        init(readWriteHandle: borrowing ReadWriteFileHandle) {
            self.accessor = .init(unsafeHandleContext: readWriteHandle.context, path: readWriteHandle.path)
        }


        public var unsafeHandleContext: UnsafeHandleContext.View {
            @_lifetime(copy self) get { accessor.unsafeHandleContext }
        }


        @discardableResult
        @_lifetime(self: copy self)
        public mutating func seek(to offset: Int64, relativeTo origin: SeekOrigin = .beginning) throws(PlatformError) -> Int64 {
            try accessor.seek(to: offset, relativeTo: origin)
        }


        @_lifetime(self: copy self)
        @_lifetime(buffer: copy buffer)
        public mutating func read(into buffer: inout MutableRawSpan) throws(PlatformError) -> Int64 {
            try accessor.read(into: &buffer)
        }


        @discardableResult
        @_lifetime(self: copy self)
        public mutating func write(_ bytes: RawSpan) throws(PlatformError) -> Int64 {
            try accessor.write(bytes)
        }

    }

}
