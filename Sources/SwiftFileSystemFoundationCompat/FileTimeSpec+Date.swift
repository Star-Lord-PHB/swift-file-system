import struct Foundation.Date
import struct Foundation.TimeInterval
import struct FileSystemCore.FileTimeSpec



extension Date {
    @usableFromInline static var timeIntervalBetween1601AndReferenceDate: TimeInterval { 12622780800 }
}



extension FileTimeSpec {
    
    /// Creates a ``FileTimeSpec`` from a [`Date`].
    /// 
    /// [`Date`]: https://developer.apple.com/documentation/foundation/date
    public init(from date: Date) {
        #if canImport(WinSDK)
        let timeInterval = date.timeIntervalSinceReferenceDate + Date.timeIntervalBetween1601AndReferenceDate
        #else
        let timeInterval = date.timeIntervalSinceReferenceDate + Date.timeIntervalBetween1970AndReferenceDate
        #endif
        let seconds = Int(timeInterval)
        let nanoseconds = Int((timeInterval - TimeInterval(seconds)) * 1_000_000_000)
        self.init(seconds: seconds, nanoseconds: nanoseconds)
    }
    
    
    /// Converts the ``FileTimeSpec`` into a [`Date`].
    /// 
    /// [`Date`]: https://developer.apple.com/documentation/foundation/date
    @inlinable
    public var date: Date {
        #if canImport(WinSDK)
        .init(timeIntervalSinceReferenceDate: TimeInterval(seconds) - Date.timeIntervalBetween1601AndReferenceDate + TimeInterval(nanoseconds) / 1_000_000_000)
        #else
        .init(timeIntervalSinceReferenceDate: TimeInterval(seconds) - Date.timeIntervalBetween1970AndReferenceDate + TimeInterval(nanoseconds) / 1_000_000_000)
        #endif
    }
    
}
