//! Browser cache scanner. Only cache folders: browsers rebuild them, whereas cookies and
//! history are live databases that must not be touched while the browser runs.

use crate::safety::Denylist;
use crate::scan;
use crate::util;
use serde::Serialize;
use std::path::Path;
use std::sync::atomic::AtomicBool;

const BROWSER_CACHES: &[(&str, &str)] = &[
    ("Safari", "Library/Caches/com.apple.Safari"),
    ("Google Chrome", "Library/Caches/Google/Chrome"),
    ("Firefox", "Library/Caches/Firefox"),
    ("Microsoft Edge", "Library/Caches/Microsoft Edge"),
    ("Brave", "Library/Caches/BraveSoftware"),
];

#[derive(Debug, Serialize)]
pub struct BrowserDataItem {
    pub browser_name: &'static str,
    pub path: String,
    pub size: i64,
    pub is_selected: bool,
}

pub fn scan(cancel: &AtomicBool) -> Vec<BrowserDataItem> {
    scan_in(&util::home(), cancel)
}

pub fn scan_in(home: &Path, cancel: &AtomicBool) -> Vec<BrowserDataItem> {
    let deny = Denylist::with_home(home);
    let mut items: Vec<BrowserDataItem> = BROWSER_CACHES
        .iter()
        .filter_map(|(name, rel)| {
            let p = home.join(rel);
            if !p.exists() || deny.is_blocked(&p) {
                return None;
            }
            let size = scan::dir_size(&p, cancel) as i64;
            (size > 0).then(|| BrowserDataItem { browser_name: name, path: util::s(&p), size, is_selected: true })
        })
        .collect();
    items.sort_by_key(|a| std::cmp::Reverse(a.size));
    items
}
