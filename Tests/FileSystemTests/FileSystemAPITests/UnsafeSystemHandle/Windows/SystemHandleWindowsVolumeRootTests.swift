#if canImport(WinSDK)

import PlatformCLib
import SystemPackage
import Testing
import SwiftFileSystem



extension UnsafeSystemHandleAPITests.WindowsTests {

    /// `IsRootDirectory` (CFileSystem): whether a directory handle refers to the root of its volume,
    /// or of a share on a remote file system. The copy asks it only of a copy root with a file id of
    /// 0, which FAT gives the root of a volume, so that such a root keeps its id when the copy tells
    /// whether the source and the destination meet. NTFS gives no directory that id, so no copy test
    /// reaches the function, and it is called here directly on the volume of the workspace: on its
    /// root, and on directories along the path of the workspace, all opened to read attributes only
    /// and never written. On a local volume, a directory one or two components below the root leaves
    /// the answer to the remote device query, and a deeper one is ruled out by its name alone. The
    /// root of a share is left to manual checks.
    @Suite("Volume root check")
    struct VolumeRootCheckTests {

        typealias Support = UnsafeSystemHandleAPITests.Support

        let workspace: Support.Workspace


        init() throws {
            workspace = try Support.Workspace()
        }

    }

}



extension UnsafeSystemHandleAPITests.WindowsTests.VolumeRootCheckTests {

    /// A directory on the path of the workspace, below the root of its volume.
    enum DirectoryBelowVolumeRoot: String, CaseIterable {
        /// The ancestor of the workspace one component below the root.
        case oneComponentAncestor
        /// The ancestor of the workspace two components below the root.
        case twoComponentAncestor
        /// The workspace itself, at least two components below the root.
        case workspace
    }


    /// The root of the volume holding `path`, as `GetVolumePathNameW` gives it: a drive, a folder the
    /// volume is mounted at, or a share.
    private func volumeRoot(
        of path: FilePath,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> FilePath {
        // The longest path Windows takes, with its terminating NUL.
        let capacity = 32_768
        var buffer = [WCHAR](repeating: 0, count: capacity)
        let succeeded = path.withPlatformString { GetVolumePathNameW($0, &buffer, DWORD(capacity)) }
        let error = GetLastError()
        try #require(
            succeeded,
            "GetVolumePathNameW failed with error \(error)",
            sourceLocation: sourceLocation
        )
        return FilePath(platformString: buffer)
    }


    /// Opens the directory at `path` by path with backup semantics, for FILE_READ_ATTRIBUTES alone. A
    /// folder a volume is mounted at opens the root of that volume.
    private func openForAttributes(_ path: FilePath) throws -> UnsafeSystemHandle {
        try UnsafeSystemHandle.open(
            at: path,
            openOptions: .init(
                access: .none,
                platformOpenFlagsDiff: .inserted(.windows.backupSemantics),
                windowsExtraAccess: [.readAttributes]
            )
        )
    }


    @Test
    func `The root of the workspace volume is a root directory`() throws {

        let root = try openForAttributes(volumeRoot(of: workspace.root))

        #expect(IsRootDirectory(root.unsafeRawHandle))

        try root.close()

    }


    @Test(arguments: DirectoryBelowVolumeRoot.allCases)
    func `A directory below the root of its volume is not a root directory`(
        directory: DirectoryBelowVolumeRoot
    ) throws {

        let volume = try volumeRoot(of: workspace.root)
        let componentsBelowVolume = workspace.root.components.dropFirst(volume.components.count)
        let componentCount = switch directory {
            case .oneComponentAncestor: 1
            case .twoComponentAncestor: 2
            case .workspace: componentsBelowVolume.count
        }
        if directory != .workspace, componentCount >= componentsBelowVolume.count {
            try Test.cancel("The workspace has no ancestor at depth \(componentCount) below the root")
        }
        let path = volume.appending(componentsBelowVolume.prefix(componentCount))
        let handle = try openForAttributes(path)

        #expect(!IsRootDirectory(handle.unsafeRawHandle))

        try handle.close()

    }

}

#endif
