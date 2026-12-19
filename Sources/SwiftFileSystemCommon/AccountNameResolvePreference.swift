/// Whether a user or a group comes first when looking up the identity of an account name
///
/// On POSIX platforms a user and a group can have the same name. The lookup then returns the one that comes first, and
/// the other only when there is no account of the preferred kind. On Windows, an account name names one account, so
/// the preference has no effect.
public enum AccountNameResolvePreference: Sendable, Equatable {
    /// Looks up a user first, and a group when there is no such user
    case preferUser
    /// Looks up a group first, and a user when there is no such group
    case preferGroup
}
