/// The scope of extended attributes to list or read.
public enum ExtendedAttributeScope: Hashable, Sendable {

    /// User-defined extended attributes.
    ///
    /// - On Linux and Android, includes only attributes in the `user.` namespace.
    /// - On FreeBSD, queries `EXTATTR_NAMESPACE_USER` (FreeBSD hasn't been built or tested yet).
    /// - On Apple platforms and Windows, there is no separate kernel namespace for user attributes,
    ///   so this returns all visible extended attributes (the same as ``all``).
    case user

    /// All extended attributes visible to the current process.
    ///
    /// - On Linux and Android, includes all namespaces returned by the system.
    /// - On FreeBSD, queries both `EXTATTR_NAMESPACE_USER` and `EXTATTR_NAMESPACE_SYSTEM`, skipping
    ///   the system namespace if permission is denied (FreeBSD hasn't been built or tested yet).
    /// - On Apple platforms and Windows, returns all visible extended attributes.
    case all

}



extension ExtendedAttributeScope: CustomStringConvertible {

    public var description: String {
        switch self {
            case .user: "user"
            case .all: "all"
        }
    }

}
