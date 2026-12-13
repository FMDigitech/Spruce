//! Leftover discovery for an application (`LeftoverAnalyzer`): scores Library entries by how
//! reliably they belong to the app.

use crate::catalog::{self, ApplicationItem};
use crate::safety::{self, Denylist};
use crate::scan;
use crate::util::{self, normalize};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum FileCategory {
    #[serde(rename = "Application")]
    Application,
    #[serde(rename = "App data")]
    AppData,
    #[serde(rename = "Preferences")]
    Preferences,
    #[serde(rename = "Caches")]
    Caches,
    #[serde(rename = "Logs")]
    Logs,
    #[serde(rename = "Saved state")]
    SavedState,
    #[serde(rename = "Background items")]
    BackgroundItems,
    #[serde(rename = "Files to review")]
    FilesToReview,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Confidence {
    High,
    Medium,
    Low,
}

#[derive(Debug, Clone, Serialize)]
pub struct RelatedFile {
    pub path: String,
    pub category: FileCategory,
    pub size: i64,
    pub confidence: Confidence,
    pub score: i32,
    pub reason: String,
    pub is_protected: bool,
    pub is_selected: bool,
}

#[derive(Debug, Serialize)]
pub struct AnalysisResult {
    pub files: Vec<RelatedFile>,
    pub inaccessible_locations: Vec<String>,
}

#[derive(Debug, Deserialize)]
pub struct AnalyzeRequest {
    pub application: ApplicationItem,
    pub deep_scan: bool,
    #[serde(default)]
    pub other_application_names: Vec<String>,
    #[serde(default)]
    pub application_already_trashed: bool,
}

/// Too generic to justify auto-selecting a file on their own.
const GENERIC_TERMS: &[&str] = &[
    "code", "mail", "drive", "music", "office", "helper", "app", "data", "player", "update",
    "service", "agent", "launcher", "assistant",
];

/// Shared-umbrella vendor folders holding data for several products of one publisher.
const SHARED_VENDORS: &[(&str, &str)] = &[
    ("adobe", "Adobe"), ("microsoft", "Microsoft"), ("jetbrains", "JetBrains"),
    ("affinity", "Affinity"), ("google", "Google"), ("native instruments", "Native Instruments"),
];

fn generic(s: &str) -> bool {
    GENERIC_TERMS.contains(&s)
}

/// Name-similarity ladder. Returns `(score, reason)`.
pub fn match_score(
    filename: &str,
    normalized_file: &str,
    bundle_id: &str,
    normalized_name: &str,
    normalized_executable: &str,
    developer_name: &str,
) -> (i32, String) {
    let base = filename.replace(".plist", "");
    // A bundle identifier prefix is not ownership proof; only an exact filename counts.
    if !bundle_id.starts_with("unknown") && base == bundle_id {
        return (100, format!("Exact bundle identifier match: {bundle_id}"));
    }
    if !normalized_name.is_empty() && normalized_file == normalized_name && !generic(normalized_name) {
        return (60, "The file uses the exact application name in a relevant Library folder.".into());
    }
    if normalized_executable.chars().count() >= 5 && normalized_file == normalized_executable && !generic(normalized_executable) {
        return (45, "The file matches the application's executable name.".into());
    }
    let nd = normalize(developer_name);
    if nd.chars().count() >= 4
        && normalized_name.chars().count() >= 3
        && normalized_file.contains(&nd)
        && normalized_file.contains(normalized_name)
    {
        return (30, "The file name combines the developer name and the application name.".into());
    }
    let n = normalized_name.chars().count();
    if n >= 4 {
        let prefix: String = normalized_name.chars().take(4.max(n / 2)).collect();
        if normalized_file.contains(&prefix) && !generic(&prefix) {
            return (20, "This may be related by name, but the match is not unique.".into());
        }
    }
    (0, "No reliable match.".into())
}

struct Location {
    path: PathBuf,
    category: FileCategory,
}

fn loc(base: &Path, rel: &str, category: FileCategory) -> Location {
    Location { path: base.join(rel), category }
}

pub fn analyze(req: &AnalyzeRequest, cancel: &AtomicBool) -> AnalysisResult {
    analyze_in(req, &util::home(), cancel)
}

pub fn analyze_in(req: &AnalyzeRequest, home: &Path, cancel: &AtomicBool) -> AnalysisResult {
    use std::sync::atomic::Ordering;
    let app = &req.application;
    let app_path = Path::new(&app.path);
    let lib = home.join("Library");
    let mut locations = vec![
        loc(&lib, "Application Support", FileCategory::AppData),
        loc(&lib, "Caches", FileCategory::Caches),
        loc(&lib, "Preferences", FileCategory::Preferences),
        loc(&lib, "Logs", FileCategory::Logs),
        loc(&lib, "Saved Application State", FileCategory::SavedState),
        loc(&lib, "Containers", FileCategory::AppData),
        loc(&lib, "Group Containers", FileCategory::FilesToReview),
        loc(&lib, "WebKit", FileCategory::AppData),
        loc(&lib, "HTTPStorages", FileCategory::Caches),
        loc(&lib, "LaunchAgents", FileCategory::BackgroundItems),
        loc(&lib, "Cookies", FileCategory::Caches),
        loc(&lib, "Services", FileCategory::BackgroundItems),
        loc(&lib, "Autosave Information", FileCategory::SavedState),
    ];
    if req.deep_scan {
        let sys = Path::new("/Library");
        locations.extend([
            loc(sys, "Application Support", FileCategory::AppData),
            loc(sys, "Caches", FileCategory::Caches),
            loc(sys, "Preferences", FileCategory::Preferences),
            loc(sys, "Logs", FileCategory::Logs),
            loc(sys, "LaunchAgents", FileCategory::BackgroundItems),
            loc(sys, "LaunchDaemons", FileCategory::BackgroundItems),
            loc(sys, "PrivilegedHelperTools", FileCategory::BackgroundItems),
        ]);
    }

    let deny = Denylist::with_home(home);
    let mut files: Vec<RelatedFile> = Vec::new();
    if !req.application_already_trashed {
        files.push(RelatedFile {
            path: app.path.clone(),
            category: FileCategory::Application,
            size: scan::dir_size(app_path, cancel) as i64,
            confidence: Confidence::High,
            score: 100,
            reason: "This is the selected application bundle.".into(),
            is_protected: app.is_system_application,
            is_selected: !app.is_system_application,
        });
    }
    let mut inaccessible = Vec::new();
    let mut seen: HashSet<String> = HashSet::from([safety::standardize(&app.path)]);

    let bundle_id = app.bundle_identifier.to_lowercase();
    let normalized_name = normalize(&app.name);
    let normalized_exec = normalize(&catalog::executable_name(app_path));
    let normalized_dev = normalize(&app.developer);
    let other_names: HashSet<String> =
        req.other_application_names.iter().map(|n| normalize(n)).filter(|n| *n != normalized_name).collect();
    let groups: HashSet<&str> = app.app_group_identifiers.iter().map(String::as_str).collect();

    for location in &locations {
        if cancel.load(Ordering::Relaxed) {
            break;
        }
        // A folder that doesn't exist isn't an access problem; one that exists but can't be
        // read (permissions / Full Disk Access) is.
        if !location.path.exists() {
            continue;
        }
        let Ok(rd) = fs::read_dir(&location.path) else {
            inaccessible.push(util::s(&location.path));
            continue;
        };
        let is_group_containers = location.path.file_name().map(|n| n == "Group Containers").unwrap_or(false);

        for entry in rd.flatten() {
            if entry.file_name().as_encoded_bytes().first() == Some(&b'.') {
                continue;
            }
            let child = entry.path();
            let std_path = safety::standardize(&util::s(&child));
            if !seen.insert(std_path) || deny.is_blocked(&child) {
                continue;
            }
            let protected = !util::is_writable(&child);
            let stem = child.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
            let bare_name = stem.to_lowercase();

            if let Some((_, vendor)) = SHARED_VENDORS.iter().find(|(k, _)| *k == bare_name)
                && !normalized_dev.is_empty() && normalized_dev.contains(&normalize(vendor)) {
                    files.push(RelatedFile {
                        path: util::s(&child),
                        category: FileCategory::FilesToReview,
                        size: scan::dir_size(&child, cancel) as i64,
                        confidence: Confidence::Low,
                        score: 15,
                        reason: format!("This folder may contain data used by other {vendor} applications."),
                        is_protected: protected,
                        is_selected: false,
                    });
                    continue;
                }

            let filename = child.file_name().map(|n| n.to_string_lossy().to_lowercase()).unwrap_or_default();
            let normalized_file = normalize(&bare_name);
            let mut m = match_score(&filename, &normalized_file, &bundle_id, &normalized_name, &normalized_exec, &app.developer);

            if is_group_containers && groups.contains(stem.as_str()) {
                m = (m.0.max(70), "Exact match with an app group declared by this app.".into());
            }
            if m.0 == 60 && other_names.contains(&normalized_name) {
                m = (35, "This name is shared with another installed application, so it wasn't selected automatically.".into());
            }
            if m.0 <= 0 {
                continue;
            }
            let confidence = if m.0 >= 80 { Confidence::High } else if m.0 >= 50 { Confidence::Medium } else { Confidence::Low };
            files.push(RelatedFile {
                path: util::s(&child),
                category: if confidence == Confidence::Low { FileCategory::FilesToReview } else { location.category },
                size: scan::dir_size(&child, cancel) as i64,
                confidence,
                score: m.0,
                reason: m.1,
                is_protected: protected,
                is_selected: !protected && confidence != Confidence::Low,
            });
        }
    }

    files.sort_by(|a, b| a.category.cmp(&b.category).then(b.score.cmp(&a.score)));
    AnalysisResult { files, inaccessible_locations: inaccessible }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn score(file: &str, bundle: &str, name: &str, exec: &str, dev: &str) -> i32 {
        match_score(file, &normalize(file), bundle, &normalize(name), &normalize(exec), dev).0
    }

    #[test]
    fn exact_bundle_identifier_wins() {
        assert_eq!(score("com.tinyspeck.slackmacgap.plist", "com.tinyspeck.slackmacgap", "slack", "slack", "Slack Technologies"), 100);
    }

    #[test]
    fn bundle_prefix_does_not_claim_sibling_data() {
        assert!(score("com.google.chrome.canary.plist", "com.google.chrome", "Google Chrome", "Google Chrome", "Google") < 50);
    }

    #[test]
    fn name_executable_and_generic_rules() {
        assert_eq!(score("slack", "unknown", "slack", "slack", "Slack Technologies"), 60);
        assert_eq!(score("slackhelper", "unknown", "slack", "slackhelper", "Slack Technologies"), 45);
        assert!(score("office", "unknown", "Microsoft Office", "office", "Microsoft") < 45);
    }

    #[test]
    fn analyzes_fixture_library() {
        let home = tempfile::tempdir().unwrap();
        let lib = home.path().join("Library");
        for d in ["Application Support/Foo", "Caches/com.example.foo", "Preferences", "Application Support/Unrelated"] {
            fs::create_dir_all(lib.join(d)).unwrap();
        }
        fs::write(lib.join("Application Support/Foo/data"), vec![1u8; 10_000]).unwrap();
        fs::write(lib.join("Caches/com.example.foo/c"), vec![1u8; 5_000]).unwrap();
        fs::write(lib.join("Preferences/com.example.foo.plist"), b"x").unwrap();
        fs::write(lib.join("Application Support/Unrelated/z"), b"x").unwrap();

        let app_dir = home.path().join("Foo.app");
        fs::create_dir_all(&app_dir).unwrap();
        let req = AnalyzeRequest {
            application: ApplicationItem {
                path: util::s(&app_dir), name: "Foo".into(), version: "1".into(),
                bundle_identifier: "com.example.foo".into(), developer: "Example".into(), size: 0,
                last_used: None, is_system_application: false, team_identifier: None,
                app_group_identifiers: vec![], has_receipt: false,
            },
            deep_scan: false,
            other_application_names: vec![],
            application_already_trashed: false,
        };
        let res = analyze_in(&req, home.path(), &AtomicBool::new(false));
        let paths: Vec<&str> = res.files.iter().map(|f| f.path.as_str()).collect();
        assert!(paths.iter().any(|p| p.ends_with("Application Support/Foo")), "{paths:?}");
        assert!(paths.iter().any(|p| p.ends_with("Preferences/com.example.foo.plist")));
        assert!(!paths.iter().any(|p| p.ends_with("Unrelated")));
        assert_eq!(res.files[0].category, FileCategory::Application);
        let prefs = res.files.iter().find(|f| f.path.ends_with(".plist")).unwrap();
        assert_eq!(prefs.score, 100);
        assert!(prefs.is_selected);
    }
}
