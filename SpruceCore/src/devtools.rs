//! Developer clean-up: Xcode and package-manager caches in fixed, well-known locations, plus
//! rebuildable project artefacts (`node_modules`, Cargo `target`, SwiftPM `.build`, …) found by a
//! bounded walk of the usual project folders.
//!
//! Everything here is recreated by the tool that produced it. Items that may hold something the
//! user cannot regenerate (Xcode archives, Maven's local repository, recently used projects) are
//! returned but never pre-selected.

use crate::junk::JunkItem;
use crate::safety::Denylist;
use crate::scan;
use crate::util::{self, now_epoch};
use rayon::prelude::*;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

pub const CACHES: &str = "Developer Caches";
pub const ARTIFACTS: &str = "Project Artifacts";

/// Artefacts smaller than this are noise, not worth a row.
const MIN_ARTIFACT_BYTES: i64 = 1_000_000;
/// A project untouched for this long is pre-selected; anything newer is left to the user.
const STALE_AFTER_DAYS: f64 = 30.0;
const MAX_WALK_DEPTH: usize = 6;

#[derive(Clone, Copy)]
enum Grain {
    /// The folder is one item.
    Whole,
    /// One item per child (a project, an OS version, …).
    Children,
}

struct Target {
    rel: &'static str,
    grain: Grain,
    reason: &'static str,
    selected: bool,
}

const fn t(rel: &'static str, grain: Grain, reason: &'static str, selected: bool) -> Target {
    Target { rel, grain, reason, selected }
}

/// Locations under `$HOME`. Folders under `~/Library/Caches` are deliberately absent: the
/// regular "App Caches" pass already lists every one of those.
const TARGETS: &[Target] = &[
    t("Library/Developer/Xcode/DerivedData", Grain::Children, "Xcode build products and indexes; rebuilt by the next build.", true),
    t("Library/Developer/Xcode/iOS DeviceSupport", Grain::Children, "Debug symbols copied from a connected iPhone/iPad; Xcode fetches them again.", true),
    t("Library/Developer/Xcode/watchOS DeviceSupport", Grain::Children, "Debug symbols copied from a connected Apple Watch; Xcode fetches them again.", true),
    t("Library/Developer/Xcode/tvOS DeviceSupport", Grain::Children, "Debug symbols copied from a connected Apple TV; Xcode fetches them again.", true),
    t("Library/Developer/Xcode/DocumentationCache", Grain::Whole, "Downloaded Xcode documentation index.", true),
    t("Library/Developer/CoreSimulator/Caches", Grain::Whole, "Simulator caches; recreated when a simulator boots.", true),
    t("Library/Developer/Xcode/Archives", Grain::Children, "Archived app build. Keep it if you still need to submit or symbolicate it.", false),
    t(".npm/_cacache", Grain::Whole, "npm download cache; packages are fetched again on demand.", true),
    t(".pnpm-store", Grain::Whole, "pnpm content store; packages are fetched again on demand.", true),
    t("Library/pnpm/store", Grain::Whole, "pnpm content store; packages are fetched again on demand.", true),
    t(".yarn/berry/cache", Grain::Whole, "Yarn offline cache; packages are fetched again on demand.", true),
    t(".cargo/registry/cache", Grain::Whole, "Downloaded Cargo crates; fetched again on demand.", true),
    t(".cargo/registry/src", Grain::Whole, "Unpacked Cargo crate sources; extracted again on demand.", true),
    t(".gradle/caches", Grain::Whole, "Gradle dependency and build cache; rebuilt on the next build.", true),
    t(".cache/pip", Grain::Whole, "pip download cache.", true),
    t(".cache/uv", Grain::Whole, "uv download cache.", true),
    t("go/pkg/mod/cache", Grain::Whole, "Go module download cache.", true),
    t(".composer/cache", Grain::Whole, "Composer download cache.", true),
    t(".android/cache", Grain::Whole, "Android SDK download cache.", true),
    t(".m2/repository", Grain::Whole, "Maven local repository. May hold artifacts you built locally, so review it first.", false),
    t(".cache/huggingface", Grain::Whole, "Downloaded machine-learning models; large downloads to repeat.", false),
];

/// Project folders developers keep code in, relative to `$HOME`.
pub const DEFAULT_PROJECT_ROOTS: &[&str] = &[
    "Developer", "Projects", "Code", "dev", "src", "workspace", "repos", "git", "GitHub", "Github",
    "Sites", "Documents/GitHub", "Documents/Projects", "Documents/Developer", "Desktop/GitHub",
    "Desktop/Github", "Desktop/Projects",
];

struct ArtifactKind {
    dir: &'static str,
    /// Any one of these next to the folder proves it belongs to a real project.
    manifests: &'static [&'static str],
    reason: &'static str,
}

const ARTIFACT_KINDS: &[ArtifactKind] = &[
    ArtifactKind { dir: "node_modules", manifests: &["package.json"], reason: "Installed JavaScript dependencies; restored by `npm install`." },
    ArtifactKind { dir: ".next", manifests: &["package.json"], reason: "Next.js build output; rebuilt by `next build`." },
    ArtifactKind { dir: ".nuxt", manifests: &["package.json"], reason: "Nuxt build output; rebuilt on the next build." },
    ArtifactKind { dir: "target", manifests: &["Cargo.toml"], reason: "Rust build output; rebuilt by `cargo build`." },
    ArtifactKind { dir: ".build", manifests: &["Package.swift"], reason: "Swift package build output; rebuilt by `swift build`." },
    ArtifactKind { dir: "Pods", manifests: &["Podfile"], reason: "CocoaPods dependencies; restored by `pod install`." },
    ArtifactKind { dir: "build", manifests: &["build.gradle", "build.gradle.kts"], reason: "Gradle build output; rebuilt by the next build." },
    ArtifactKind { dir: ".venv", manifests: &[], reason: "Python virtual environment; recreate it from your requirements." },
    ArtifactKind { dir: "venv", manifests: &[], reason: "Python virtual environment; recreate it from your requirements." },
];

fn kind_for(dir: &Path, name: &str) -> Option<&'static ArtifactKind> {
    let kind = ARTIFACT_KINDS.iter().find(|k| k.dir == name)?;
    let ok = if kind.manifests.is_empty() {
        dir.join("pyvenv.cfg").is_file()
    } else {
        let parent = dir.parent()?;
        kind.manifests.iter().any(|m| parent.join(m).is_file())
    };
    ok.then_some(kind)
}

fn children(dir: &Path) -> Vec<PathBuf> {
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    rd.flatten()
        .filter(|e| e.file_name().as_encoded_bytes().first() != Some(&b'.'))
        .map(|e| e.path())
        .collect()
}

/// Drops folders that are the same directory under another spelling. `~/Desktop/GitHub` and
/// `~/Desktop/Github` are one folder on a case-insensitive volume and would otherwise be listed twice.
fn distinct_dirs(dirs: Vec<PathBuf>) -> Vec<PathBuf> {
    let mut seen = std::collections::HashSet::new();
    dirs.into_iter()
        .filter(|d| fs::metadata(d).map(|m| seen.insert((m.dev(), m.ino()))).unwrap_or(false))
        .collect()
}

fn fixed_targets(home: &Path, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    TARGETS
        .par_iter()
        .flat_map_iter(|target| {
            let root = home.join(target.rel);
            let paths = match target.grain {
                Grain::Whole if root.is_dir() => vec![root],
                Grain::Whole => Vec::new(),
                Grain::Children => children(&root),
            };
            let items: Vec<JunkItem> = paths
                .into_iter()
                .filter(|p| !deny.is_blocked(p))
                .filter_map(|p| {
                    let size = scan::dir_size(&p, cancel) as i64;
                    (size > 0).then(|| JunkItem {
                        path: util::s(&p),
                        category: CACHES,
                        size,
                        reason: target.reason.to_string(),
                        is_protected: false,
                        is_selected: target.selected,
                    })
                })
                .collect();
            items
        })
        .collect()
}

/// Collects every artefact folder under `dir`, never descending into one once found.
fn find_artifacts(dir: &Path, depth: usize, cancel: &AtomicBool, out: &mut Vec<(PathBuf, &'static ArtifactKind)>) {
    if depth > MAX_WALK_DEPTH || cancel.load(Ordering::Relaxed) {
        return;
    }
    let Ok(rd) = fs::read_dir(dir) else { return };
    let mut subdirs = Vec::new();
    for entry in rd.flatten() {
        let Ok(ft) = entry.file_type() else { continue };
        if !ft.is_dir() {
            continue; // files and symlinks are never followed
        }
        let name = entry.file_name().to_string_lossy().into_owned();
        let path = entry.path();
        if let Some(kind) = kind_for(&path, &name) {
            out.push((path, kind));
            continue;
        }
        // Dependency and VCS folders are enormous and never contain projects worth listing.
        let skip = name.starts_with('.') || name == "node_modules" || name == "Library" || name.ends_with(".app");
        if !skip {
            subdirs.push(path);
        }
    }
    for sub in subdirs {
        find_artifacts(&sub, depth + 1, cancel, out);
    }
}

fn project_artifacts(roots: &[PathBuf], deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    let found: Vec<(PathBuf, &'static ArtifactKind)> = roots
        .par_iter()
        .flat_map_iter(|root| {
            let mut local = Vec::new();
            find_artifacts(root, 0, cancel, &mut local);
            local
        })
        .collect();
    let cutoff = now_epoch() - STALE_AFTER_DAYS * 24.0 * 3600.0;
    found
        .into_par_iter()
        .filter(|(p, _)| !deny.is_blocked(p))
        .filter_map(|(path, kind)| {
            let size = scan::dir_size(&path, cancel) as i64;
            if size < MIN_ARTIFACT_BYTES {
                return None;
            }
            let stale = fs::metadata(&path).map(|m| (m.mtime() as f64) < cutoff).unwrap_or(false);
            // The project name is part of the row title in the app, so the reason stays short.
            let reason = if stale {
                kind.reason.to_string()
            } else {
                format!("Used in the last {} days, so not pre-selected.", STALE_AFTER_DAYS as u32)
            };
            Some(JunkItem { path: util::s(&path), category: ARTIFACTS, size, reason, is_protected: false, is_selected: stale })
        })
        .collect()
}

/// `project_roots` of `None` uses the conventional folders that exist under `home`.
pub fn scan(home: &Path, project_roots: Option<&[PathBuf]>, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    let mut items = fixed_targets(home, deny, cancel);
    let candidates: Vec<PathBuf> = match project_roots {
        Some(r) => r.to_vec(),
        None => DEFAULT_PROJECT_ROOTS.iter().map(|r| home.join(r)).filter(|p| p.is_dir()).collect(),
    };
    items.extend(project_artifacts(&distinct_dirs(candidates), deny, cancel));
    items
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, SystemTime};

    fn write(p: &Path, bytes: usize) {
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, vec![7u8; bytes]).unwrap();
    }

    fn age(p: &Path, days: u64) {
        let t = SystemTime::now() - Duration::from_secs(days * 24 * 3600);
        fs::File::open(p).unwrap().set_modified(t).unwrap();
    }

    #[test]
    fn lists_xcode_and_package_caches_with_the_right_defaults() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        write(&h.join("Library/Developer/Xcode/DerivedData/MyApp-abc/Build/blob"), 50_000);
        write(&h.join("Library/Developer/Xcode/Archives/2025-01-01/App.xcarchive/blob"), 50_000);
        write(&h.join(".npm/_cacache/content/blob"), 50_000);
        write(&h.join(".m2/repository/junit/blob"), 50_000);

        let items = scan(h, Some(&[]), &Denylist::with_home(h), &AtomicBool::new(false));
        let by = |suffix: &str| items.iter().find(|i| i.path.ends_with(suffix)).unwrap_or_else(|| panic!("missing {suffix}"));
        assert!(by("DerivedData/MyApp-abc").is_selected);
        assert!(by(".npm/_cacache").is_selected);
        assert!(!by("Archives/2025-01-01").is_selected, "archives may be irreplaceable");
        assert!(!by(".m2/repository").is_selected, "maven repo may hold local builds");
        assert!(items.iter().all(|i| i.category == CACHES));
    }

    #[test]
    fn finds_project_artifacts_only_next_to_a_manifest_and_respects_age() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        let projects = h.join("Code");
        // Old Node project: selected.
        write(&projects.join("old-web/package.json"), 10);
        write(&projects.join("old-web/node_modules/dep/index.js"), 2_000_000);
        age(&projects.join("old-web/node_modules"), 90);
        // Fresh Rust project: found but not selected.
        write(&projects.join("fresh-cli/Cargo.toml"), 10);
        write(&projects.join("fresh-cli/target/debug/bin"), 2_000_000);
        // A folder that merely has the same name without a manifest must be ignored.
        write(&projects.join("not-a-project/node_modules/x"), 2_000_000);
        // Nested artefacts inside node_modules are never reported twice.
        write(&projects.join("old-web/node_modules/dep/target/x"), 2_000_000);
        write(&projects.join("old-web/node_modules/dep/Cargo.toml"), 10);
        // Python virtualenv is recognised by pyvenv.cfg.
        write(&projects.join("py/.venv/pyvenv.cfg"), 10);
        write(&projects.join("py/.venv/lib/big"), 2_000_000);
        age(&projects.join("py/.venv"), 60);

        let items = scan(h, Some(std::slice::from_ref(&projects)), &Denylist::with_home(h), &AtomicBool::new(false));
        let arts: Vec<&JunkItem> = items.iter().filter(|i| i.category == ARTIFACTS).collect();
        assert_eq!(arts.len(), 3, "{:?}", arts.iter().map(|i| &i.path).collect::<Vec<_>>());
        assert!(arts.iter().find(|i| i.path.ends_with("old-web/node_modules")).unwrap().is_selected);
        assert!(!arts.iter().find(|i| i.path.ends_with("fresh-cli/target")).unwrap().is_selected);
        assert!(arts.iter().find(|i| i.path.ends_with("py/.venv")).unwrap().is_selected);
        assert!(!arts.iter().any(|i| i.path.contains("not-a-project")));
    }

    #[test]
    fn roots_that_are_the_same_directory_are_listed_once() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        write(&h.join("Code/app/package.json"), 10);
        write(&h.join("Code/app/node_modules/x"), 2_000_000);
        // A symlinked alias stands in for a case-insensitive spelling of the same folder.
        std::os::unix::fs::symlink(h.join("Code"), h.join("code-alias")).unwrap();
        let items = scan(h, Some(&[h.join("Code"), h.join("code-alias")]), &Denylist::with_home(h), &AtomicBool::new(false));
        assert_eq!(items.iter().filter(|i| i.category == ARTIFACTS).count(), 1);
    }

    #[test]
    fn small_artifacts_are_skipped() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        write(&h.join("Code/tiny/package.json"), 10);
        write(&h.join("Code/tiny/node_modules/a"), 100);
        let items = scan(h, Some(&[h.join("Code")]), &Denylist::with_home(h), &AtomicBool::new(false));
        assert!(items.is_empty());
    }
}
