import PlatformCLib
import SystemPackage


extension String {

    package func withCStringTypedThrow<R: ~Copyable, Encoding: _UnicodeEncoding, E: Error>(encodedAs encoding: Encoding.Type, _ body: (UnsafePointer<Encoding.CodeUnit>) throws(E) -> R) throws(E) -> R {
        do {
            var result: R?
            try self.withCString(encodedAs: encoding) { ptr in 
                result = try body(ptr)
            }
            return result!
        } catch let error as E {
            throw error
        } catch {
            fatalError("Expect error of type \(E.self), but got: \(error)")
        }
    }

}



extension FilePath {

    package func withPlatformStringTypedThrow<R: ~Copyable, E: Error>(_ body: (UnsafePointer<SystemPackage.CInterop.PlatformChar>) throws(E) -> R) throws(E) -> R {
        do {
            var result: R?
            try self.withPlatformString { ptr in 
                result = try body(ptr)
            }
            return result!
        } catch let error as E {
            throw error
        } catch {
            fatalError("Expect error of type \(E.self), but got: \(error)")
        }
    }

}



package func withUnsafeOptionalPointer<V: ~Copyable, R: ~Copyable, E: Error>(
    to value: borrowing V?, 
    _ body: (UnsafePointer<V>?) throws(E) -> R
) throws(E) -> R {
    switch value {
        case .some(let v):
            return try withUnsafePointer(to: v) { (ptr) throws(E) in 
                try body(ptr)
            }
        case .none:
            return try body(nil)
    }
}



/// What came of one call of the operation given to
/// ``withUnsafeTemporaryAllocationRetrying(of:initialCapacity:operation:)``.
package enum TemporaryAllocationAttemptOutcome<Result: ~Copyable>: ~Copyable {
    /// The buffer was too small, or may have been, for a function that cuts its result short to fit. The next buffer
    /// has `requiredCapacity` when it is larger than this one, and twice the capacity of this one otherwise, including
    /// when it is `nil`.
    case retry(requiredCapacity: Int?)
    /// The operation is done, with this result.
    case result(Result)
}


/// Calls `operation` with a temporary buffer of `initialCapacity` instances of `T`, and again with a larger buffer for
/// as long as it answers that the buffer was too small, then returns its result.
///
/// This serves the C functions that copy a result of no fixed size into a buffer of the caller and, when it does not
/// fit, fail, report the size they need, or cut it short. The result can grow between two calls, as when another
/// thread changes the working directory, so even a buffer of the size a call reported can be too small for the next. As with
/// `withUnsafeTemporaryAllocation(of:capacity:_:)`, each buffer is uninitialized and lives only until `operation`
/// returns.
package func withUnsafeTemporaryAllocationRetrying<T, R: ~Copyable, E: Error>(
    of type: T.Type,
    initialCapacity: Int,
    operation: (UnsafeMutableBufferPointer<T>) throws(E) -> TemporaryAllocationAttemptOutcome<R>
) throws(E) -> R {
    precondition(initialCapacity > 0, "The initial capacity must be positive")
    var capacity = initialCapacity
    while true {
        let outcome: TemporaryAllocationAttemptOutcome<R>
        do {
            // The closure of `withUnsafeTemporaryAllocation` cannot throw `E` in Swift 6.2, so the error passes
            // through it untyped.
            outcome = try withUnsafeTemporaryAllocation(of: type, capacity: capacity) { buffer in
                try operation(buffer)
            }
        } catch let error as E {
            throw error
        } catch {
            fatalError("Expect error of type \(E.self), but got: \(error)")
        }
        switch consume outcome {
            case .result(let result):
                return result
            case .retry(let requiredCapacity):
                if let requiredCapacity, requiredCapacity > capacity {
                    capacity = requiredCapacity
                } else {
                    capacity *= 2
                }
        }
    }
}
