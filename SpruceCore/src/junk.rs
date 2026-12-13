//! Junk scanner: caches, logs, broken login items and old installers.

use crate::safety::Denylist;
use crate::scan;
use crate::util::{self, now_epoch};
use rayon::prelude::*;
use serde::Serialize;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;

#[derive(Debug, Serialize)]
pub struct JunkItem {
    pub path: String,
    /// Raw value of the Swift `JunkCategory` enum.
    pub category: &'static str,
    pub size: i64,
    pub reason: String,
    pub is_protected: bool,
    pub is_selected: bool,
}

#[derive(Debug, Serialize)]
pub struct JunkScanResult {
    pub items: Vec<JunkItem>,
    pub trash_size: i64,
}

fn visible_children(dir: &Path) -> Vec<PathBuf> {
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    rd.flatten()
        .filter(|e| e.file_name().as_encoded_bytes().first() != Some(&b'.'))
        .map(|e| e.path())
        .collect()
}

/// One selectable item per direct child (typically one folder per app), sized as a whole.
fn container_folder(root: &Path, category: &'static str, reason: &str, is_protected: bool, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    visible_children(root)
        .into_par_iter()
        .filter(|c| !deny.is_blocked(c))
        .filter_map(|c| {
            let size = scan::dir_size(&c, cancel) as i64;
            (size > 0).then(|| JunkItem {
                path: util::s(&c),
                category,
                size,
                reason: reason.to_string(),
                is_protected,
                is_selected: !is_protected,
            })
        })
        .collect()
}

/// `Program` or the first `ProgramArguments` entry of a launchd plist.
pub fn launch_program(dict: &plist::Dictionary) -> Option<String> {
    dict.get("Program")
        .and_then(|v| v.as_string())
        .map(str::to_string)
        .or_else(|| dict.get("ProgramArguments").and_then(|v| v.as_array()).and_then(|a| a.first()).and_then(|v| v.as_string()).map(str::to_string))
}

fn broken_login_items(home: &Path, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    visible_children(&home.join("Library/LaunchAgents"))
        .into_par_iter()
        .filter_map(|p| {
            if p.extension().map(|e| !e.eq_ignore_ascii_case("plist")).unwrap_or(true) || deny.is_blocked(&p) {
                return None;
            }
            let dict = plist::Value::from_file(&p).ok()?.into_dictionary()?;
            let program = launch_program(&dict).filter(|p| !p.is_empty())?;
            if Path::new(&program).exists() {
                return None;
            }
            Some(JunkItem {
                size: scan::dir_size(&p, cancel) as i64,
                path: util::s(&p),
                category: "Broken Login Items",
                reason: format!("Points at \"{program}\", which no longer exists."),
                is_protected: false,
                is_selected: true,
            })
        })
        .collect()
}

/// Only `.dmg`/`.pkg` older than 30 days: the classic "ran the installer and forgot" case.
fn old_installers(downloads: &Path, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    let cutoff = now_epoch() - 30.0 * 24.0 * 60.0 * 60.0;
    visible_children(downloads)
        .into_iter()
        .filter_map(|p| {
            let ext = p.extension()?.to_string_lossy().to_lowercase();
            if (ext != "dmg" && ext != "pkg") || deny.is_blocked(&p) {
                return None;
            }
            let md = fs::metadata(&p).ok()?;
            if (md.mtime() as f64) >= cutoff {
                return None;
            }
            Some(JunkItem {
                size: scan::dir_size(&p, cancel) as i64,
                path: util::s(&p),
                category: "Old Installers",
                reason: "Installer file, unused for over 30 days.".into(),
                is_protected: false,
                is_selected: true,
            })
        })
        .collect()
}

/// Which optional passes run. The classic pass (caches, logs, login items, installers) always does.
#[derive(Debug, Clone, Copy, serde::Deserialize)]
pub struct ScanOptions {
    #[serde(default)]
    pub deep_scan: bool,
    /// Xcode / package-manager caches and rebuildable project folders.
    #[serde(default = "yes")]
    pub developer: bool,
    /// Library entries left behind by apps that are no longer installed.
    #[serde(default = "yes")]
    pub orphans: bool,
    /// Mail attachment copies and iPhone/iPad backups.
    #[serde(default = "yes")]
    pub storage: bool,
}

fn yes() -> bool {
    true
}

impl ScanOptions {
    /// The original behaviour: no optional pass.
    pub fn classic(deep_scan: bool) -> Self {
        Self { deep_scan, developer: false, orphans: false, storage: false }
    }
}

pub fn scan(opts: ScanOptions, cancel: &AtomicBool) -> JunkScanResult {
    scan_with(&util::home(), opts, cancel)
}

pub fn scan_in(home: &Path, deep_scan: bool, cancel: &AtomicBool) -> JunkScanResult {
    scan_with(home, ScanOptions::classic(deep_scan), cancel)
}

pub fn scan_with(home: &Path, opts: ScanOptions, cancel: &AtomicBool) -> JunkScanResult {
    let deep_scan = opts.deep_scan;
    let deny = Denylist::with_home(home);
    let mut items = container_folder(&home.join("Library/Caches"), "App Caches", "Cache folder for an installed app.", false, &deny, cancel);
    items.extend(container_folder(&home.join("Library/Logs"), "Logs", "Log folder for an installed app.", false, &deny, cancel));
    items.extend(broken_login_items(home, &deny, cancel));
    items.extend(old_installers(&home.join("Downloads"), &deny, cancel));
    if deep_scan {
        items.extend(container_folder(Path::new("/Library/Caches"), "System Caches", "System-wide cache folder, shared across all users.", true, &deny, cancel));
        items.extend(container_folder(Path::new("/Library/Logs"), "System Caches", "System-wide log folder, shared across all users.", true, &deny, cancel));
    }
    if opts.developer {
        items.extend(crate::devtools::scan(home, None, &deny, cancel));
    }
    // Read once: other apps' containers are only opened when macOS will not prompt for them.
    let protected_ok = util::has_full_disk_access();
    if opts.orphans {
        let roots = crate::orphans::default_app_roots(home);
        items.extend(crate::orphans::scan(home, &crate::orphans::Options { app_roots: &roots, use_spotlight: true, include_protected: protected_ok }, &deny, cancel));
    }
    if opts.storage {
        items.extend(crate::storage::scan(home, protected_ok, &deny, cancel));
    }
    // The user's "don't suggest again" list applies to every pass, scheduled ones included.
    let excluded = crate::exclusions::Exclusions::load(home);
    if !excluded.is_empty() {
        items.retain(|i| !excluded.is_excluded(&i.path));
    }
    let trash_size = scan::dir_size(&home.join(".Trash"), cancel) as i64;
    items.sort_by_key(|a| std::cmp::Reverse(a.size));
    JunkScanResult { items, trash_size }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_caches_broken_login_items_and_ignores_fresh_installers() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        fs::create_dir_all(h.join("Library/Caches/com.example.app")).unwrap();
        fs::write(h.join("Library/Caches/com.example.app/blob"), vec![1u8; 20_000]).unwrap();
        fs::create_dir_all(h.join("Library/Caches/Empty")).unwrap();
        fs::create_dir_all(h.join("Library/LaunchAgents")).unwrap();
        let mut d = plist::Dictionary::new();
        d.insert("Label".into(), "com.gone.agent".into());
        d.insert("ProgramArguments".into(), plist::Value::Array(vec!["/nonexistent/gone".into()]));
        plist::Value::Dictionary(d).to_file_xml(h.join("Library/LaunchAgents/com.gone.agent.plist")).unwrap();
        fs::create_dir_all(h.join("Downloads")).unwrap();
        fs::write(h.join("Downloads/fresh.dmg"), b"x").unwrap();

        let r = scan_in(h, false, &AtomicBool::new(false));
        let cats: Vec<&str> = r.items.iter().map(|i| i.category).collect();
        assert!(cats.contains(&"App Caches"));
        assert!(cats.contains(&"Broken Login Items"));
        assert!(!cats.contains(&"Old Installers"));
        assert_eq!(r.items.iter().filter(|i| i.category == "App Caches").count(), 1, "empty folders are dropped");
    }

    #[test]
    fn excluded_folders_are_never_proposed_and_neither_is_anything_inside_them() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        for app in ["com.keep.me", "com.hide.me"] {
            fs::create_dir_all(h.join("Library/Caches").join(app)).unwrap();
            fs::write(h.join("Library/Caches").join(app).join("blob"), vec![1u8; 20_000]).unwrap();
        }
        let before = scan_in(h, false, &AtomicBool::new(false));
        assert_eq!(before.items.len(), 2);

        crate::exclusions::add(h, &util::s(&h.join("Library/Caches/com.hide.me"))).unwrap();
        let after = scan_in(h, false, &AtomicBool::new(false));
        let paths: Vec<&str> = after.items.iter().map(|i| i.path.as_str()).collect();
        assert_eq!(paths.len(), 1);
        assert!(paths[0].ends_with("com.keep.me"));

        // Excluding the parent hides both.
        crate::exclusions::add(h, &util::s(&h.join("Library/Caches"))).unwrap();
        assert!(scan_in(h, false, &AtomicBool::new(false)).items.is_empty());
    }
}
