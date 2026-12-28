import SystemPackage
import FileSystemCore



/// A file handle for appending data to the end of a file atomically.
public struct AppendHandle
: ~Copyable, @unchecked Sendable
, AppendableFileHandleProtocol, PersistentFileHandleProtocol
, SystemHandleSupportedFileHandleProtocol {

    fileprivate let context: UnsafeHandleContext
    public let path: FilePath


    init(unsafeHandleContext: consuming UnsafeHandleContext, path: FilePath) {
        self.context = unsafeHandleContext
        self.path = path
    }

}



extension AppendHandle {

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
            access: .appendOnly, 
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
        try self.init(
            forFileAt: path,
            options: options,
            creationPermissions: creationPermissions.view
        )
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
            access: .appendOnly, 
            creation: .init(options.createFile, truncate: options.truncate && !defersTruncation),
            flags: options.noFollow ? .symlinkItself : [], 
            closeOnExec: options.closeOnExec
        )

        // Truncating needs `FILE_WRITE_DATA`, which lets a handle write anywhere in the file, while `append(_:)` writes
        // at the end only through a handle without it. The item is then opened with it as well, by a handle that isn't
        // inheritable, which is reduced to the access of `openOptions` after the truncation.
        var actualOpenOptions = openOptions
        if defersTruncation {
            actualOpenOptions.access.windows.insert(.writeData)
            actualOpenOptions.closeOnExec = true
        }

        var handle = try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
            switch creationPermissions {
                case .inheritFromParent:
                    try UnsafeSystemHandle.open(at: path, openOptions: actualOpenOptions)
                case .posix(let permissions):
                    try UnsafeSystemHandle.open(at: path, openOptions: actualOpenOptions, creationPermissions: permissions)
                case .securityDescriptor(let sd):
                    try UnsafeSystemHandle.open(at: path, openOptions: actualOpenOptions, creationPermissions: sd)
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

        if defersTruncation {
            if type == .regular {
                try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
                    try handle.setAllocationSizeToZero()
                }
            }
            let reducedHandle = try catchLowLevelError(operation: .open(path, followSymlink: !options.noFollow)) { () throws(LowLevelError) in
                try handle.duplicate(
                    withAccess: openOptions.estimatedMappedWindowsAccess,
                    inheritable: !openOptions.closeOnExec
                )
            }
            handle = reducedHandle
        }

        self.init(
            unsafeHandleContext: .init(handle: handle, openOptions: openOptions), 
            path: path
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

}



extension AppendHandle {

    @discardableResult
    public func append(_ bytes: RawSpan) throws(PlatformError) -> Int64 {

        try bytes.withUnsafeBytes { buffer throws(PlatformError) in
            try catchLowLevelError(operation: .writeHandle(openedPath: path)) { () throws(LowLevelError) in
                // The handle has `O_APPEND` on POSIX platforms, and `FILE_APPEND_DATA` without `FILE_WRITE_DATA` on
                // Windows. Either way every write goes to the end of the file.
                try context.systemHandle.write(contentsOf: buffer)
            }
        }

    }

}
