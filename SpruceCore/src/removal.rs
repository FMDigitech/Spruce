//! Moving to Trash, restoring, emptying and permanently deleting (`RemovalService`).

use crate::safety::Denylist;
use crate::scan;
use crate::util::{self, move_path, remove_any};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;

#[derive(Debug, Deserialize)]
pub struct TrashItem {
    pub path: String,
    /// Known size; computed when absent.
    pub size: Option<i64>,
}

#[derive(Debug, Serialize, Deserialize, Clone)]
pub struct Moved {
    pub original_path: String,
    pub trash_path: String,
    pub size: i64,
}

#[derive(Debug, Serialize, Default)]
pub struct MoveResult {
    pub moved: Vec<Moved>,
    pub skipped: Vec<String>,
}

fn default_trash() -> PathBuf {
    util::home().join(".Trash")
}

fn available_trash_path(source: &Path, trash: &Path) -> PathBuf {
    let name = source.file_name().map(|n| n.to_os_string()).unwrap_or_default();
    let first = trash.join(&name);
    if fs::symlink_metadata(&first).is_err() {
        return first;
    }
    let base = source.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let suffix: String = util::uuid_v4().chars().take(6).collect();
    let unique = format!("{base} {suffix}");
    match source.extension() {
        Some(ext) => trash.join(format!("{unique}.{}", ext.to_string_lossy())),
        None => trash.join(unique),
    }
}

pub fn move_to_trash(items: &[TrashItem], trash_dir: Option<&Path>, deny: &Denylist) -> MoveResult {
    let trash = trash_dir.map(Path::to_path_buf).unwrap_or_else(default_trash);
    if fs::create_dir_all(&trash).is_err() {
        return MoveResult { moved: vec![], skipped: items.iter().map(|i| i.path.clone()).collect() };
    }
    let mut result = MoveResult::default();
    let cancel = AtomicBool::new(false);
    for item in items {
        let src = Path::new(&item.path);
        if deny.is_blocked(src) {
            result.skipped.push(item.path.clone());
            continue;
        }
        let size = item.size.unwrap_or_else(|| scan::dir_size(src, &cancel) as i64);
        let dst = available_trash_path(src, &trash);
        match move_path(src, &dst) {
            Ok(()) => result.moved.push(Moved { original_path: item.path.clone(), trash_path: util::s(&dst), size }),
            Err(_) => result.skipped.push(item.path.clone()),
        }
    }
    result
}

/// Permanently empties the trash directory. `true` when every child was removed.
pub fn empty_trash(trash_dir: Option<&Path>) -> bool {
    let trash = trash_dir.map(Path::to_path_buf).unwrap_or_else(default_trash);
    let Ok(md) = fs::metadata(&trash) else { return true };
    if !md.is_dir() {
        return false;
    }
    let Ok(rd) = fs::read_dir(&trash) else { return false };
    let children: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
    children.par_iter().map(|c| remove_any(c).is_ok()).reduce(|| true, |a, b| a && b)
}

/// Returns the trash paths that could not be removed.
pub fn delete_permanently(trash_paths: &[String]) -> Vec<String> {
    trash_paths
        .par_iter()
        .filter(|p| fs::symlink_metadata(p).is_ok() && remove_any(Path::new(p)).is_err())
        .cloned()
        .collect()
}

#[derive(Debug, Deserialize)]
pub struct RestoreItem {
    pub original_path: String,
    pub trash_path: String,
}

pub fn restored_destination(destination: &Path) -> PathBuf {
    let stem = destination.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let name = match destination.extension() {
        Some(e) => format!("{stem} restored.{}", e.to_string_lossy()),
        None => format!("{stem} restored"),
    };
    destination.parent().unwrap_or(Path::new("/")).join(name)
}

/// Returns the paths that could not be restored.
pub fn restore(items: &[RestoreItem]) -> Vec<String> {
    let mut failures = Vec::new();
    for item in items {
        let src = Path::new(&item.trash_path);
        if fs::symlink_metadata(src).is_err() {
            failures.push(item.trash_path.clone());
            continue;
        }
        let mut dst = PathBuf::from(&item.original_path);
        if fs::symlink_metadata(&dst).is_ok() {
            dst = restored_destination(&dst);
        }
        let ok = dst.parent().map(|p| fs::create_dir_all(p).is_ok()).unwrap_or(false) && move_path(src, &dst).is_ok();
        if !ok {
            failures.push(item.original_path.clone());
        }
    }
    failures
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> (tempfile::TempDir, PathBuf, PathBuf, PathBuf) {
        let root = tempfile::tempdir().unwrap();
        let src = root.path().join("source");
        let trash = root.path().join("trash");
        fs::create_dir_all(&src).unwrap();
        let file = src.join("leftover.plist");
        fs::write(&file, b"fixture").unwrap();
        (root, src, trash, file)
    }

    #[test]
    fn move_restore_and_delete_roundtrip() {
        let (_root, _src, trash, file) = fixture();
        let deny = Denylist::new();
        let r = move_to_trash(&[TrashItem { path: util::s(&file), size: Some(8) }], Some(&trash), &deny);
        assert_eq!(r.moved.len(), 1);
        assert!(r.skipped.is_empty());
        assert!(!file.exists());
        assert!(Path::new(&r.moved[0].trash_path).exists());

        let items = [RestoreItem { original_path: r.moved[0].original_path.clone(), trash_path: r.moved[0].trash_path.clone() }];
        assert!(restore(&items).is_empty());
        assert!(file.exists());

        let r2 = move_to_trash(&[TrashItem { path: util::s(&file), size: None }], Some(&trash), &deny);
        assert!(delete_permanently(&[r2.moved[0].trash_path.clone()]).is_empty());
        assert!(!Path::new(&r2.moved[0].trash_path).exists());
    }

    #[test]
    fn name_collisions_get_unique_trash_names_and_restore_never_overwrites() {
        let (_root, src, trash, file) = fixture();
        let deny = Denylist::new();
        fs::create_dir_all(&trash).unwrap();
        fs::write(trash.join("leftover.plist"), b"already here").unwrap();
        let r = move_to_trash(&[TrashItem { path: util::s(&file), size: None }], Some(&trash), &deny);
        assert_ne!(Path::new(&r.moved[0].trash_path), trash.join("leftover.plist"));

        fs::write(&file, b"new original").unwrap();
        let items = [RestoreItem { original_path: util::s(&file), trash_path: r.moved[0].trash_path.clone() }];
        assert!(restore(&items).is_empty());
        assert_eq!(fs::read(&file).unwrap(), b"new original");
        assert!(src.join("leftover restored.plist").exists());
    }

    #[test]
    fn blocked_paths_are_skipped_and_empty_trash_clears_everything() {
        let (_root, _src, trash, _file) = fixture();
        let r = move_to_trash(&[TrashItem { path: "/System/Library".into(), size: None }], Some(&trash), &Denylist::new());
        assert_eq!(r.skipped, vec!["/System/Library".to_string()]);

        fs::write(trash.join("a"), b"1").unwrap();
        fs::create_dir_all(trash.join("d/e")).unwrap();
        fs::write(trash.join("d/e/f"), b"2").unwrap();
        assert!(empty_trash(Some(&trash)));
        assert_eq!(fs::read_dir(&trash).unwrap().count(), 0);
    }
}
