//! Installed-application discovery (`ApplicationCatalog`).

use crate::scan;
use crate::util::{self, natural_cmp};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::AtomicBool;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ApplicationItem {
    pub path: String,
    pub name: String,
    pub version: String,
    pub bundle_identifier: String,
    pub developer: String,
    pub size: i64,
    /// Seconds since the Unix epoch.
    pub last_used: Option<f64>,
    pub is_system_application: bool,
    pub team_identifier: Option<String>,
    pub app_group_identifiers: Vec<String>,
    pub has_receipt: bool,
}

fn is_app(p: &Path) -> bool {
    p.extension().map(|e| e.eq_ignore_ascii_case("app")).unwrap_or(false)
}

pub fn info_plist(app: &Path) -> Option<plist::Dictionary> {
    plist::Value::from_file(app.join("Contents/Info.plist")).ok()?.into_dictionary()
}

fn str_key(d: &plist::Dictionary, k: &str) -> Option<String> {
    d.get(k).and_then(|v| v.as_string()).map(str::to_string)
}

pub fn executable_name(app: &Path) -> String {
    info_plist(app)
        .and_then(|d| str_key(&d, "CFBundleExecutable"))
        .map(|e| Path::new(&e).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default())
        .unwrap_or_default()
}

pub fn load_applications() -> Vec<ApplicationItem> {
    let home = util::home();
    let locations = [PathBuf::from("/Applications"), home.join("Applications"), PathBuf::from("/System/Applications")];
    let mut seen: HashSet<String> = HashSet::new();
    let mut paths: Vec<PathBuf> = Vec::new();
    for loc in &locations {
        let Ok(rd) = fs::read_dir(loc) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            let hidden = e.file_name().as_encoded_bytes().first() == Some(&b'.');
            if !hidden && is_app(&p) && seen.insert(crate::safety::standardize(&util::s(&p))) {
                paths.push(p);
            }
        }
    }

    let mut found: Vec<ApplicationItem> = paths.par_iter().filter_map(|p| make_application(p)).collect();
    found.sort_by(|a, b| match (a.last_used, b.last_used) {
        (Some(l), Some(r)) => r.partial_cmp(&l).unwrap_or(std::cmp::Ordering::Equal),
        (Some(_), None) => std::cmp::Ordering::Less,
        (None, Some(_)) => std::cmp::Ordering::Greater,
        (None, None) => natural_cmp(&a.name, &b.name),
    });
    found
}

pub fn make_application(path: &Path) -> Option<ApplicationItem> {
    if !is_app(path) {
        return None;
    }
    let md = fs::metadata(path).ok()?;
    if !md.is_dir() {
        return None;
    }
    let info = info_plist(path).unwrap_or_default();
    let name = str_key(&info, "CFBundleDisplayName")
        .or_else(|| str_key(&info, "CFBundleName"))
        .unwrap_or_else(|| path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
    let version = str_key(&info, "CFBundleShortVersionString")
        .or_else(|| str_key(&info, "CFBundleVersion"))
        .unwrap_or_else(|| "—".to_string());
    let identifier = str_key(&info, "CFBundleIdentifier").unwrap_or_else(|| "Unknown bundle identifier".to_string());
    let developer = developer_name(&info, &identifier);
    let (team, groups) = code_signing_info(path);
    let size = scan::dir_size(path, &AtomicBool::new(false)) as i64;
    let last_used = if md.atime() > 0 { Some(md.atime() as f64) } else { Some(md.mtime() as f64) };

    Some(ApplicationItem {
        path: util::s(path),
        name,
        version,
        has_receipt: has_receipt(&identifier),
        bundle_identifier: identifier,
        developer,
        size,
        last_used,
        is_system_application: path.starts_with("/System/"),
        team_identifier: team,
        app_group_identifiers: groups,
    })
}

/// Team Identifier and App Group entitlements via `codesign` (always present on macOS).
fn code_signing_info(app: &Path) -> (Option<String>, Vec<String>) {
    let Ok(out) = Command::new("/usr/bin/codesign")
        .args(["-d", "--entitlements", "-", "--xml"])
        .arg(app)
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output()
    else {
        return (None, Vec::new());
    };
    let Ok(plist::Value::Dictionary(d)) = plist::Value::from_reader(std::io::Cursor::new(out.stdout)) else {
        return (None, Vec::new());
    };
    let team = str_key(&d, "com.apple.developer.team-identifier");
    let mut groups: Vec<String> = d
        .get("com.apple.security.application-groups")
        .and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_string().map(str::to_string)).collect())
        .unwrap_or_default();
    groups.sort();
    groups.dedup();
    (team, groups)
}

fn has_receipt(bundle_id: &str) -> bool {
    !bundle_id.to_lowercase().starts_with("unknown")
        && Path::new(&format!("/private/var/db/receipts/{bundle_id}.plist")).exists()
}

fn capitalized(s: &str) -> String {
    s.split(' ')
        .map(|w| {
            let mut c = w.chars();
            match c.next() {
                Some(f) => f.to_uppercase().collect::<String>() + &c.as_str().to_lowercase(),
                None => String::new(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn developer_name(info: &plist::Dictionary, bundle_id: &str) -> String {
    if let Some(copyright) = str_key(info, "NSHumanReadableCopyright")
        && !copyright.trim().is_empty() {
            let cleaned = copyright.replace("Copyright", "").replace('©', "");
            if let Some(first) = cleaned.trim().split('.').find(|p| !p.is_empty()) {
                return first.to_string();
            }
        }
    let comps: Vec<&str> = bundle_id.split('.').filter(|c| !c.is_empty()).collect();
    if comps.len() > 1 {
        return capitalized(&comps[1].replace('-', " "));
    }
    "Unknown developer".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn developer_from_bundle_id_when_no_copyright() {
        let d = plist::Dictionary::new();
        assert_eq!(developer_name(&d, "com.native-instruments.kontakt"), "Native Instruments");
        assert_eq!(developer_name(&d, "single"), "Unknown developer");
    }

    #[test]
    fn developer_from_copyright() {
        let mut d = plist::Dictionary::new();
        d.insert("NSHumanReadableCopyright".into(), "Copyright © 2024 Acme Inc. All rights reserved.".into());
        assert_eq!(developer_name(&d, "com.acme.app"), "2024 Acme Inc");
    }

    #[test]
    fn loads_real_system_applications() {
        let apps = load_applications();
        assert!(apps.iter().any(|a| a.bundle_identifier == "com.apple.Safari" || a.bundle_identifier == "com.apple.finder"), "{}", apps.len());
        assert!(apps.iter().all(|a| a.size >= 0));
    }
}
