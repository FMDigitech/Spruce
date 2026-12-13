import Foundation

/// Single source of truth for "never touch this path" rules (MVP doc §8.6) now lives in the
/// Rust engine (`SpruceCore/src/safety.rs`) so the app, its scanners and the privileged
/// helper all enforce exactly the same list. This type only forwards to it.
///
/// Both answers fail closed: if the engine can't be reached, nothing is allowed.
nonisolated enum SafetyValidator {
    /// General-purpose block list applied everywhere a candidate path is considered.
    static func isBlocked(_ url: URL) -> Bool {
        (try? SpruceEngine.call("safety.is_blocked", SpruceEngine.PathArg(path: url.path))) ?? true
    }

    /// Stricter check for the privileged helper: the raw path and its symlink-resolved target
    /// must both fall inside the helper's allowed roots and outside the general block list.
    static func isAllowedForHelper(_ url: URL) -> Bool {
        (try? SpruceEngine.call("safety.is_allowed_for_helper", SpruceEngine.PathArg(path: url.path))) ?? false
    }
}
