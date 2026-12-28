import SystemPackage
import FileSystemCore



extension FileSystem {

    public func extendedAttribute(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) throws(PlatformError) -> ByteBuffer? {
        try catchLowLevelError(operation: .fetchExtendedAttribute(path, attributeName: name, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try Self.readSingleExtendedAttribute(ofItemAt: path, name: name, followSymlink: followSymlink)
        }
    }


    public func withExtendedAttribute<R: ~Copyable>(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool = true,
        _ body: (RawSpan?) throws -> R
    ) throws -> R {

        #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD) || canImport(WinSDK)

        let bodyResult = try catchLowLevelError(operation: .fetchExtendedAttribute(path, attributeName: name, followSymlink: followSymlink)) { () throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android)

            return try InternalFS.withExtendedAttribute(
                forItemAt: path,
                name: name.rawBytes,
                followSymlink: followSymlink
            ) { span in
                Result { try body(span) }
            }

            #elseif os(FreeBSD)

            return try InternalFS.withExtendedAttribute(
                forItemAt: path,
                name: name.rawBytes,
                namespace: name.freebsdNamespace,
                followSymlink: followSymlink
            ) { span in
                Result { try body(span) }
            }

            #elseif canImport(WinSDK)

            try name.validateWindowsName()
            return try InternalFS.withExtendedAttributes(
                forItemAt: path,
                followSymlink: followSymlink
            ) { listView in
                Result {
                    if let entry = listView.first(where: { name.matchesWindowsName($0.name) }) {
                        return try body(entry.value)
                    }
                    return try body(nil)
                }
            }

            #endif

        }

        return try bodyResult.get()

        #else

        throw PlatformError(lowLevelError: .init(kind: .unsupported), operation: .fetchExtendedAttribute(path, attributeName: name, followSymlink: followSymlink))

        #endif

    }


    public func setExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        value: RawSpan,
        followSymlink: Bool = true
    ) throws(PlatformError) {

        try catchLowLevelError(operation: .setExtendedAttribute(path, attributeName: name, followSymlink: followSymlink)) { () throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android)
            try InternalFS.setExtendedAttribute(
                forItemAt: path,
                name: name.rawBytes,
                value: value,
                followSymlink: followSymlink
            )

            #elseif os(FreeBSD)

            try InternalFS.setExtendedAttribute(
                forItemAt: path,
                name: name.rawBytes,
                namespace: name.freebsdNamespace,
                value: value,
                followSymlink: followSymlink
            )

            #elseif canImport(WinSDK)

            try name.validateWindowsName()
            guard value.byteCount > 0 else {
                throw .init(kind: .unsupported)
            }
            var list = WindowsRawExtendedAttributeList()
            try list.append(name: name.rawBytes, value: value)
            try InternalFS.setExtendedAttributes(forItemAt: path, with: list, followSymlink: followSymlink)

            #else

            throw .init(kind: .unsupported)

            #endif

        }

    }


    public func removeExtendedAttribute(
        forItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool = true
    ) throws(PlatformError) {

        try catchLowLevelError(operation: .removeExtendedAttribute(path, attributeName: name, followSymlink: followSymlink)) { () throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android)

            do throws(LowLevelError) {
                try InternalFS.removeExtendedAttribute(
                    forItemAt: path,
                    name: name.rawBytes,
                    followSymlink: followSymlink
                )
            } catch where error.kind == .extendedAttributeNotFound {
                return
            }

            #elseif os(FreeBSD)

            do throws(LowLevelError) {
                try InternalFS.removeExtendedAttribute(
                    forItemAt: path,
                    name: name.rawBytes,
                    namespace: name.freebsdNamespace,
                    followSymlink: followSymlink
                )
            } catch where error.kind == .extendedAttributeNotFound {
                return
            }

            #elseif canImport(WinSDK)

            try name.validateWindowsName()
            var list = WindowsRawExtendedAttributeList()
            try list.appendDeletion(for: name.rawBytes)
            try InternalFS.setExtendedAttributes(forItemAt: path, with: list, followSymlink: followSymlink)

            #else

            throw .init(kind: .unsupported)

            #endif

        }

    }


    public func extendedAttributeNames(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope = .user,
        followSymlink: Bool = true
    ) throws(PlatformError) -> [PlatformExtendedAttributeName] {
        try catchLowLevelError(operation: .listExtendedAttributeNames(path, scope: scope, followSymlink: followSymlink)) { () throws(LowLevelError) in
            try Self.listExtendedAttributeNames(ofItemAt: path, scope: scope, followSymlink: followSymlink)
        }
    }


    public func extendedAttributes(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope = .user,
        followSymlink: Bool = true
    ) throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {

        try catchLowLevelError(operation: .fetchExtendedAttributes(path, scope: scope, followSymlink: followSymlink)) { () throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

            let names = try Self.listExtendedAttributeNames(
                ofItemAt: path,
                scope: scope,
                followSymlink: followSymlink
            )

            var result = [PlatformExtendedAttributeName: ByteBuffer]()
            result.reserveCapacity(names.count)

            for name in names {
                if let value = try Self.readSingleExtendedAttribute(
                    ofItemAt: path,
                    name: name,
                    followSymlink: followSymlink
                ) {
                    result[name] = value
                }
            }

            return result

            #elseif canImport(WinSDK)

            let list = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: followSymlink)
            var result = [PlatformExtendedAttributeName: ByteBuffer]()
            list.forEach { entry in
                let entryName = PlatformExtendedAttributeName(rawBytes: entry.name)
                result[entryName] = ByteBuffer(entry.value)
            }
            return result

            #else

            throw .init(kind: .unsupported)

            #endif

        }

    }


    public func extendedAttributes(
        ofItemAt path: FilePath,
        names: some Sequence<PlatformExtendedAttributeName>,
        followSymlink: Bool = true
    ) throws(PlatformError) -> [PlatformExtendedAttributeName: ByteBuffer] {

        try catchLowLevelError(operation: .fetchExtendedAttributes(path, followSymlink: followSymlink)) { () throws(LowLevelError) in

            #if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

            var seen = Set<PlatformExtendedAttributeName>()
            var result = [PlatformExtendedAttributeName: ByteBuffer]()

            for name in names {
                guard seen.insert(name).inserted else { continue }
                if let value = try Self.readSingleExtendedAttribute(
                    ofItemAt: path,
                    name: name,
                    followSymlink: followSymlink
                ) {
                    result[name] = value
                }
            }

            return result

            #elseif canImport(WinSDK)

            var iterator = names.makeIterator()
            guard let first = iterator.next() else {
                return [:]
            }
            var requested = Set<PlatformExtendedAttributeName>()
            try first.validateWindowsName()
            requested.insert(first)
            while let name = iterator.next() {
                try name.validateWindowsName()
                requested.insert(name)
            }

            let list = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: followSymlink)
            var result = [PlatformExtendedAttributeName: ByteBuffer]()

            list.forEach { entry in
                let entryName = PlatformExtendedAttributeName(rawBytes: entry.name)
                if requested.contains(entryName) {
                    result[entryName] = ByteBuffer(entry.value)
                }
            }

            return result

            #else

            throw .init(kind: .unsupported)

            #endif

        }

    }

}



extension FileSystem {

    // Reads a single extended attribute value by path, returning `nil` if absent.
    private static func readSingleExtendedAttribute(
        ofItemAt path: FilePath,
        name: PlatformExtendedAttributeName,
        followSymlink: Bool
    ) throws(LowLevelError) -> ByteBuffer? {

        #if canImport(Darwin) || os(Linux) || os(Android)

        return try InternalFS.readExtendedAttributeRetrying(
            querySize: { () throws(LowLevelError) in
                try InternalFS.getExtendedAttributeSize(
                    forItemAt: path,
                    name: name.rawBytes,
                    followSymlink: followSymlink
                )
            },
            readInto: { buffer throws(LowLevelError) in
                try InternalFS.readExtendedAttribute(
                    forItemAt: path,
                    name: name.rawBytes,
                    into: buffer,
                    followSymlink: followSymlink
                )
            }
        )

        #elseif os(FreeBSD)

        return try InternalFS.readExtendedAttributeRetrying(
            querySize: { () throws(LowLevelError) in
                try InternalFS.getExtendedAttributeSize(
                    forItemAt: path,
                    name: name.rawBytes,
                    namespace: name.freebsdNamespace,
                    followSymlink: followSymlink
                )
            },
            readInto: { buffer throws(LowLevelError) in
                try InternalFS.readExtendedAttribute(
                    forItemAt: path,
                    name: name.rawBytes,
                    namespace: name.freebsdNamespace,
                    into: buffer,
                    followSymlink: followSymlink
                )
            }
        )

        #elseif canImport(WinSDK)

        try name.validateWindowsName()
        let list = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: followSymlink)
        if let entry = list.first(where: { name.matchesWindowsName($0.name) }) {
            return ByteBuffer(entry.value)
        }
        return nil

        #else

        throw .init(kind: .unsupported)

        #endif

    }


    // Lists extended attribute names by path filtered by `scope`.
    private static func listExtendedAttributeNames(
        ofItemAt path: FilePath,
        scope: ExtendedAttributeScope,
        followSymlink: Bool
    ) throws(LowLevelError) -> [PlatformExtendedAttributeName] {

        #if canImport(Darwin)

        let list = try InternalFS.listExtendedAttributes(forItemAt: path, followSymlink: followSymlink)
        return list.map { PlatformExtendedAttributeName(rawBytes: $0) }

        #elseif os(Linux) || os(Android)

        let list = try InternalFS.listExtendedAttributes(forItemAt: path, followSymlink: followSymlink)
        switch scope {
            case .user:
                return list.compactMap { rawName in
                    let candidate = PlatformExtendedAttributeName(rawBytes: rawName)
                    return candidate.isLinuxUserNamespace ? candidate : nil
                }
            case .all:
                return list.map { PlatformExtendedAttributeName(rawBytes: $0) }
        }

        #elseif os(FreeBSD)

        var names = [PlatformExtendedAttributeName]()
        
        let userList = try InternalFS.listExtendedAttributes(
            forItemAt: path,
            namespace: .user,
            followSymlink: followSymlink
        )
        userList.forEach { rawName in
            names.append(PlatformExtendedAttributeName(rawBytes: rawName, freebsdNamespace: .user))
        }

        if scope == .all {
            do throws(LowLevelError) {
                let systemList = try InternalFS.listExtendedAttributes(
                    forItemAt: path,
                    namespace: .system,
                    followSymlink: followSymlink
                )
                systemList.forEach { rawName in
                    names.append(PlatformExtendedAttributeName(rawBytes: rawName, freebsdNamespace: .system))
                }
            } catch where error.kind == .permissionDenied {
                // Non-privileged processes cannot list the system namespace; mirror Linux `listxattr` by omitting it.
            }
        }

        return names

        #elseif canImport(WinSDK)

        let list = try InternalFS.getExtendedAttributes(forItemAt: path, followSymlink: followSymlink)
        return list.map { PlatformExtendedAttributeName(rawBytes: $0.name) }

        #else

        throw .init(kind: .unsupported)

        #endif

    }

}
