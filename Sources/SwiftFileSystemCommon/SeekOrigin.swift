/// The point that a seek offset is relative to
public enum SeekOrigin: Sendable, Hashable {

    /// Seek relative to the beginning of the file
    case beginning
    /// Seek relative to the current position in the file
    case current
    /// Seek relative to the end of the file
    case end

    /// The native whence for this origin.
    public var platformSeekWhence: UnsafeSystemHandle.PlatformSeekWhence {
        switch self {
            case .beginning: .beginning
            case .current: .current
            case .end: .end
        }
    }

}



extension SeekOrigin: CustomStringConvertible {

    public var description: String {
        switch self {
            case .beginning: "beginning"
            case .current: "current"
            case .end: "end"
        }
    }

}
