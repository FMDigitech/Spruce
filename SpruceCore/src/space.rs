//! Space Lens and reclaimable-space accounting.

use crate::scan;
use crate::safety::standardize;
use crate::util;
use serde::Serialize;
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::AtomicBool;

#[derive(Debug, Serialize)]
pub struct SpaceLensResult {
    pub home_entries: Vec<ChildEntry>,
    pub volume_total_size: i64,
    pub volume_free_size: i64,
}

pub fn space_lens(cancel: &AtomicBool) -> SpaceLensResult {
    let home = util::home();
    let (total, free) = util::volume_usage(&home);
    SpaceLensResult {
        home_entries: children(&home, cancel),
        volume_total_size: total as i64,
        volume_free_size: free as i64,
    }
}

#[derive(Debug, Serialize)]
pub struct ChildEntry {
    pub path: String,
    pub name: String,
    pub size: u64,
    pub is_dir: bool,
}

/// One level of the Space Lens drill-down: sizes the direct children of `path`, largest first.
/// Read-only. Symlinks are not followed and are never reported as directories, so the UI cannot
/// be led out of the tree it is browsing.
pub fn children(path: &Path, cancel: &AtomicBool) -> Vec<ChildEntry> {
    scan::scan_children(path, cancel)
        .into_iter()
        .map(|e| {
            let is_dir = std::fs::symlink_metadata(&e.path).map(|m| m.is_dir()).unwrap_or(false);
            ChildEntry { path: e.path, name: e.name, size: e.size, is_dir }
        })
        .collect()
}

/// Counts overlapping cleanup candidates once: shallower paths win, so a cache root already
/// includes any nested candidate. Component-wise ordering keeps every directory's descendants
/// contiguous, so remembering the last accepted path is enough to skip its whole subtree.
pub fn unique_bytes(candidates: &[(String, i64)]) -> i64 {
    let mut by_path: HashMap<String, i64> = HashMap::with_capacity(candidates.len());
    for (path, size) in candidates {
        let e = by_path.entry(standardize(path)).or_insert(0);
        *e = (*e).max((*size).max(0));
    }
    let mut sorted: Vec<(Vec<&str>, i64)> = by_path
        .iter()
        .map(|(p, s)| (p.split('/').filter(|c| !c.is_empty()).collect(), *s))
        .collect();
    sorted.sort_by(|a, b| a.0.cmp(&b.0));

    let mut last: Option<&Vec<&str>> = None;
    let mut total = 0;
    for (comps, size) in &sorted {
        if let Some(l) = last
            && comps.starts_with(l) {
                continue;
            }
        last = Some(comps);
        total += size;
    }
    total
}

#[cfg(test)]
mod tests {
    use super::*;

    fn c(p: &str, s: i64) -> (String, i64) {
        (p.to_string(), s)
    }

    #[test]
    fn children_reports_one_level_with_dir_flag_and_skips_symlink_dirs() {
        let tmp = tempfile::tempdir().unwrap();
        let sub = tmp.path().join("sub");
        std::fs::create_dir_all(sub.join("deep")).unwrap();
        std::fs::write(sub.join("deep/f"), vec![1u8; 100_000]).unwrap();
        std::fs::write(tmp.path().join("file.bin"), vec![2u8; 200_000]).unwrap();
        std::os::unix::fs::symlink(&sub, tmp.path().join("link")).unwrap();

        let cancel = AtomicBool::new(false);
        let kids = children(tmp.path(), &cancel);
        let names: Vec<&str> = kids.iter().map(|k| k.name.as_str()).collect();
        assert_eq!(names, ["file.bin", "sub"], "largest first, symlink dropped");
        assert!(!kids[0].is_dir);
        assert!(kids[1].is_dir);
        assert!(children(&tmp.path().join("missing"), &cancel).is_empty());
    }

    #[test]
    fn deduplicates_equal_and_nested_paths() {
        let total = unique_bytes(&[
            c("/tmp/cache", 1_000), c("/tmp/cache", 900), c("/tmp/cache/Browser", 700),
            c("/tmp/duplicate", 500), c("/tmp/cache-old", 250), c("/tmp/cache-old/nested", 100),
        ]);
        assert_eq!(total, 1_750);
    }

    #[test]
    fn handles_large_nested_trees() {
        let mut v: Vec<(String, i64)> = (0..25_000).map(|i| (format!("/tmp/cache/{}/item-{i}", i / 100), 1)).collect();
        v.push(c("/tmp/cache", 2_000_000));
        assert_eq!(unique_bytes(&v), 2_000_000);
    }
}
