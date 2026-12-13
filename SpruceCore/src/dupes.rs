//! Duplicate detection in three narrowing stages, so most files are never fully read:
//!   1. group by size
//!   2. group by BLAKE3 of the first 16 KiB
//!   3. group by BLAKE3 of the whole file (mmap, multithreaded)
//!
//! Filters match `DuplicateScanner.swift`: regular files only, 4 KiB < size < 2 GB,
//! hidden entries, package contents and dependency/build folders skipped, blocked paths skipped.

use crate::exclusions::Exclusions;
use crate::removal::{self, Moved, TrashItem};
use crate::safety::Denylist;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::Read;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

pub const MIN_SIZE: u64 = 4096;
pub const MAX_SIZE: u64 = 2_000_000_000;
const PARTIAL_BYTES: usize = 16 * 1024;

const PACKAGE_EXTENSIONS: &[&str] = &[
    "app", "bundle", "framework", "plugin", "appex", "xpc", "kext", "photoslibrary", "musiclibrary",
    "tvlibrary", "rtfd", "xcodeproj", "xcworkspace", "playground", "pkg", "mpkg", "prefpane",
    "qlgenerator", "saver", "wdgt", "docset",
];

#[derive(Debug, Clone, Serialize)]
pub struct DupFile {
    pub path: String,
    pub size: u64,
    /// Seconds since the Unix epoch.
    pub mtime: i64,
}

#[derive(Debug, Clone, Serialize)]
pub struct DupGroup {
    pub unit_size: u64,
    pub files: Vec<DupFile>,
}

impl DupGroup {
    pub fn reclaimable(&self) -> u64 {
        self.unit_size * (self.files.len() as u64 - 1)
    }
}

struct Candidate {
    path: PathBuf,
    size: u64,
    mtime: i64,
}

fn is_package(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|e| PACKAGE_EXTENSIONS.contains(&e.to_ascii_lowercase().as_str()))
        .unwrap_or(false)
}

/// Folders that hold generated or downloaded copies of files (dependencies, build output,
/// virtual environments). Identical files in there are expected, are rebuilt on demand, and
/// moving one would break the project, so they are never proposed. It is also where almost all
/// the files are: one Desktop with a few projects can hold over half a million of them.
///
/// Names that are common words (`target`, `vendor`, `Pods`...) only count next to the manifest
/// that makes them a build folder, so a personal folder called "target" is still scanned.
fn is_dependency_dir(path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|n| n.to_str()) else { return false };
    let beside = |manifest: &str| path.parent().is_some_and(|p| p.join(manifest).exists());
    match name {
        "node_modules" | "bower_components" | "DerivedData" | "__pycache__" => true,
        "target" => beside("Cargo.toml") || beside("pom.xml"),
        "Pods" => beside("Podfile"),
        "Carthage" => beside("Cartfile"),
        "vendor" => beside("composer.json") || beside("go.mod") || beside("Gemfile"),
        "venv" | "env" => path.join("pyvenv.cfg").exists(),
        _ => false,
    }
}

fn collect(dir: &Path, deny: &Denylist, cancel: &AtomicBool) -> Vec<Candidate> {
    if cancel.load(Ordering::Relaxed) {
        return Vec::new();
    }
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    let entries: Vec<fs::DirEntry> = rd.flatten().collect();
    entries
        .par_iter()
        .flat_map_iter(|e| {
            let mut out = Vec::new();
            if e.file_name().as_encoded_bytes().first() == Some(&b'.') {
                return out;
            }
            let Ok(ft) = e.file_type() else { return out };
            let path = e.path();
            if ft.is_dir() {
                if !is_package(&path) && !is_dependency_dir(&path) && !deny.is_blocked(&path) {
                    out = collect(&path, deny, cancel);
                }
            } else if ft.is_file()
                && let Ok(md) = e.metadata() {
                    let size = md.len();
                    if size > MIN_SIZE && size < MAX_SIZE && !deny.is_blocked(&path) {
                        out.push(Candidate { path, size, mtime: md.mtime() });
                    }
                }
            out
        })
        .collect()
}

fn partial_hash(path: &Path) -> Option<blake3::Hash> {
    let mut f = File::open(path).ok()?;
    let mut buf = vec![0u8; PARTIAL_BYTES];
    let mut filled = 0;
    while filled < PARTIAL_BYTES {
        match f.read(&mut buf[filled..]).ok()? {
            0 => break,
            n => filled += n,
        }
    }
    Some(blake3::hash(&buf[..filled]))
}

fn full_hash(path: &Path) -> Option<blake3::Hash> {
    let mut h = blake3::Hasher::new();
    h.update_mmap_rayon(path).ok()?;
    Some(h.finalize())
}

/// Keeps only buckets with at least two members.
fn collisions<K: std::hash::Hash + Eq>(items: Vec<(K, Candidate)>) -> Vec<Vec<Candidate>> {
    let mut map: HashMap<K, Vec<Candidate>> = HashMap::new();
    for (k, c) in items {
        map.entry(k).or_default().push(c);
    }
    map.into_values().filter(|v| v.len() > 1).collect()
}

/// Folders that duplicates realistically accumulate in, relative to the home directory.
pub const DEFAULT_FOLDERS: &[&str] = &["Downloads", "Documents", "Desktop", "Pictures"];

pub fn find_duplicates(roots: &[PathBuf], cancel: &AtomicBool) -> Vec<DupGroup> {
    find_duplicates_excluding(roots, &Exclusions::default(), cancel)
}

/// Like [`find_duplicates`], but files the user excluded ("don't suggest again") are dropped
/// before any hashing, so an excluded folder costs nothing and can never be proposed.
pub fn find_duplicates_excluding(roots: &[PathBuf], excluded: &Exclusions, cancel: &AtomicBool) -> Vec<DupGroup> {
    let deny = Denylist::new();

    // Stage 1: walk + group by size.
    let all: Vec<Candidate> = roots
        .iter()
        .filter(|r| !deny.is_blocked(r))
        .flat_map(|r| collect(r, &deny, cancel))
        .filter(|c| excluded.is_empty() || !excluded.is_excluded(&c.path.to_string_lossy()))
        .collect();
    let by_size = collisions(all.into_iter().map(|c| (c.size, c)).collect());

    // Stage 2: first-16KiB hash inside each size bucket.
    let by_partial: Vec<Vec<Candidate>> = by_size
        .into_par_iter()
        .flat_map_iter(|bucket| {
            if cancel.load(Ordering::Relaxed) {
                return Vec::new().into_iter();
            }
            let hashed = bucket
                .into_iter()
                .filter_map(|c| partial_hash(&c.path).map(|h| (h, c)))
                .collect();
            collisions(hashed).into_iter()
        })
        .collect();

    // Stage 3: whole-file hash.
    let mut groups: Vec<DupGroup> = by_partial
        .into_par_iter()
        .flat_map_iter(|bucket| {
            if cancel.load(Ordering::Relaxed) {
                return Vec::new().into_iter();
            }
            let hashed = bucket
                .into_iter()
                .filter_map(|c| full_hash(&c.path).map(|h| (h, c)))
                .collect();
            collisions(hashed).into_iter()
        })
        .map(|mut files| {
            // Oldest first: that copy is "the original" the UI leaves unselected.
            files.sort_by_key(|c| c.mtime);
            DupGroup {
                unit_size: files[0].size,
                files: files
                    .into_iter()
                    .map(|c| DupFile {
                        path: c.path.to_string_lossy().into_owned(),
                        size: c.size,
                        mtime: c.mtime,
                    })
                    .collect(),
            }
        })
        .collect();

    groups.sort_by_key(|a| std::cmp::Reverse(a.reclaimable()));
    groups
}

/// One duplicate set as the user decided it: the copies to keep and the copies to trash.
#[derive(Debug, Deserialize)]
pub struct RemoveGroup {
    pub keep: Vec<String>,
    pub remove: Vec<String>,
}

#[derive(Debug, Serialize, Default)]
pub struct RemoveResult {
    pub moved: Vec<Moved>,
    pub skipped: Vec<String>,
    /// Sets left untouched because removing them would not have left a copy behind.
    pub protected_groups: usize,
}

fn identity(path: &str) -> Option<(u64, u64)> {
    // Follows symlinks, so a link and its target — or two spellings of one file on a
    // case-insensitive volume — compare equal.
    fs::metadata(path).ok().map(|m| (m.dev(), m.ino()))
}

/// Moves the chosen copies of each set to the Trash, but only when at least one copy that is
/// not being removed is still on disk. This is the last line of defence for "never delete the
/// last copy": the UI already refuses such a selection, and the engine re-checks it against
/// the real filesystem at the moment of removal, so a stale selection (a kept copy that was
/// moved or deleted since the scan) cannot cost the user their only file.
///
/// A copy that is the same file as a kept one (hard link, symlink, other-case spelling) is
/// never trashed either.
pub fn remove(groups: &[RemoveGroup], trash_dir: Option<&Path>, deny: &Denylist) -> RemoveResult {
    let mut result = RemoveResult::default();
    let mut to_trash: Vec<TrashItem> = Vec::new();
    for group in groups {
        let kept: Vec<(u64, u64)> = group
            .keep
            .iter()
            .filter(|k| !group.remove.contains(k))
            .filter_map(|k| identity(k))
            .collect();
        if kept.is_empty() {
            result.protected_groups += 1;
            result.skipped.extend(group.remove.iter().cloned());
            continue;
        }
        for path in &group.remove {
            match identity(path) {
                Some(id) if kept.contains(&id) => result.skipped.push(path.clone()),
                _ => to_trash.push(TrashItem { path: path.clone(), size: None }),
            }
        }
    }
    let moved = removal::move_to_trash(&to_trash, trash_dir, deny);
    result.moved = moved.moved;
    result.skipped.extend(moved.skipped);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(dir: &Path, name: &str, byte: u8, len: usize) {
        fs::write(dir.join(name), vec![byte; len]).unwrap();
    }

    #[test]
    fn finds_identical_files_only() {
        let tmp = tempfile::tempdir().unwrap();
        let d = tmp.path();
        write(d, "a.bin", 7, 20_000);
        write(d, "b.bin", 7, 20_000); // duplicate of a
        write(d, "c.bin", 8, 20_000); // same size, different content
        write(d, "tiny1", 1, 100); // below minimum
        write(d, "tiny2", 1, 100);
        write(d, ".hidden1", 9, 20_000); // hidden: ignored
        write(d, ".hidden2", 9, 20_000);
        let mut tail_a = vec![5u8; 40_000];
        let mut tail_b = tail_a.clone();
        tail_a[39_999] = 1; // differs only after the partial-hash window
        tail_b[39_999] = 2;
        fs::write(d.join("t1"), tail_a).unwrap();
        fs::write(d.join("t2"), tail_b).unwrap();

        let groups = find_duplicates(&[d.to_path_buf()], &AtomicBool::new(false));
        assert_eq!(groups.len(), 1, "{groups:?}");
        assert_eq!(groups[0].files.len(), 2);
        assert_eq!(groups[0].unit_size, 20_000);
    }

    #[test]
    fn skips_package_contents() {
        let tmp = tempfile::tempdir().unwrap();
        let pkg = tmp.path().join("X.photoslibrary");
        fs::create_dir(&pkg).unwrap();
        write(&pkg, "one", 3, 20_000);
        write(&pkg, "two", 3, 20_000);
        let groups = find_duplicates(&[tmp.path().to_path_buf()], &AtomicBool::new(false));
        assert!(groups.is_empty());
    }

    fn rg(keep: &[&Path], remove: &[&Path]) -> RemoveGroup {
        RemoveGroup {
            keep: keep.iter().map(|p| p.to_string_lossy().into_owned()).collect(),
            remove: remove.iter().map(|p| p.to_string_lossy().into_owned()).collect(),
        }
    }

    #[test]
    fn removes_the_unwanted_copies_and_keeps_the_chosen_one() {
        let d = tempfile::tempdir().unwrap();
        let trash = d.path().join("trash");
        for n in ["a", "b", "c"] {
            write(d.path(), n, 7, 6000);
        }
        let r = remove(&[rg(&[&d.path().join("b")], &[&d.path().join("a"), &d.path().join("c")])], Some(&trash), &Denylist::new());
        assert_eq!(r.moved.len(), 2);
        assert_eq!(r.protected_groups, 0);
        assert!(d.path().join("b").exists());
        assert!(!d.path().join("a").exists() && !d.path().join("c").exists());
    }

    #[test]
    fn a_set_with_nothing_kept_is_never_touched() {
        let d = tempfile::tempdir().unwrap();
        let trash = d.path().join("trash");
        write(d.path(), "a", 7, 6000);
        write(d.path(), "b", 7, 6000);
        let r = remove(&[rg(&[], &[&d.path().join("a"), &d.path().join("b")])], Some(&trash), &Denylist::new());
        assert!(r.moved.is_empty());
        assert_eq!(r.protected_groups, 1);
        assert_eq!(r.skipped.len(), 2);
        assert!(d.path().join("a").exists() && d.path().join("b").exists());
    }

    #[test]
    fn a_kept_copy_that_vanished_since_the_scan_protects_the_set() {
        let d = tempfile::tempdir().unwrap();
        let trash = d.path().join("trash");
        write(d.path(), "b", 7, 6000);
        // "a" was the copy to keep, but it was deleted after the scan.
        let r = remove(&[rg(&[&d.path().join("a")], &[&d.path().join("b")])], Some(&trash), &Denylist::new());
        assert!(r.moved.is_empty());
        assert_eq!(r.protected_groups, 1);
        assert!(d.path().join("b").exists(), "the only remaining copy stays");
    }

    #[test]
    fn a_path_listed_as_both_kept_and_removed_counts_as_not_kept() {
        let d = tempfile::tempdir().unwrap();
        let trash = d.path().join("trash");
        write(d.path(), "a", 7, 6000);
        let a = d.path().join("a");
        let r = remove(&[rg(&[&a], &[&a])], Some(&trash), &Denylist::new());
        assert!(r.moved.is_empty());
        assert_eq!(r.protected_groups, 1);
        assert!(a.exists());
    }

    #[test]
    fn a_hard_link_to_the_kept_file_is_not_trashed() {
        let d = tempfile::tempdir().unwrap();
        let trash = d.path().join("trash");
        write(d.path(), "keep", 7, 6000);
        fs::hard_link(d.path().join("keep"), d.path().join("alias")).unwrap();
        write(d.path(), "real-copy", 7, 6000);
        let r = remove(
            &[rg(&[&d.path().join("keep")], &[&d.path().join("alias"), &d.path().join("real-copy")])],
            Some(&trash),
            &Denylist::new(),
        );
        assert_eq!(r.moved.len(), 1, "only the independent copy is moved");
        assert!(d.path().join("alias").exists());
        assert!(!d.path().join("real-copy").exists());
    }

    #[test]
    fn excluded_folders_never_show_up_as_duplicates() {
        let d = tempfile::tempdir().unwrap();
        fs::create_dir_all(d.path().join("project")).unwrap();
        write(d.path(), "one", 9, 6000);
        write(&d.path().join("project"), "two", 9, 6000);
        let all = find_duplicates(&[d.path().to_path_buf()], &AtomicBool::new(false));
        assert_eq!(all.len(), 1);

        let home = tempfile::tempdir().unwrap();
        crate::exclusions::add(home.path(), &d.path().join("project").to_string_lossy()).unwrap();
        let ex = Exclusions::load(home.path());
        let none = find_duplicates_excluding(&[d.path().to_path_buf()], &ex, &AtomicBool::new(false));
        assert!(none.is_empty(), "a set needs two visible copies");
    }

    #[test]
    fn copies_inside_dependency_and_build_folders_are_not_duplicates() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path();
        // A real project: a source file, a vendored copy and a build copy of the same bytes.
        fs::create_dir_all(p.join("app/node_modules/left-pad")).unwrap();
        fs::create_dir_all(p.join("app/target")).unwrap();
        fs::write(p.join("app/Cargo.toml"), "x").unwrap();
        write(&p.join("app"), "logo.png", 5, 6000);
        write(&p.join("app/node_modules/left-pad"), "logo.png", 5, 6000);
        write(&p.join("app/target"), "logo.png", 5, 6000);
        assert!(find_duplicates(&[p.to_path_buf()], &AtomicBool::new(false)).is_empty(), "only one visible copy");

        // A folder merely *named* target, with no Cargo.toml beside it, is the user's own.
        fs::create_dir_all(p.join("notes/target")).unwrap();
        write(&p.join("notes"), "a.bin", 6, 6000);
        write(&p.join("notes/target"), "b.bin", 6, 6000);
        let groups = find_duplicates(&[p.to_path_buf()], &AtomicBool::new(false));
        assert_eq!(groups.len(), 1);
        assert_eq!(groups[0].files.len(), 2);
    }
}
