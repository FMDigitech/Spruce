//! Orphaned leftovers: Library entries named after a bundle identifier whose application is no
//! longer installed (the app was deleted without an uninstaller, or on another Mac).
//!
//! False positives are the whole risk here, so the rules are conservative:
//! * only names that look like reverse-DNS identifiers are considered, never plain app names;
//! * `com.apple.*` is never touched;
//! * an identifier is "installed" if any app, or any helper/extension nested in one, declares it
//!   or a parent of it, or if Spotlight still knows an app with that identifier (apps kept in
//!   Downloads, on external disks, …);
//! * entries changed recently, or from a vendor that still has other apps installed, are listed
//!   but never pre-selected.

use crate::junk::JunkItem;
use crate::safety::Denylist;
use crate::scan;
use crate::util::{self, now_epoch};
use rayon::prelude::*;
use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};

pub const CATEGORY: &str = "Orphaned Leftovers";

/// Entries touched more recently than this are skipped entirely: the app may simply live
/// somewhere unusual and be in active use.
const IGNORE_NEWER_THAN_DAYS: f64 = 14.0;
/// Entries untouched this long, with no sibling vendor installed, are pre-selected.
const PRESELECT_AFTER_DAYS: f64 = 90.0;

const APP_ROOTS: &[&str] = &[
    "/Applications",
    "/Applications/Utilities",
    "/System/Applications",
    "/System/Applications/Utilities",
    "/System/Library/CoreServices",
];

/// Library folders whose direct children are named after bundle identifiers.
const LIBRARY_FOLDERS: &[&str] = &[
    "Application Support", "Caches", "Preferences", "Containers", "Group Containers",
    "Saved Application State", "HTTPStorages", "WebKit", "Logs", "Cookies",
];

/// File-name suffixes that wrap a bundle identifier.
const WRAPPER_SUFFIXES: &[&str] = &[".plist", ".savedState", ".binarycookies", ".lockfile", ".plist.lockfile"];

fn bundle_id_of(bundle: &Path) -> Option<String> {
    let dict = plist::Value::from_file(bundle.join("Contents/Info.plist")).ok()?.into_dictionary()?;
    dict.get("CFBundleIdentifier")?.as_string().map(|s| s.to_lowercase())
}

fn is_bundle(p: &Path, ext: &str) -> bool {
    p.extension().map(|e| e.eq_ignore_ascii_case(ext)).unwrap_or(false)
}

/// Identifiers declared by `app` itself and by helpers nested inside it.
fn collect_bundle_ids(app: &Path, out: &mut HashSet<String>) {
    if let Some(id) = bundle_id_of(app) {
        out.insert(id);
    }
    let contents = app.join("Contents");
    for sub in ["Library/LoginItems", "Library/LaunchServices", "XPCServices", "PlugIns", "Helpers", "Frameworks"] {
        let Ok(rd) = fs::read_dir(contents.join(sub)) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            if (is_bundle(&p, "app") || is_bundle(&p, "appex") || is_bundle(&p, "xpc"))
                && let Some(id) = bundle_id_of(&p) {
                    out.insert(id);
                }
        }
    }
}

fn collect_apps(dir: &Path, depth: usize, out: &mut HashSet<String>) {
    let Ok(rd) = fs::read_dir(dir) else { return };
    for e in rd.flatten() {
        let p = e.path();
        if is_bundle(&p, "app") {
            collect_bundle_ids(&p, out);
        } else if depth < 3 && e.file_type().map(|t| t.is_dir()).unwrap_or(false) {
            // Vendor sub-folders such as /Applications/Adobe Photoshop 2025 or JetBrains Toolbox.
            collect_apps(&p, depth + 1, out);
        }
    }
}

pub fn installed_bundle_ids(roots: &[PathBuf]) -> HashSet<String> {
    let mut ids = HashSet::new();
    for r in roots {
        collect_apps(r, 0, &mut ids);
    }
    ids
}

/// `com.foo.app.plist` → `com.foo.app`; `group.com.foo` and `ABCDE12345.com.foo` → `com.foo`.
/// Returns `None` when the name is not an identifier-shaped string.
pub fn bundle_id_from_name(name: &str) -> Option<String> {
    let mut s = name;
    for suffix in WRAPPER_SUFFIXES {
        if let Some(stripped) = s.strip_suffix(suffix) {
            s = stripped;
        }
    }
    if let Some(rest) = s.strip_prefix("group.") {
        s = rest;
    }
    // Team-prefixed group containers: ten upper-case alphanumerics, then a dot.
    if let Some((team, rest)) = s.split_once('.')
        && team.len() == 10 && team.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit()) {
            s = rest;
        }
    let lower = s.to_lowercase();
    let parts: Vec<&str> = lower.split('.').collect();
    let tld_ok = parts.first().map(|p| (2..=6).contains(&p.len()) && p.bytes().all(|b| b.is_ascii_lowercase())).unwrap_or(false);
    let shaped = parts.len() >= 3
        && parts.iter().all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'));
    (tld_ok && shaped).then_some(lower)
}

fn vendor_of(id: &str) -> String {
    id.split('.').take(2).collect::<Vec<_>>().join(".")
}

fn is_installed(id: &str, installed: &HashSet<String>) -> bool {
    installed.iter().any(|i| id == i || id.starts_with(&format!("{i}.")) || i.starts_with(&format!("{id}.")))
}

/// Spotlight lookup for apps outside the usual folders. `id` is restricted to `[a-z0-9._-]`
/// by `bundle_id_from_name`, so it is safe to embed in the query.
fn spotlight_knows(id: &str) -> bool {
    let query = format!("kMDItemCFBundleIdentifier == '{id}'c");
    match Command::new("/usr/bin/mdfind").arg(query).stdout(Stdio::piped()).stderr(Stdio::null()).output() {
        Ok(out) => out.status.success() && !out.stdout.is_empty(),
        Err(_) => false,
    }
}

pub struct Options<'a> {
    pub app_roots: &'a [PathBuf],
    pub use_spotlight: bool,
    /// Look inside other apps' `Containers` / `Group Containers`. Only safe with Full Disk Access:
    /// otherwise macOS shows a permission prompt and blocks the scan until it is answered.
    pub include_protected: bool,
}

pub fn default_app_roots(home: &Path) -> Vec<PathBuf> {
    let mut roots: Vec<PathBuf> = APP_ROOTS.iter().map(PathBuf::from).collect();
    roots.push(home.join("Applications"));
    roots
}

pub fn scan(home: &Path, opts: &Options, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    let installed = installed_bundle_ids(opts.app_roots);
    let vendors: HashSet<String> = installed.iter().map(|i| vendor_of(i)).collect();
    let now = now_epoch();
    let lib = home.join("Library");

    let mut candidates: Vec<(PathBuf, String, f64, bool)> = Vec::new();
    for folder in LIBRARY_FOLDERS {
        if cancel.load(Ordering::Relaxed) {
            break;
        }
        let Ok(rd) = fs::read_dir(lib.join(folder)) else { continue };
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if name.starts_with('.') {
                continue;
            }
            let Some(id) = bundle_id_from_name(&name) else { continue };
            // Apple's own apps use many shapes (`group.is.workflow.my.app` is Shortcuts), so anything
            // that mentions Apple or the Shortcuts namespace is never ours to judge.
            if id.contains("apple") || id.starts_with("is.workflow.") || is_installed(&id, &installed) {
                continue;
            }
            let path = e.path();
            let shared = *folder == "Group Containers";
            if (shared || *folder == "Containers") && !opts.include_protected {
                continue;
            }
            if deny.is_blocked(&path) {
                continue;
            }
            let Ok(md) = fs::symlink_metadata(&path) else { continue };
            let age_days = (now - md.mtime() as f64) / 86_400.0;
            if age_days < IGNORE_NEWER_THAN_DAYS {
                continue;
            }
            candidates.push((path, id, age_days, shared));
        }
    }

    // Ask Spotlight once per distinct identifier, in parallel, only for survivors.
    let unknown: HashSet<String> = if opts.use_spotlight {
        let ids: HashSet<&String> = candidates.iter().map(|c| &c.1).collect();
        ids.into_par_iter().filter(|id| spotlight_knows(id)).cloned().collect()
    } else {
        HashSet::new()
    };

    candidates
        .into_par_iter()
        .filter(|(_, id, _, _)| !unknown.contains(id))
        .filter_map(|(path, id, age_days, shared)| {
            let size = scan::dir_size(&path, cancel) as i64;
            if size == 0 {
                return None;
            }
            let vendor_present = vendors.contains(&vendor_of(&id));
            // Group containers are shared between an app and its extensions, so they are always a review item.
            let selected = !shared && !vendor_present && age_days >= PRESELECT_AFTER_DAYS && util::is_writable(&path);
            let reason = if vendor_present {
                format!("Belongs to \"{id}\", which isn't installed. Another {} app is, so check before removing.", vendor_of(&id))
            } else {
                format!("Belongs to \"{id}\", which isn't installed. Untouched for {} days.", age_days as i64)
            };
            Some(JunkItem { path: util::s(&path), category: CATEGORY, size, reason, is_protected: !util::is_writable(&path), is_selected: selected })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, SystemTime};

    fn make_app(root: &Path, name: &str, id: &str) {
        let c = root.join(format!("{name}.app/Contents"));
        fs::create_dir_all(&c).unwrap();
        let mut d = plist::Dictionary::new();
        d.insert("CFBundleIdentifier".into(), id.into());
        plist::Value::Dictionary(d).to_file_xml(c.join("Info.plist")).unwrap();
    }

    fn make_entry(lib: &Path, folder: &str, name: &str, days_old: u64) -> PathBuf {
        let p = lib.join(folder).join(name);
        fs::create_dir_all(&p).unwrap();
        fs::write(p.join("data"), vec![1u8; 20_000]).unwrap();
        let t = SystemTime::now() - Duration::from_secs(days_old * 86_400);
        fs::File::open(&p).unwrap().set_modified(t).unwrap();
        p
    }

    #[test]
    fn parses_identifier_shaped_names_only() {
        assert_eq!(bundle_id_from_name("com.foo.Bar.plist").as_deref(), Some("com.foo.bar"));
        assert_eq!(bundle_id_from_name("com.foo.Bar.savedState").as_deref(), Some("com.foo.bar"));
        assert_eq!(bundle_id_from_name("group.com.foo.bar").as_deref(), Some("com.foo.bar"));
        assert_eq!(bundle_id_from_name("ABCDE12345.com.foo.bar").as_deref(), Some("com.foo.bar"));
        assert_eq!(bundle_id_from_name("Google"), None);
        assert_eq!(bundle_id_from_name("Firefox Profiles"), None);
        assert_eq!(bundle_id_from_name("com.foo"), None, "two components is too ambiguous");
        assert_eq!(bundle_id_from_name("1.2.3"), None);
        // Apple namespaces are filtered by the scan itself (see `flags_uninstalled_apps...`).
    }

    #[test]
    fn flags_uninstalled_apps_and_spares_installed_ones() {
        let home = tempfile::tempdir().unwrap();
        let apps = tempfile::tempdir().unwrap();
        let lib = home.path().join("Library");
        make_app(apps.path(), "Keeper", "com.keep.app");
        make_app(apps.path(), "Other", "com.vendor.other");

        make_entry(&lib, "Application Support", "com.keep.app", 200); // installed
        make_entry(&lib, "Caches", "com.keep.app.helper", 200); // child of installed
        make_entry(&lib, "Caches", "com.apple.Safari", 200); // Apple, never touched
        make_entry(&lib, "Caches", "com.gone.oldapp", 200); // orphan, stale -> selected
        make_entry(&lib, "Preferences", "com.vendor.gone.plist", 200); // orphan, sibling vendor -> review
        make_entry(&lib, "Containers", "com.gone.fresh", 3); // too recent -> ignored
        make_entry(&lib, "Application Support", "Slack", 200); // not identifier-shaped -> ignored
        make_entry(&lib, "Group Containers", "group.is.workflow.shortcuts", 200); // Apple Shortcuts
        make_entry(&lib, "Group Containers", "243LU875E5.groups.com.apple.podcasts", 200); // Apple
        make_entry(&lib, "Group Containers", "group.com.gone.shared", 200); // orphan group: review only

        let roots = [apps.path().to_path_buf()];
        let items = scan(home.path(), &Options { app_roots: &roots, use_spotlight: false, include_protected: true }, &Denylist::with_home(home.path()), &AtomicBool::new(false));
        let find = |s: &str| items.iter().find(|i| i.path.ends_with(s));

        assert!(find("com.keep.app").is_none());
        assert!(find("com.keep.app.helper").is_none());
        assert!(find("com.apple.Safari").is_none());
        assert!(find("com.gone.fresh").is_none());
        assert!(find("Slack").is_none());
        assert!(find("group.is.workflow.shortcuts").is_none());
        assert!(find("243LU875E5.groups.com.apple.podcasts").is_none());
        assert!(!find("group.com.gone.shared").unwrap().is_selected, "shared containers are review-only");
        assert!(find("com.gone.oldapp").unwrap().is_selected);
        let review = find("com.vendor.gone.plist").unwrap();
        assert!(!review.is_selected, "same vendor as an installed app must be reviewed first");
        assert!(review.reason.contains("check before removing"));
        assert!(items.iter().all(|i| i.category == CATEGORY));
    }

    #[test]
    fn other_apps_containers_are_never_opened_without_full_disk_access() {
        let home = tempfile::tempdir().unwrap();
        let apps = tempfile::tempdir().unwrap();
        let lib = home.path().join("Library");
        make_entry(&lib, "Containers", "com.gone.sandboxed", 200);
        make_entry(&lib, "Group Containers", "group.com.gone.shared", 200);
        make_entry(&lib, "Caches", "com.gone.plain", 200);

        let roots = [apps.path().to_path_buf()];
        let opts = Options { app_roots: &roots, use_spotlight: false, include_protected: false };
        let items = scan(home.path(), &opts, &Denylist::with_home(home.path()), &AtomicBool::new(false));
        let paths: Vec<&str> = items.iter().map(|i| i.path.as_str()).collect();
        assert_eq!(paths.len(), 1, "{paths:?}");
        assert!(paths[0].ends_with("com.gone.plain"));
    }

    #[test]
    fn nested_helpers_count_as_installed() {
        let home = tempfile::tempdir().unwrap();
        let apps = tempfile::tempdir().unwrap();
        make_app(apps.path(), "Host", "com.host.main");
        let helper = apps.path().join("Host.app/Contents/Library/LoginItems");
        make_app(&helper, "Launcher", "org.thirdparty.launcher");
        make_entry(&home.path().join("Library"), "Caches", "org.thirdparty.launcher", 200);

        let roots = [apps.path().to_path_buf()];
        let items = scan(home.path(), &Options { app_roots: &roots, use_spotlight: false, include_protected: true }, &Denylist::with_home(home.path()), &AtomicBool::new(false));
        assert!(items.is_empty(), "{:?}", items.iter().map(|i| &i.path).collect::<Vec<_>>());
    }
}
