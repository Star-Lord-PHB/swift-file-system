#if canImport(Darwin) || os(Linux) || os(Android) || os(FreeBSD)

import PlatformCLib



extension InternalFS {

    // Validates that `name` is non-empty and contains no embedded NUL byte, copies it into a NUL-terminated
    // stack buffer, and passes the resulting C string pointer to `body`.
    internal static func withValidatedXattrNameCString<R: ~Copyable>(
        _ name: RawSpan,
        _ body: (UnsafePointer<CChar>) throws(LowLevelError) -> R
    ) throws(LowLevelError) -> R {
        let count = name.byteCount
        guard count > 0 else {
            throw .init(kind: .invalidInput)
        }
        for index in 0 ..< count {
            if name.unsafeLoad(fromByteOffset: index, as: UInt8.self) == 0 {
                throw .init(kind: .invalidInput)
            }
        }
        do {
            return try withUnsafeTemporaryAllocation(of: CChar.self, capacity: count + 1) { buffer in
                name.withUnsafeBytes { src in
                    if let srcBase = src.baseAddress {
                        UnsafeMutableRawPointer(buffer.baseAddress!).copyMemory(from: srcBase, byteCount: count)
                    }
                }
                buffer[count] = 0
                return try body(UnsafePointer(buffer.baseAddress!))
            }
        } catch let error as LowLevelError {
            throw error
        } catch {
            fatalError("Expected error of type LowLevelError, but got: \(error)")
        }
    }

    // Reads an extended attribute into a temporary buffer (starting with a small stack buffer and retrying with
    // larger buffers on growth) and passes a `RawSpan?` (`nil` if absent) to `body`.
    internal static func withExtendedAttributeRetrying<R: ~Copyable>(
        querySize: () throws(LowLevelError) -> Int,
        readInto: (UnsafeMutableRawBufferPointer) throws(LowLevelError) -> Int,
        _ body: (RawSpan?) -> R
    ) throws(LowLevelError) -> R {

        let initialStackSize = 512
        var lastError = LowLevelError(kind: .insufficientBuffer)

        let fastAttempt = withUnsafeTemporaryAllocation(
            of: UInt8.self,
            capacity: initialStackSize
        ) { buf in

            let rawBuf = UnsafeMutableRawBufferPointer(buf)
            let bytesRead: Int
            do throws(LowLevelError) {
                bytesRead = try readInto(rawBuf)
            } catch {
                if error.kind == .extendedAttributeNotFound {
                    return .success(nil)
                }
                return .failure(error)
            }

            #if os(FreeBSD)
            // FreeBSD's extattr_get_* silently truncates when the buffer is too small instead of failing with ERANGE,
            // so a completely filled buffer must fall back to querying the size and retrying.
            if bytesRead == initialStackSize {
                return .failure(LowLevelError(kind: .insufficientBuffer))
            }
            #endif

            let span = RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: rawBuf.baseAddress, count: bytesRead))
            return .success(body(span))

        } as Result<R?, LowLevelError>

        switch consume fastAttempt {
            case .success(.some(let result)):
                return result
            case .success(.none):
                return body(nil)
            case .failure(let error):
                guard error.kind == .insufficientBuffer else {
                    throw error
                }
                lastError = error
        }

        var lastSize = initialStackSize

        for _ in 0 ..< 8 {

            let reportedSize: Int
            do throws(LowLevelError) {
                reportedSize = try querySize()
            } catch {
                if error.kind == .extendedAttributeNotFound {
                    return body(nil)
                }
                throw error
            }
            guard reportedSize > 0 else {
                return body(RawSpan())
            }

            #if os(FreeBSD)
            let minSize = reportedSize + 1
            #else
            let minSize = reportedSize
            #endif
            let doubled = min(lastSize * 2, 1 << 26)
            let size = max(minSize, doubled)
            lastSize = size

            let attempt = withUnsafeTemporaryAllocation(
                of: UInt8.self,
                capacity: size
            ) { buf in
                let rawBuf = UnsafeMutableRawBufferPointer(buf)
                let bytesRead: Int
                do throws(LowLevelError) {
                    bytesRead = try readInto(rawBuf)
                } catch {
                    if error.kind == .extendedAttributeNotFound {
                        return .success(nil)
                    }
                    return .failure(error)
                }
                #if os(FreeBSD)
                if bytesRead == size {
                    return .failure(LowLevelError(kind: .insufficientBuffer))
                }
                #endif
                let span = RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: rawBuf.baseAddress, count: bytesRead))
                return .success(body(span))
            } as Result<R?, LowLevelError>

            switch consume attempt {
                case .success(.some(let result)):
                    return result
                case .success(.none):
                    return body(nil)
                case .failure(let error):
                    guard error.kind == .insufficientBuffer else {
                        throw error
                    }
                    lastError = error
            }

        }

        throw lastError

    }

    // Queries the value size, allocates a `ByteBuffer`, and retries up to 8 rounds if the attribute grows between calls.
    // Returns `nil` when the attribute does not exist (`.extendedAttributeNotFound`).
    package static func readExtendedAttributeRetrying(
        querySize: () throws(LowLevelError) -> Int,
        readInto: (consuming MutableRawSpan) throws(LowLevelError) -> Int
    ) throws(LowLevelError) -> ByteBuffer? {
        var lastError = LowLevelError(kind: .insufficientBuffer)
        var lastSize = 0
        for _ in 0 ..< 8 {
            let reportedSize: Int
            do throws(LowLevelError) {
                reportedSize = try querySize()
            } catch where error.kind == .extendedAttributeNotFound {
                return nil
            }
            guard reportedSize > 0 else {
                return ByteBuffer()
            }
            #if os(FreeBSD)
            // FreeBSD's extattr_get_* silently truncates when the buffer is too small instead of failing with ERANGE,
            // so reserve one extra byte and retry whenever the buffer is completely filled.
            let minSize = reportedSize + 1
            #else
            let minSize = reportedSize
            #endif
            let doubled = lastSize > 0 ? min(lastSize * 2, 1 << 26) : minSize
            let size = max(minSize, doubled)
            lastSize = size

            var buffer = ByteBuffer(count: size)
            do throws(LowLevelError) {
                let bytesRead = try readInto(buffer.mutableBytes)
                #if os(FreeBSD)
                if bytesRead == size {
                    continue
                }
                #endif
                if bytesRead < size {
                    buffer.removeLast(size - bytesRead)
                }
                return buffer
            } catch where error.kind == .extendedAttributeNotFound {
                return nil
            } catch where error.kind == .insufficientBuffer {
                lastError = error
                continue
            }
        }
        throw lastError
    }

    // Queries the list size, allocates a buffer, and retries up to 8 rounds if the attribute list grows between calls.
    internal static func listExtendedAttributesRetrying(
        querySize: () throws(LowLevelError) -> Int,
        readInto: (UnsafeMutableRawBufferPointer) throws(LowLevelError) -> Int
    ) throws(LowLevelError) -> PosixRawExtendedAttributeNameList {
        var lastError = LowLevelError(kind: .insufficientBuffer)
        var lastSize = 0
        for _ in 0 ..< 8 {
            let reportedSize = try querySize()
            guard reportedSize > 0 else {
                return PosixRawExtendedAttributeNameList()
            }
            #if os(FreeBSD)
            // FreeBSD's extattr_list_fd silently truncates when the buffer is too small instead of failing with ERANGE,
            // so reserve one extra byte and retry whenever the buffer is completely filled.
            let minSize = reportedSize + 1
            #else
            let minSize = reportedSize
            #endif
            let doubled = lastSize > 0 ? min(lastSize * 2, 1 << 26) : minSize
            let size = max(minSize, doubled)
            lastSize = size

            let buffer = UnsafeOwnedMutableRawAutoPointer.swiftAllocate(byteCount: size, alignment: 1)
            do throws(LowLevelError) {
                let bytesRead = try readInto(UnsafeMutableRawBufferPointer(start: buffer.unsafeRawPtr, count: size))
                #if os(FreeBSD)
                if bytesRead == size {
                    continue
                }
                #endif
                return PosixRawExtendedAttributeNameList(
                    uncheckedBuffer: .some(UnsafeOwnedRawAutoPointer(consume buffer)),
                    byteCount: bytesRead
                )
            } catch where error.kind == .insufficientBuffer {
                lastError = error
                continue
            }
        }
        throw lastError
    }

}

#endif
