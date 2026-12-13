//! Login/startup items: launchd agents and daemons.

use crate::junk::launch_program;
use crate::safety::Denylist;
use crate::scan;
use crate::util::{self, natural_cmp};
use rayon::prelude::*;
use serde::Serialize;
use std::fs;
use std::path::Path;
use std::sync::atomic::AtomicBool;

#[derive(Debug, Serialize)]
pub struct LoginItem {
    pub path: String,
    pub label: String,
    pub program_path: Option<String>,
    pub is_system_scope: bool,
    pub size: i64,
}

fn scan_dir(dir: &Path, is_system_scope: bool, deny: &Denylist, cancel: &AtomicBool) -> Vec<LoginItem> {
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    let paths: Vec<_> = rd
        .flatten()
        .filter(|e| e.file_name().as_encoded_bytes().first() != Some(&b'.'))
        .map(|e| e.path())
        .collect();
    paths
        .into_par_iter()
        .filter_map(|p| {
            if p.extension().map(|e| !e.eq_ignore_ascii_case("plist")).unwrap_or(true) || deny.is_blocked(&p) {
                return None;
            }
            let dict = plist::Value::from_file(&p).ok()?.into_dictionary()?;
            let label = dict
                .get("Label")
                .and_then(|v| v.as_string())
                .map(str::to_string)
                .unwrap_or_else(|| p.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
            Some(LoginItem {
                size: scan::dir_size(&p, cancel) as i64,
                path: util::s(&p),
                label,
                program_path: launch_program(&dict),
                is_system_scope,
            })
        })
        .collect()
}

pub fn scan_login_items(cancel: &AtomicBool) -> Vec<LoginItem> {
    let home = util::home();
    let deny = Denylist::with_home(&home);
    let mut items = scan_dir(&home.join("Library/LaunchAgents"), false, &deny, cancel);
    items.extend(scan_dir(Path::new("/Library/LaunchAgents"), true, &deny, cancel));
    items.extend(scan_dir(Path::new("/Library/LaunchDaemons"), true, &deny, cancel));
    items.sort_by(|a, b| natural_cmp(&a.label, &b.label));
    items
}
