#if !canImport(WinSDK)

import SystemPackage
import PlatformCLib



/// Events that can be observed on a file handle through the `poll` system call.
public struct PosixPollEvent: OptionSet, Sendable {
    public let rawValue: Int16
    public init(rawValue: Int16) {
        self.rawValue = rawValue
    }
    /// The file descriptor is readable (`POLLIN`).
    public static var pollIn: PosixPollEvent { .init(rawValue: .init(POLLIN)) }
    /// There is some exceptional condition on the file descriptor (`POLLPRI`).
    public static var pollPri: PosixPollEvent { .init(rawValue: .init(POLLPRI)) }
    /// The file descriptor is writable (`POLLOUT`).
    public static var pollOut: PosixPollEvent { .init(rawValue: .init(POLLOUT)) }
    /// An error condition has occurred on the file descriptor (`POLLERR`).
    public static var pollErr: PosixPollEvent { .init(rawValue: .init(POLLERR)) }
    /// The file descriptor is closed (`POLLHUP`).
    public static var pollHup: PosixPollEvent { .init(rawValue: .init(POLLHUP)) }
    /// The file descriptor is invalid (`POLLNVAL`).
    public static var pollNVal: PosixPollEvent { .init(rawValue: .init(POLLNVAL)) }
    /// The file descriptor is readable (`POLLRDNORM`).
    public static var pollRdNorm: PosixPollEvent { .init(rawValue: .init(POLLRDNORM)) }
    /// Priority band data can be read (`POLLRDBAND`).
    public static var pollRdBand: PosixPollEvent { .init(rawValue: .init(POLLRDBAND)) }
    /// The file descriptor is writable (`POLLWRNORM`).
    public static var pollWrNorm: PosixPollEvent { .init(rawValue: .init(POLLWRNORM)) }
    /// Priority band data can be written (`POLLWRBAND`).
    public static var pollWrBand: PosixPollEvent { .init(rawValue: .init(POLLWRBAND)) }
}



/// Events to monitor on a nonblocking file handle
public struct PosixPollEventToMonitor: OptionSet, Sendable {

    public let rawValue: Int16

    public init(rawValue: Int16) {
        self.rawValue = rawValue
    }

    /// Monitor for read events
    public static var read: PosixPollEventToMonitor { .init(rawValue: Int16(POLLIN)) }
    /// Monitor for write events
    public static var write: PosixPollEventToMonitor { .init(rawValue: Int16(POLLOUT)) }
    /// Monitor for both read and write events
    public static var readWrite: PosixPollEventToMonitor { [.read, .write] }

}



extension UnsafeSystemHandle {

    /// Polls the file handle for the specified events, waiting for a specified time.
    /// - Parameters:
    ///   - listening: The events to listen for on the file handle
    ///   - waitMilliseconds: The maximum time to wait for an event, in milliseconds. If `nil`, waits indefinitely.
    /// - Returns: A `PosixPollEvent` representing the events that occurred, or `nil` if the wait timed out.
    public func poll(listening: PosixPollEventToMonitor, waitMilliseconds: CInt? = nil) throws(LowLevelError) -> PosixPollEvent? {

        var pollDescriptor = pollfd(
            fd: self.unsafeRawHandle,
            events: listening.rawValue,
            revents: 0
        )

        let timeout = waitMilliseconds.map { CInt($0) } ?? -1

        let result = PlatformCLib.poll(&pollDescriptor, 1, timeout)
        guard result != 0 else {
            // timeout
            return nil
        }
        guard result > 0 else {
            try LowLevelError.assertError()
        }

        return .init(rawValue: pollDescriptor.revents)

    }

}

#endif
