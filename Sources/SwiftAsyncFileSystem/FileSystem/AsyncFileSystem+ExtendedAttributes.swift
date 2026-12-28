import SwiftFileSystem



extension AsyncFileSystem {

    @concurrent
    public func extendedAttribute(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) async throws(PlatformError) -> ByteBuffer? {
        try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.extendedAttribute(ofItemAt: path, name: name, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .fetchExtendedAttribute(path, attributeName: name, followSymlink: followSymlink))
    }

    @concurrent
    public func withExtendedAttribute<R: ~Copyable>(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool = true,
        _ body: (RawSpan?) throws -> R
    ) async throws -> R {
        try await executor.runCancellable {
            try fileSystem.withExtendedAttribute(
                ofItemAt: path,
                name: name,
                followSymlink: followSymlink,
                body
            )
        }.get(mappingCancellation: PlatformError.taskCancelled(operation: .fetchExtendedAttribute(path, attributeName: name, followSymlink: followSymlink)))
    }

    @concurrent
    public func setExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        value: RawSpan,
        followSymlink: Bool = true
    ) async throws(PlatformError) {
        try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.setExtendedAttribute(
                forItemAt: path,
                name: name,
                value: value,
                followSymlink: followSymlink
            )
        }.getThrowingPlatformError(operation: .setExtendedAttribute(path, attributeName: name, followSymlink: followSymlink))
    }

    @concurrent
    public func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) async throws(PlatformError) {
        try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.removeExtendedAttribute(forItemAt: path, name: name, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .removeExtendedAttribute(path, attributeName: name, followSymlink: followSymlink))
    }

    @concurrent
    public func extendedAttributeNames(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope = .user,
        followSymlink: Bool = true
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName] {
        try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.extendedAttributeNames(ofItemAt: path, scope: scope, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .listExtendedAttributeNames(path, scope: scope, followSymlink: followSymlink))
    }

    @concurrent
    public func extendedAttributes(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope = .user,
        followSymlink: Bool = true
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {
        try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.extendedAttributes(ofItemAt: path, scope: scope, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .fetchExtendedAttributes(path, scope: scope, followSymlink: followSymlink))
    }

    @concurrent
    public func extendedAttributes(
        ofItemAt path: FilePath,
        names: some Sequence<PlatformExtendedAttributeName>,
        followSymlink: Bool = true
    ) async throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {
        try await executor.runCancellable { () throws(PlatformError) in
            try fileSystem.extendedAttributes(ofItemAt: path, names: names, followSymlink: followSymlink)
        }.getThrowingPlatformError(operation: .fetchExtendedAttributes(path, followSymlink: followSymlink))
    }

}
