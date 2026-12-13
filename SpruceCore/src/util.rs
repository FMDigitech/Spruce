//! Shared helpers: home directory, text folding, natural ordering, random ids, JSON-friendly
//! lossy paths and cross-volume moves.

use std::cmp::Ordering;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use unicode_normalization::char::is_combining_mark;
use unicode_normalization::UnicodeNormalization;

/// Current user's home directory (`$HOME`, falling back to the passwd entry, which is what
/// the root helper has under launchd).
pub fn home() -> PathBuf {
    if let Some(h) = std::env::var_os("HOME").filter(|h| !h.is_empty()) {
        return PathBuf::from(h);
    }
    unsafe {
        let pw = libc::getpwuid(libc::getuid());
        if !pw.is_null() && !(*pw).pw_dir.is_null() {
            let dir = std::ffi::CStr::from_ptr((*pw).pw_dir).to_string_lossy().into_owned();
            return PathBuf::from(dir);
        }
    }
    PathBuf::from("/var/empty")
}

pub fn s(p: &Path) -> String {
    p.to_string_lossy().into_owned()
}

/// Diacritic- and case-insensitive letters-only form used for name matching.
pub fn normalize(value: &str) -> String {
    value
        .nfd()
        .filter(|c| !is_combining_mark(*c))
        .flat_map(|c| c.to_lowercase())
        .filter(|c| c.is_alphabetic())
        .collect()
}

/// Finder-like ordering: case-insensitive, runs of digits compared numerically.
pub fn natural_cmp(a: &str, b: &str) -> Ordering {
    let (mut ai, mut bi) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (ai.peek().copied(), bi.peek().copied()) {
            (None, None) => return a.cmp(b),
            (None, Some(_)) => return Ordering::Less,
            (Some(_), None) => return Ordering::Greater,
            (Some(x), Some(y)) if x.is_ascii_digit() && y.is_ascii_digit() => {
                let mut xn = String::new();
                while let Some(c) = ai.peek().copied().filter(char::is_ascii_digit) {
                    xn.push(c);
                    ai.next();
                }
                let mut yn = String::new();
                while let Some(c) = bi.peek().copied().filter(char::is_ascii_digit) {
                    yn.push(c);
                    bi.next();
                }
                let (xt, yt) = (xn.trim_start_matches('0'), yn.trim_start_matches('0'));
                let ord = xt.len().cmp(&yt.len()).then_with(|| xt.cmp(yt));
                if ord != Ordering::Equal {
                    return ord;
                }
            }
            (Some(x), Some(y)) => {
                let (xl, yl) = (x.to_lowercase().next().unwrap_or(x), y.to_lowercase().next().unwrap_or(y));
                if xl != yl {
                    return xl.cmp(&yl);
                }
                ai.next();
                bi.next();
            }
        }
    }
}

pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut buf = [0u8; N];
    unsafe { libc::arc4random_buf(buf.as_mut_ptr().cast(), N) };
    buf
}

/// RFC 4122 v4 UUID, uppercase like `UUID().uuidString`.
pub fn uuid_v4() -> String {
    let mut b = random_bytes::<16>();
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let h: Vec<String> = b.iter().map(|x| format!("{x:02X}")).collect();
    format!("{}-{}-{}-{}-{}", h[0..4].concat(), h[4..6].concat(), h[6..8].concat(), h[8..10].concat(), h[10..16].concat())
}

/// `rename`, falling back to copy+delete across volumes (what `FileManager.moveItem` does).
pub fn move_path(src: &Path, dst: &Path) -> io::Result<()> {
    match fs::rename(src, dst) {
        Ok(()) => Ok(()),
        Err(e) if e.raw_os_error() == Some(libc::EXDEV) => {
            copy_recursive(src, dst)?;
            remove_any(src)
        }
        Err(e) => Err(e),
    }
}

fn copy_recursive(src: &Path, dst: &Path) -> io::Result<()> {
    let md = fs::symlink_metadata(src)?;
    if md.file_type().is_symlink() {
        std::os::unix::fs::symlink(fs::read_link(src)?, dst)
    } else if md.is_dir() {
        fs::create_dir(dst)?;
        for e in fs::read_dir(src)? {
            let e = e?;
            copy_recursive(&e.path(), &dst.join(e.file_name()))?;
        }
        fs::set_permissions(dst, md.permissions())
    } else {
        fs::copy(src, dst).map(|_| ())
    }
}

/// Removes a file, symlink or directory tree without following links.
pub fn remove_any(path: &Path) -> io::Result<()> {
    let md = fs::symlink_metadata(path)?;
    if md.is_dir() {
        fs::remove_dir_all(path)
    } else {
        fs::remove_file(path)
    }
}

pub fn is_writable(path: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;
    std::ffi::CString::new(path.as_os_str().as_bytes())
        .map(|c| unsafe { libc::access(c.as_ptr(), libc::W_OK) } == 0)
        .unwrap_or(false)
}

/// `true` when this process has Full Disk Access. Opening the TCC database is refused silently
/// without it, so unlike touching another app's container this never raises a permission prompt.
///
/// Opening `~/Library/Containers/<other app>` or `Group Containers/<other app>` without it makes
/// macOS ask "access data from other apps" and blocks the calling thread until the user answers,
/// which would stall a background scan indefinitely. Scans use this to skip those folders instead.
pub fn has_full_disk_access() -> bool {
    fs::File::open(home().join("Library/Application Support/com.apple.TCC/TCC.db")).is_ok()
}

pub fn now_epoch() -> f64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

/// Total and available bytes of the volume that holds `path`.
pub fn volume_usage(path: &Path) -> (u64, u64) {
    use std::os::unix::ffi::OsStrExt;
    let Ok(c) = std::ffi::CString::new(path.as_os_str().as_bytes()) else { return (0, 0) };
    unsafe {
        let mut st: libc::statfs = std::mem::zeroed();
        if libc::statfs(c.as_ptr(), &mut st) != 0 {
            return (0, 0);
        }
        let bs = st.f_bsize as u64;
        (st.f_blocks * bs, st.f_bavail * bs)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_folds_case_and_diacritics() {
        assert_eq!(normalize("Café Résumé 2"), "caferesume");
        assert_eq!(normalize("Microsoft Office"), "microsoftoffice");
    }

    #[test]
    fn natural_order_compares_numbers() {
        assert_eq!(natural_cmp("App 2", "App 10"), Ordering::Less);
        assert_eq!(natural_cmp("apple", "Banana"), Ordering::Less);
    }

    #[test]
    fn uuid_has_expected_shape() {
        let u = uuid_v4();
        assert_eq!(u.len(), 36);
        assert_eq!(u.chars().filter(|c| *c == '-').count(), 4);
    }
}
