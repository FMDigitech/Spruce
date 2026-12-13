//! Port of `Shared/SafetyValidator.swift`: the single source of truth for "never touch this
//! path". Used by the app-side engine and by the privileged helper alike.

use crate::util;
use std::path::{Path, PathBuf};

const GLOBAL_DENYLIST: &[&str] = &[
    "/System", "/bin", "/sbin", "/usr", "/private", "/etc", "/tmp", "/var/db", "/var/root",
    "/var/log", "/var/run", "/var/vm", "/var/audit", "/var/spool", "/var/backups",
    "/Library/Apple",
];

pub const HELPER_ALLOWED_ROOTS: &[&str] = &[
    "/Library/Application Support", "/Library/Caches", "/Library/Preferences",
    "/Library/Logs", "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools",
];

fn under(path: &str, root: &str) -> bool {
    path == root || (path.starts_with(root) && path.as_bytes().get(root.len()) == Some(&b'/'))
}

/// Lexical normalisation equivalent to `URL.standardizedFileURL.path`: collapses `.`, `..`
/// and repeated slashes, and folds `/private/{var,tmp,etc}` to its short form. The per-user
/// temp area `/private/var/folders` is deliberately left alone so it stays under `/private`.
pub fn standardize(path: &str) -> String {
    let mut parts: Vec<&str> = Vec::new();
    for c in path.split('/') {
        match c {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            x => parts.push(x),
        }
    }
    let joined = format!("/{}", parts.join("/"));
    if let Some(rest) = joined.strip_prefix("/private") {
        let aliased = ["/var", "/tmp", "/etc"].iter().any(|r| under(rest, r));
        if aliased && !under(rest, "/var/folders") {
            return rest.to_string();
        }
    }
    joined
}

pub struct Denylist {
    home: String,
    roots: Vec<String>,
}

impl Denylist {
    pub fn new() -> Self {
        Self::with_home(&util::home())
    }

    pub fn with_home(home: &Path) -> Self {
        let home = standardize(&home.to_string_lossy());
        let mut roots: Vec<String> = GLOBAL_DENYLIST.iter().map(|s| s.to_string()).collect();
        for name in ["Mail", "Messages", "Photos", "Keychains"] {
            roots.push(format!("{home}/Library/{name}"));
        }
        Self { home, roots }
    }

    pub fn is_blocked(&self, path: &Path) -> bool {
        let Some(raw) = path.to_str() else { return true };
        if !raw.starts_with('/') {
            return true; // relative paths are never safe to act on
        }
        let p = standardize(raw);
        if p == "/" || p == self.home {
            return true;
        }
        self.roots.iter().any(|r| under(&p, r))
    }
}

impl Default for Denylist {
    fn default() -> Self {
        Self::new()
    }
}

pub fn is_blocked(path: &Path) -> bool {
    Denylist::new().is_blocked(path)
}

/// Symlink-resolved form of `path`; non-existent trailing components are kept lexically.
pub fn resolve_symlinks(path: &Path) -> PathBuf {
    let mut existing = PathBuf::new();
    let mut rest: Vec<&std::ffi::OsStr> = Vec::new();
    let std_path = PathBuf::from(standardize(&path.to_string_lossy()));
    let mut cursor = std_path.as_path();
    loop {
        if let Ok(c) = std::fs::canonicalize(cursor) {
            existing = c;
            break;
        }
        match (cursor.parent(), cursor.file_name()) {
            (Some(parent), Some(name)) => {
                rest.push(name);
                cursor = parent;
            }
            _ => break,
        }
    }
    for name in rest.into_iter().rev() {
        existing.push(name);
    }
    existing
}

/// Stricter check for the root helper: both the literal path and its symlink-resolved target
/// must sit inside `HELPER_ALLOWED_ROOTS` and neither may hit the general denylist.
pub fn is_allowed_for_helper(path: &Path) -> bool {
    let deny = Denylist::new();
    let raw = PathBuf::from(standardize(&path.to_string_lossy()));
    let resolved = PathBuf::from(standardize(&resolve_symlinks(path).to_string_lossy()));
    for candidate in [&raw, &resolved] {
        if deny.is_blocked(candidate) {
            return false;
        }
    }
    [&raw, &resolved].iter().all(|c| {
        let c = c.to_string_lossy();
        HELPER_ALLOWED_ROOTS.iter().any(|r| under(&c, r))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn blocked(p: &str) -> bool {
        is_blocked(Path::new(p))
    }

    #[test]
    fn blocks_system_roots() {
        for p in [
            "/System", "/System/Library", "/bin", "/sbin/init", "/usr/bin", "/Library/Apple/App Store",
            "/etc/hosts", "/tmp/scratch", "/private/var/db/receipts", "/var/db/receipts",
            "/private/var/root", "/private/var/log",
        ] {
            assert!(blocked(p), "{p} should be blocked");
        }
    }

    #[test]
    fn allows_user_temp_directory() {
        assert!(!blocked("/var/folders/ab/cdef/T/spruce"));
    }

    #[test]
    fn blocks_home_itself_and_sensitive_library_folders() {
        let home = util::home();
        assert!(is_blocked(&home));
        for n in ["Mail", "Messages", "Photos", "Keychains"] {
            assert!(is_blocked(&home.join("Library").join(n).join("Envelope Index")));
        }
        assert!(!is_blocked(&home.join("Library/Caches/com.example.app")));
        assert!(blocked("/"));
        assert!(blocked("relative/path"));
    }

    #[test]
    fn helper_allowlist() {
        assert!(is_allowed_for_helper(Path::new("/Library/Application Support/SomeApp")));
        assert!(is_allowed_for_helper(Path::new("/Library/LaunchDaemons/com.example.helper.plist")));
        assert!(!is_allowed_for_helper(Path::new("/Library/Preferences/../../System/Library")));
        assert!(!is_allowed_for_helper(Path::new("/Applications/Safari.app")));
        assert!(!is_allowed_for_helper(&util::home().join("Library/Application Support/SomeApp")));
    }

    #[test]
    fn standardize_folds_private_aliases() {
        assert_eq!(standardize("/private/var/db/x/../y"), "/var/db/y");
        assert_eq!(standardize("/private/var/folders/a"), "/private/var/folders/a");
        assert_eq!(standardize("//a/./b/"), "/a/b");
    }
}
