import FileSystemCore
import SystemPackage
import PlatformCLib


extension CopyItemHandler {

    enum ItemName {
        case copyRoot
        case name(FilePath.Component)
        init(_ name: FilePath.Component?) {
            self = name.map { .name($0) } ?? .copyRoot
        }
        var isCopyRoot: Bool {
            switch self {
                case .copyRoot: true
                case .name: false
            }
        }
    }


    enum DstTmpItemName {
        case name(FilePath.Component)
        case fullPath(FilePath)
    }


    enum NameResolveContext: ~Escapable {
        case src(UnsafeUnownedSystemHandle?)
        case dst(UnsafeUnownedSystemHandle?)
        var parentDirHandle: UnsafeUnownedSystemHandle? {
            @_lifetime(copy self) get {
                switch self {
                    case .src(let handle): return handle
                    case .dst(let handle): return handle
                }
            }
        }
    }


    enum ResolvedItemName: ~Escapable {
        case fullPath(FilePath)
        case dirRelative(FilePath.Component, UnsafeUnownedSystemHandle)
        var path: FilePath {
            switch self {
                case .fullPath(let path): path
                case .dirRelative(let name, _): .init(root: nil, components: name)
            }
        }
        var dirHandle: UnsafeUnownedSystemHandle? {
            @_lifetime(copy self) get {
                switch self {
                    case .fullPath: nil
                    case .dirRelative(_, let handle): handle
                }
            }
        }
    }


    @_lifetime(copy context)
    func resolveItemName(
        _ itemName: ItemName,
        relativeTo context: NameResolveContext,
    ) -> ResolvedItemName {
        switch itemName {
            case .copyRoot: 
                precondition(context.parentDirHandle == nil, "parentDirHandle must be nil for copyRoot case")
                return switch context {
                    case .src: .fullPath(srcAbsolutePath(of: ""))
                    case .dst: .fullPath(dstAbsolutePath(of: ""))
                }
            case .name(let name): 
                precondition(context.parentDirHandle != nil, "parentDirHandle must be provided for name case")
                return .dirRelative(name, context.parentDirHandle!)
        }
    }


    @_lifetime(copy dstParentDirHandle)
    func resolveItemName(_ tmpItemName: DstTmpItemName, dstParentDirHandle: UnsafeUnownedSystemHandle?) -> ResolvedItemName {
        switch tmpItemName {
            case .name(let name): 
                precondition(dstParentDirHandle != nil, "parentDirHandle must be provided for name case")
                return .dirRelative(name, dstParentDirHandle!)
            case .fullPath(let path):
                precondition(dstParentDirHandle == nil, "parentDirHandle must be nil for fullPath case")
                return .fullPath(path)
        }
    }


    struct TmpItemResult<R: ~Copyable>: ~Copyable {
        let tmpItemName: DstTmpItemName
        let result: R
    }


    static func withTmpItemName<R: ~Copyable>(
        baseOn resolvedItemName: ResolvedItemName, 
        operation: (FilePath, UnsafeUnownedSystemHandle?) throws(LowLevelError) -> R
    ) throws(LowLevelError) -> TmpItemResult<R> {
        if let parentHandle = resolvedItemName.dirHandle {
            for _ in 0 ..< 24 {
                do {
                    let tmpName = makeRandomTmpName(baseOn: resolvedItemName.path)
                    let result = try operation(tmpName, parentHandle)
                    return .init(tmpItemName: .name(tmpName.lastComponent!), result: result)
                } catch where error.kind == .alreadyExists { /* try again */ }
            }
        } else {
            for _ in 0 ..< 24 {
                do {
                    let tmpFullPath = makeRandomTmpName(baseOn: resolvedItemName.path)
                    let result = try operation(tmpFullPath, nil)
                    return .init(tmpItemName: .fullPath(tmpFullPath), result: result)
                } catch where error.kind == .alreadyExists { /* try again */ }
            }
        }
        throw .init(kind: .alreadyExists)
    }

}



extension CopyItemHandler {

    fileprivate static func makeRandomTmpName(baseOn path: FilePath) -> FilePath {

        assert(path.lastComponent != nil, "base path for temp file name must not be empty")

        #if canImport(WinSDK)
        let pid = GetCurrentProcessId()
        #else 
        let pid = getpid()
        #endif
        // ASCII only: every character is a single code unit in both UTF-8 and UTF-16
        let suffix = ".tmp-\(pid)-\(String(UInt32.random(in: 0 ... .max), radix: 16))"

        #if canImport(WinSDK)

        let pathCount = path.length
        let suffixBytes = suffix.utf8Span.span

        return withUnsafeTemporaryAllocation(of: WCHAR.self, capacity: pathCount + suffixBytes.count + 1) { buffer in
            path.withPlatformString { buffer.baseAddress!.initialize(from: $0, count: pathCount) }
            for i in suffixBytes.indices {
                buffer.initializeElement(at: pathCount + i, to: WCHAR(suffixBytes[i]))
            }
            buffer.initializeElement(at: pathCount + suffixBytes.count, to: 0)
            return FilePath(platformString: buffer.baseAddress!)
        }
        #else

        let pathCount = path.length
        let suffixCount = suffix.utf8.count

        return withUnsafeTemporaryAllocation(of: CChar.self, capacity: pathCount + suffixCount + 1) { buffer in
            let str = buffer.baseAddress!
            path.withPlatformString { str.initialize(from: $0, count: pathCount) }
            // the suffix is copied together with its null terminator
            suffix.withCString { (str + pathCount).initialize(from: $0, count: suffixCount + 1) }
            return FilePath(platformString: str)
        }

        #endif

    }

}
