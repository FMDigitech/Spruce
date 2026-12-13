//! Large, user-visible storage that is not "junk" in the cache sense: Mail's copies of opened
//! attachments and local iPhone/iPad backups.
//!
//! Mail Downloads are re-fetched from the server when needed. Device backups can be the only copy
//! of someone's phone, so they are listed with the device name and date and never pre-selected.

use crate::junk::JunkItem;
use crate::safety::Denylist;
use crate::scan;
use crate::util;
use rayon::prelude::*;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;

pub const MAIL_DOWNLOADS: &str = "Mail Downloads";
pub const IOS_BACKUPS: &str = "iOS Backups";

fn children(dir: &Path) -> Vec<PathBuf> {
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    rd.flatten()
        .filter(|e| e.file_name().as_encoded_bytes().first() != Some(&b'.'))
        .map(|e| e.path())
        .collect()
}

fn mail_downloads(home: &Path, include_protected: bool, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    let mut roots = vec![home.join("Library/Mail Downloads")];
    // Mail's container is another app's data: opening it without Full Disk Access raises a prompt.
    if include_protected {
        roots.push(home.join("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"));
    }
    roots
        .iter()
        .flat_map(|r| children(r))
        .filter(|p| !deny.is_blocked(p))
        .collect::<Vec<_>>()
        .into_par_iter()
        .filter_map(|p| {
            let size = scan::dir_size(&p, cancel) as i64;
            (size > 0).then(|| JunkItem {
                path: util::s(&p),
                category: MAIL_DOWNLOADS,
                size,
                reason: "Copy of a Mail attachment you opened; Mail downloads it again if needed.".into(),
                is_protected: false,
                is_selected: true,
            })
        })
        .collect()
}

/// "Device Name" and "Last Backup Date" from a backup's `Info.plist`, when readable.
fn backup_label(dir: &Path) -> Option<String> {
    let dict = plist::Value::from_file(dir.join("Info.plist")).ok()?.into_dictionary()?;
    let name = dict.get("Device Name").and_then(|v| v.as_string()).unwrap_or("A device");
    let date = dict.get("Last Backup Date").and_then(|v| v.as_date()).map(|d| {
        let s = d.to_xml_format();
        s.split('T').next().unwrap_or("").to_string()
    });
    Some(match date {
        Some(d) if !d.is_empty() => format!("Backup of \"{name}\" from {d}. May be your only copy, so keep it unless it is backed up elsewhere."),
        _ => format!("Backup of \"{name}\". May be your only copy, so keep it unless it is backed up elsewhere."),
    })
}

fn ios_backups(home: &Path, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    children(&home.join("Library/Application Support/MobileSync/Backup"))
        .into_par_iter()
        .filter(|p| !deny.is_blocked(p))
        .filter_map(|p| {
            let size = scan::dir_size(&p, cancel) as i64;
            (size > 0).then(|| JunkItem {
                reason: backup_label(&p).unwrap_or_else(|| "Device backup. May be your only copy, so keep it unless it is backed up elsewhere.".into()),
                path: util::s(&p),
                category: IOS_BACKUPS,
                size,
                is_protected: false,
                is_selected: false,
            })
        })
        .collect()
}

pub fn scan(home: &Path, include_protected: bool, deny: &Denylist, cancel: &AtomicBool) -> Vec<JunkItem> {
    let mut items = mail_downloads(home, include_protected, deny, cancel);
    items.extend(ios_backups(home, deny, cancel));
    items
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mail_downloads_are_selected_and_backups_never_are() {
        let home = tempfile::tempdir().unwrap();
        let h = home.path();
        let mail = h.join("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/ABC-123");
        fs::create_dir_all(&mail).unwrap();
        fs::write(mail.join("invoice.pdf"), vec![1u8; 30_000]).unwrap();

        let backup = h.join("Library/Application Support/MobileSync/Backup/0000-1111");
        fs::create_dir_all(&backup).unwrap();
        fs::write(backup.join("Manifest.db"), vec![2u8; 30_000]).unwrap();
        let mut d = plist::Dictionary::new();
        d.insert("Device Name".into(), "Francesco's iPhone".into());
        plist::Value::Dictionary(d).to_file_xml(backup.join("Info.plist")).unwrap();

        let items = scan(h, true, &Denylist::with_home(h), &AtomicBool::new(false));
        assert!(!scan(h, false, &Denylist::with_home(h), &AtomicBool::new(false)).iter().any(|i| i.category == MAIL_DOWNLOADS), "container is skipped without Full Disk Access");
        let mail_item = items.iter().find(|i| i.category == MAIL_DOWNLOADS).unwrap();
        assert!(mail_item.is_selected);
        let backup_item = items.iter().find(|i| i.category == IOS_BACKUPS).unwrap();
        assert!(!backup_item.is_selected);
        assert!(backup_item.reason.contains("Francesco's iPhone"), "{}", backup_item.reason);
    }

    #[test]
    fn missing_folders_yield_nothing() {
        let home = tempfile::tempdir().unwrap();
        assert!(scan(home.path(), true, &Denylist::with_home(home.path()), &AtomicBool::new(false)).is_empty());
    }
}
