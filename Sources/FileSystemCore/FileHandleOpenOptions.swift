/// A namespace for the options of opening a file handle at a path
public enum FileHandleOpenOptions {

    /// Options for opening a file handle for reading
    public struct Reading: Sendable {

        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool


        public init(noFollow: Bool = false, closeOnExec: Bool = true) {
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }

    }


    /// Options for opening a file handle for streaming style operations
    public struct Streaming: Sendable {

        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool


        public init(noFollow: Bool = false, closeOnExec: Bool = true) {
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }

    }


    /// Options for opening a file handle to a directory
    public struct Directory: Sendable {

        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool


        public init(noFollow: Bool = false, closeOnExec: Bool = true) {
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }

    }


    /// Options for opening a file handle for writing
    public struct Writing: Sendable {

        /// Whether the open creates a file
        public enum Creation: Sendable {
            /// Opens an existing file, and fails if there is none.
            case never
            /// Opens the file, and creates it if there is none.
            case createIfMissing
            /// Creates the file, and fails if an item already exists at the path.
            ///
            /// On POSIX platforms it also fails if the path is a symbolic link, even one whose target is missing.
            /// On Windows such a link is followed and its target is created, unless
            /// ``FileHandleOpenOptions/Writing/noFollow`` is set.
            case assertMissing
        }

        /// Options for file creation
        public var createFile: Creation
        /// Whether to truncate the file contents after opening it
        public var truncate: Bool 
        /// Whether to forbid symbolic links as the final path component.
        /// 
        /// If `true`, the open will fail if the final path component is a symbolic link. 
        /// Otherwise, the open will follow the symbolic link to its target.
        public var noFollow: Bool
        /// Whether the opened file handle should be automatically closed in the forked child process
        public var closeOnExec: Bool

        public init(
            createFile: Creation = .never, 
            truncate: Bool = false, 
            noFollow: Bool = false, 
            closeOnExec: Bool = true
        ) {
            self.createFile = createFile
            self.truncate = truncate
            self.noFollow = noFollow
            self.closeOnExec = closeOnExec
        }


        
        /// Option builder for creating a new file for writing
        /// 
        /// - Parameter replaceExisting: If `true`, an existing file will be truncated. 
        ///                              If `false`, the open will fail if the file already exists.
        /// - Parameter noFollow: If `true`, the open will fail if the final path component is a symbolic link. 
        ///                       If `false`, the open will follow the symbolic link to its target
        /// - Parameter closeOnExec: Whether the opened file handle should be automatically closed in the forked child process
        public static func newFile(
            replaceExisting: Bool = true, 
            noFollow: Bool = false, 
            closeOnExec: Bool = true
        ) -> Writing {
            if replaceExisting {
                .init(createFile: .createIfMissing, truncate: true, noFollow: noFollow, closeOnExec: closeOnExec)
            } else {
                .init(createFile: .assertMissing, truncate: false, noFollow: noFollow, closeOnExec: closeOnExec)
            }
        }

        
        /// Option builder for editing an existing file
        /// - Parameters:
        ///   - createIfMissing: If `true`, the file will be created if it does not exist. 
        ///                      If `false`, the open will fail if the file does not exist.
        ///   - truncate: If `true`, the file will be truncated after opening it.
        ///               If `false`, the file will be opened without truncation.
        ///   - noFollow: If `true`, the open will fail if the final path component is a symbolic link.
        ///               If `false`, the open will follow the symbolic link to its target.
        ///   - closeOnExec: Whether the opened file handle should be automatically closed in the forked child process
        public static func editFile(
            createIfMissing: Bool = true, 
            truncate: Bool = false, 
            noFollow: Bool = false, 
            closeOnExec: Bool = true
        ) -> Writing {
            .init(
                createFile: createIfMissing ? .createIfMissing : .never, 
                truncate: truncate, 
                noFollow: noFollow, 
                closeOnExec: closeOnExec
            )
        }

    }

}
