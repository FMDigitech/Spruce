//! Parallel recursive sizing of the children of a directory (Space Lens).
//!
//! Semantics match `LeftoverAnalyzer.recursiveSize`: sum of allocated bytes of regular
//! files, hidden files and package contents included, symlinks not followed.

use rayon::prelude::*;
use serde::Serialize;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

#[derive(Debug, Clone, Serialize)]
pub struct Entry {
    pub path: String,
    pub name: String,
    pub size: u64,
}

/// Allocated size in bytes (`st_blocks` is always in 512-byte units).
#[inline]
fn allocated(md: &fs::Metadata) -> u64 {
    md.blocks() * 512
}

pub fn dir_size(path: &Path, cancel: &AtomicBool) -> u64 {
    if cancel.load(Ordering::Relaxed) {
        return 0;
    }
    let Ok(md) = fs::symlink_metadata(path) else { return 0 };
    if md.is_file() {
        return allocated(&md);
    }
    if !md.is_dir() {
        return 0;
    }
    walk(path, cancel)
}

fn walk(dir: &Path, cancel: &AtomicBool) -> u64 {
    let Ok(rd) = fs::read_dir(dir) else { return 0 };
    let entries: Vec<fs::DirEntry> = rd.flatten().collect();
    entries
        .par_iter()
        .map(|e| {
            if cancel.load(Ordering::Relaxed) {
                return 0;
            }
            let Ok(ft) = e.file_type() else { return 0 };
            if ft.is_dir() {
                walk(&e.path(), cancel)
            } else if ft.is_file() {
                e.metadata().map(|m| allocated(&m)).unwrap_or(0)
            } else {
                0
            }
        })
        .sum()
}

/// Sizes every direct child of `root`, largest first, dropping empty ones.
pub fn scan_children(root: &Path, cancel: &AtomicBool) -> Vec<Entry> {
    let Ok(rd) = fs::read_dir(root) else { return Vec::new() };
    let children: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
    let mut out: Vec<Entry> = children
        .par_iter()
        .filter_map(|p| {
            let size = dir_size(p, cancel);
            (size > 0).then(|| Entry {
                path: p.to_string_lossy().into_owned(),
                name: p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default(),
                size,
            })
        })
        .collect();
    out.sort_by_key(|a| std::cmp::Reverse(a.size));
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn sums_nested_files_and_ignores_symlinks() {
        let tmp = tempfile::tempdir().unwrap();
        let sub = tmp.path().join("a/b");
        fs::create_dir_all(&sub).unwrap();
        fs::File::create(sub.join("f1")).unwrap().write_all(&vec![1u8; 100_000]).unwrap();
        fs::File::create(tmp.path().join("a/.hidden")).unwrap().write_all(&vec![2u8; 50_000]).unwrap();
        std::os::unix::fs::symlink(&sub, tmp.path().join("a/link")).unwrap();

        let cancel = AtomicBool::new(false);
        let entries = scan_children(tmp.path(), &cancel);
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].name, "a");
        assert!(entries[0].size >= 150_000, "hidden files must count: {}", entries[0].size);
        assert!(entries[0].size < 300_000, "symlink must not be followed: {}", entries[0].size);
    }

    #[test]
    fn cancellation_returns_quickly_with_zero() {
        let tmp = tempfile::tempdir().unwrap();
        fs::write(tmp.path().join("f"), vec![0u8; 10_000]).unwrap();
        let cancel = AtomicBool::new(true);
        assert!(scan_children(tmp.path(), &cancel).is_empty());
    }
}
