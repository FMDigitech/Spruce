//! "Don't suggest again": folders and files the user never wants Spruce to propose.
//!
//! The list lives in `~/Library/Application Support/Spruce/exclusions.json` and is read by the
//! engine itself on every scan (junk, duplicates, slimming), so scheduled scans and the CLI
//! honour it exactly like the interactive ones. An entry covers the path and everything under
//! it, which is how one entry excludes a whole project.
//!
//! Matching is case-insensitive because the default macOS volume is, and `~/Desktop/GitHub`
//! and `~/Desktop/Github` are the same folder there. On a case-sensitive volume this can only
//! hide more than asked, never less.

use crate::util;
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Component, Path, PathBuf};

const FILE: &str = "Library/Application Support/Spruce/exclusions.json";

#[derive(Debug, Default, Serialize, Deserialize)]
struct Stored {
    #[serde(default)]
    paths: Vec<String>,
}

#[derive(Debug, Clone, Default)]
pub struct Exclusions {
    /// Original spelling, sorted, as shown to the user.
    paths: Vec<String>,
    /// Lower-cased, without trailing slash, for matching.
    keys: Vec<String>,
}

fn key(path: &str) -> String {
    path.trim_end_matches('/').to_lowercase()
}

impl Exclusions {
    fn file(home: &Path) -> PathBuf {
        home.join(FILE)
    }

    fn from_paths(mut paths: Vec<String>) -> Self {
        paths.retain(|p| !p.is_empty());
        paths.sort();
        paths.dedup_by(|a, b| key(a) == key(b));
        let keys = paths.iter().map(|p| key(p)).collect();
        Self { paths, keys }
    }

    /// A missing or unreadable file means "nothing excluded", never an error: a broken list
    /// must not stop a scan.
    pub fn load(home: &Path) -> Self {
        let stored = fs::read(Self::file(home))
            .ok()
            .and_then(|data| serde_json::from_slice::<Stored>(&data).ok())
            .unwrap_or_default();
        Self::from_paths(stored.paths)
    }

    pub fn paths(&self) -> &[String] {
        &self.paths
    }

    pub fn is_empty(&self) -> bool {
        self.keys.is_empty()
    }

    /// True when `path` is an excluded entry or lives under one.
    pub fn is_excluded(&self, path: &str) -> bool {
        if self.keys.is_empty() {
            return false;
        }
        let candidate = key(path);
        self.keys.iter().any(|k| {
            candidate == *k
                || (candidate.len() > k.len() && candidate.starts_with(k.as_str()) && candidate.as_bytes()[k.len()] == b'/')
        })
    }

    fn save(&self, home: &Path) -> Result<(), String> {
        let file = Self::file(home);
        let dir = file.parent().ok_or("no parent directory")?;
        fs::create_dir_all(dir).map_err(|e| e.to_string())?;
        let data = serde_json::to_vec_pretty(&Stored { paths: self.paths.clone() }).map_err(|e| e.to_string())?;
        let tmp = dir.join(format!(".exclusions-{}.tmp", util::uuid_v4()));
        fs::write(&tmp, data).map_err(|e| e.to_string())?;
        fs::rename(&tmp, &file).map_err(|e| {
            let _ = fs::remove_file(&tmp);
            e.to_string()
        })
    }
}

/// An exclusion must be an absolute, normal path that is neither the filesystem root nor the
/// home folder itself (either would silently hide every suggestion).
fn validate(home: &Path, path: &str) -> Result<String, String> {
    let p = Path::new(path);
    if !p.is_absolute() {
        return Err("the path must be absolute".into());
    }
    if p.components().any(|c| matches!(c, Component::ParentDir | Component::CurDir)) {
        return Err("the path must not contain . or ..".into());
    }
    let clean = path.trim_end_matches('/');
    if clean.is_empty() || key(clean) == key(&util::s(home)) {
        return Err("that folder is too broad to exclude".into());
    }
    Ok(clean.to_string())
}

pub fn list(home: &Path) -> Vec<String> {
    Exclusions::load(home).paths
}

pub fn add(home: &Path, path: &str) -> Result<Vec<String>, String> {
    let clean = validate(home, path)?;
    let mut paths = Exclusions::load(home).paths;
    paths.push(clean);
    let updated = Exclusions::from_paths(paths);
    updated.save(home)?;
    Ok(updated.paths)
}

pub fn remove(home: &Path, path: &str) -> Result<Vec<String>, String> {
    let wanted = key(path);
    let mut paths = Exclusions::load(home).paths;
    paths.retain(|p| key(p) != wanted);
    let updated = Exclusions::from_paths(paths);
    updated.save(home)?;
    Ok(updated.paths)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn home() -> tempfile::TempDir {
        tempfile::tempdir().unwrap()
    }

    #[test]
    fn an_entry_covers_itself_and_everything_below_it_but_not_lookalikes() {
        let ex = Exclusions::from_paths(vec!["/Users/me/Code/admin".into()]);
        assert!(ex.is_excluded("/Users/me/Code/admin"));
        assert!(ex.is_excluded("/Users/me/Code/admin/node_modules"));
        assert!(ex.is_excluded("/Users/me/Code/admin/a/b/c"));
        assert!(!ex.is_excluded("/Users/me/Code/admin2"), "a sibling that shares a prefix is not covered");
        assert!(!ex.is_excluded("/Users/me/Code"));
        assert!(!ex.is_excluded("/Users/me/Code/admi"));
    }

    #[test]
    fn matching_ignores_case_and_a_trailing_slash() {
        let ex = Exclusions::from_paths(vec!["/Users/me/Desktop/GitHub/".into()]);
        assert!(ex.is_excluded("/Users/me/Desktop/Github/app/target"));
        assert!(ex.is_excluded("/users/me/desktop/github"));
    }

    #[test]
    fn the_list_survives_a_restart_and_removal_is_persistent_too() {
        let h = home();
        assert!(list(h.path()).is_empty());
        add(h.path(), "/Users/me/Code/admin").unwrap();
        add(h.path(), "/Users/me/Code/backend").unwrap();
        // A second add of the same folder, spelled differently, does not duplicate it.
        let after = add(h.path(), "/Users/me/code/BACKEND/").unwrap();
        assert_eq!(after.len(), 2);

        let reloaded = Exclusions::load(h.path());
        assert!(reloaded.is_excluded("/Users/me/Code/admin/.next"));
        let left = remove(h.path(), "/Users/me/Code/admin").unwrap();
        assert_eq!(left, vec!["/Users/me/Code/backend".to_string()]);
        assert!(!Exclusions::load(h.path()).is_excluded("/Users/me/Code/admin/.next"));
    }

    #[test]
    fn dangerous_or_malformed_entries_are_refused() {
        let h = home();
        assert!(add(h.path(), "relative/path").is_err());
        assert!(add(h.path(), "/").is_err());
        assert!(add(h.path(), "/Users/me/../other").is_err());
        assert!(add(h.path(), &util::s(h.path())).is_err(), "the whole home folder is too broad");
        assert!(list(h.path()).is_empty(), "nothing was stored");
    }

    #[test]
    fn a_corrupt_file_means_nothing_is_excluded_instead_of_a_failed_scan() {
        let h = home();
        let file = h.path().join(FILE);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(&file, b"{ not json").unwrap();
        assert!(Exclusions::load(h.path()).is_empty());
        // And it can be repaired by adding a new entry.
        assert_eq!(add(h.path(), "/Users/me/x").unwrap().len(), 1);
    }
}
