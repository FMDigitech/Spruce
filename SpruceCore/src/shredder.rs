//! Secure shredder: overwrite with random bytes, then delete. Scoped to ordinary
//! user-writable regular files; symlinks (leaf or ancestor) are rejected so a link can't
//! redirect the overwrite.

use crate::safety::{self, Denylist};
use crate::util;
use serde::Serialize;
use std::fs::{self, File};
use std::io::{Seek, SeekFrom, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::io::FromRawFd;
use std::path::{Path, PathBuf};

/// macOS-specific: fail the open if *any* path component is a symlink.
const O_NOFOLLOW_ANY: i32 = 0x2000_0000;

#[derive(Debug, Serialize, Default)]
pub struct ShredResult {
    pub succeeded: Vec<String>,
    pub failed: Vec<String>,
}

/// macOS exposes these fixed aliases at the root; normalise before comparing with realpath.
fn normalized_system_alias(path: &str) -> String {
    for alias in ["/var", "/tmp", "/etc"] {
        if path == alias || path.starts_with(&format!("{alias}/")) {
            return format!("/private{path}");
        }
    }
    path.to_string()
}

/// Canonical path when `path` is safe to shred, otherwise `None`.
pub fn safe_canonical_candidate(path: &Path, deny: &Denylist) -> Option<PathBuf> {
    let canonical = fs::canonicalize(path).ok()?;
    let canonical_str = canonical.to_str()?;
    let standardized = safety::standardize(path.to_str()?);
    if normalized_system_alias(&standardized) != canonical_str || deny.is_blocked(Path::new(&standardized)) {
        return None;
    }
    if !util::is_writable(&canonical) || !fs::metadata(&canonical).ok()?.is_file() {
        return None;
    }
    Some(canonical)
}

fn overwrite_and_delete(canonical: &Path, passes: u32) -> bool {
    let Ok(c) = std::ffi::CString::new(canonical.as_os_str().as_bytes()) else { return false };
    let fd = unsafe { libc::open(c.as_ptr(), libc::O_WRONLY | O_NOFOLLOW_ANY | libc::O_CLOEXEC) };
    if fd < 0 {
        return false;
    }
    let mut file = unsafe { File::from_raw_fd(fd) };
    let Ok(md) = file.metadata() else { return false };
    if !md.is_file() {
        return false;
    }
    let size = md.len() as usize;
    let chunk = size.min(1 << 20);
    let mut buf = vec![0u8; chunk];
    for _ in 0..passes.max(1) {
        if file.seek(SeekFrom::Start(0)).is_err() {
            return false;
        }
        let mut remaining = size;
        while remaining > 0 {
            let n = remaining.min(chunk);
            unsafe { libc::arc4random_buf(buf.as_mut_ptr().cast(), n) };
            if file.write_all(&buf[..n]).is_err() {
                return false;
            }
            remaining -= n;
        }
    }
    let _ = file.sync_all();
    drop(file);
    fs::remove_file(canonical).is_ok()
}

pub fn shred(paths: &[String], passes: u32) -> ShredResult {
    let deny = Denylist::new();
    let mut r = ShredResult::default();
    for p in paths {
        let ok = safe_canonical_candidate(Path::new(p), &deny)
            .map(|c| overwrite_and_delete(&c, passes))
            .unwrap_or(false);
        if ok { r.succeeded.push(p.clone()) } else { r.failed.push(p.clone()) }
    }
    r
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_leaf_symlink_without_touching_destination() {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("destination.txt");
        let link = dir.path().join("selected-link.txt");
        fs::write(&dest, b"keep this content").unwrap();
        std::os::unix::fs::symlink(&dest, &link).unwrap();

        let r = shred(&[util::s(&link)], 1);
        assert!(r.succeeded.is_empty());
        assert_eq!(r.failed.len(), 1);
        assert_eq!(fs::read(&dest).unwrap(), b"keep this content");
        assert!(fs::symlink_metadata(&link).is_ok());
    }

    #[test]
    fn rejects_ancestor_symlink() {
        let dir = tempfile::tempdir().unwrap();
        let real = dir.path().join("real");
        fs::create_dir(&real).unwrap();
        fs::write(real.join("f"), b"data").unwrap();
        let linked = dir.path().join("linked");
        std::os::unix::fs::symlink(&real, &linked).unwrap();
        let r = shred(&[util::s(&linked.join("f"))], 1);
        assert_eq!(r.failed.len(), 1);
        assert!(real.join("f").exists());
    }

    #[test]
    fn shreds_ordinary_file_and_refuses_directories() {
        let dir = tempfile::tempdir().unwrap();
        let f = dir.path().join("ordinary.txt");
        fs::write(&f, vec![7u8; 3_000_000]).unwrap();
        let r = shred(&[util::s(&f), util::s(dir.path())], 2);
        assert_eq!(r.succeeded, vec![util::s(&f)]);
        assert_eq!(r.failed.len(), 1);
        assert!(!f.exists());
    }
}
