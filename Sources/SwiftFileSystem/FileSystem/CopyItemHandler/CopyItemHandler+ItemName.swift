import FileSystemCore
import SystemPackage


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
                    let tmpName = makeRandomTmpName()
                    let result = try operation(.init(root: nil, components: tmpName), parentHandle)
                    return .init(tmpItemName: .name(tmpName), result: result)
                } catch where error.kind == .alreadyExists { /* try again */ }
            }
        } else {
            assert(resolvedItemName.path.lastComponent != nil, "the temp item of the copy root needs a parent directory")
            let parentPath = resolvedItemName.path.removingLastComponent()
            for _ in 0 ..< 24 {
                do {
                    let tmpFullPath = parentPath.appending(makeRandomTmpName())
                    let result = try operation(tmpFullPath, nil)
                    return .init(tmpItemName: .fullPath(tmpFullPath), result: result)
                } catch where error.kind == .alreadyExists { /* try again */ }
            }
        }
        throw .init(kind: .alreadyExists)
    }


    fileprivate static func makeRandomTmpName() -> FilePath.Component {
        let random = String(UInt64.random(in: 0 ..< 1 << 48), radix: 16)
        return .init(".~swiftfs-" + String(repeating: "0", count: 12 - random.count) + random + ".tmp")!
    }

}
