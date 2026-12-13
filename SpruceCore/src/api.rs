//! One dispatcher for the whole engine: `method` + JSON arguments in, JSON value out. Swift
//! keeps typed wrappers; this keeps the C ABI to a handful of functions.

use crate::*;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;

fn args<T: DeserializeOwned>(v: &Value) -> Result<T, String> {
    serde_json::from_value(v.clone()).map_err(|e| format!("invalid arguments: {e}"))
}

fn out<T: Serialize>(v: T) -> Result<Value, String> {
    serde_json::to_value(v).map_err(|e| e.to_string())
}

#[derive(Deserialize)]
struct PathArg {
    path: String,
}

#[derive(Deserialize)]
struct MoveArgs {
    items: Vec<removal::TrashItem>,
    trash_dir: Option<String>,
}

#[derive(Deserialize)]
struct TrashDirArg {
    trash_dir: Option<String>,
}

#[derive(Deserialize)]
struct DupArgs {
    roots: Option<Vec<String>>,
    max_groups: Option<usize>,
}

#[derive(Deserialize)]
struct BrewArgs {
    brew_path: Option<String>,
}

#[derive(Deserialize)]
struct BrewUninstall {
    kind: String,
    name: String,
    #[serde(default)]
    zap: bool,
    brew_path: Option<String>,
}

#[derive(Deserialize)]
struct UpgradeArg {
    token: String,
}

#[derive(Deserialize)]
struct BrewParse {
    json: String,
    brew_path: String,
}

#[derive(Deserialize)]
struct MatchArgs {
    filename: String,
    normalized_file: String,
    bundle_id: String,
    normalized_name: String,
    normalized_executable: String,
    developer_name: String,
}

#[derive(Deserialize)]
struct ShredArgs {
    paths: Vec<String>,
    passes: u32,
}

#[derive(Deserialize)]
struct ActionArg {
    action: String,
}

#[derive(Deserialize)]
struct PolicyArgs {
    pid: i32,
    name: String,
    current_pid: i32,
}

#[derive(Deserialize)]
struct SignalArgs {
    pid: i32,
    signal: monitor::SignalKind,
}

#[derive(Deserialize)]
struct TrashDiffArgs {
    previous: Vec<String>,
    current: Vec<String>,
    #[serde(default)]
    ignoring: Vec<String>,
}

#[derive(Deserialize)]
struct PathSize {
    path: String,
    size: i64,
}

#[derive(Deserialize)]
struct UniqueBytesArgs {
    candidates: Vec<PathSize>,
}

/// Default ceiling on duplicate groups returned to the UI (largest reclaimable first).
const DEFAULT_MAX_GROUPS: usize = 5_000;

pub fn call(method: &str, a: &Value, cancel: &AtomicBool) -> Result<Value, String> {
    crate::pool::init();
    match method {
        "engine.version" => out(env!("CARGO_PKG_VERSION")),
        "fs.recursive_size" => out(scan::dir_size(Path::new(&args::<PathArg>(a)?.path), cancel)),

        "catalog.load_applications" => out(catalog::load_applications()),
        "catalog.make_application" => out(catalog::make_application(Path::new(&args::<PathArg>(a)?.path))),

        "leftovers.analyze" => out(leftovers::analyze(&args(a)?, cancel)),
        "leftovers.match_score" => {
            let m: MatchArgs = args(a)?;
            let (score, reason) = leftovers::match_score(&m.filename, &m.normalized_file, &m.bundle_id, &m.normalized_name, &m.normalized_executable, &m.developer_name);
            out(json!({"score": score, "reason": reason}))
        }

        "removal.move_to_trash" => {
            let m: MoveArgs = args(a)?;
            out(removal::move_to_trash(&m.items, m.trash_dir.as_deref().map(Path::new), &safety::Denylist::new()))
        }
        "removal.empty_trash" => out(removal::empty_trash(args::<TrashDirArg>(a)?.trash_dir.as_deref().map(Path::new))),
        "removal.delete_permanently" => {
            #[derive(Deserialize)]
            struct D { trash_paths: Vec<String> }
            out(removal::delete_permanently(&args::<D>(a)?.trash_paths))
        }
        "removal.restore" => {
            #[derive(Deserialize)]
            struct R { items: Vec<removal::RestoreItem> }
            out(removal::restore(&args::<R>(a)?.items))
        }

        "junk.scan" => out(junk::scan(args::<junk::ScanOptions>(a)?, cancel)),
        "slimming.scan" => {
            let mut scan = slimming::scan(&args(a)?, cancel);
            let excluded = exclusions::Exclusions::load(&util::home());
            scan.apps.retain(|app| !excluded.is_excluded(&app.path));
            out(scan)
        }
        "slimming.apply" => out(slimming::apply(&args(a)?, &safety::Denylist::new(), cancel)),
        "privacy.scan" => out(privacy::scan(cancel)),
        "optimization.scan_login_items" => out(optimization::scan_login_items(cancel)),
        "space_lens.scan" => out(space::space_lens(cancel)),
        "space_lens.children" => out(space::children(Path::new(&args::<PathArg>(a)?.path), cancel)),
        "space.unique_bytes" => {
            let c: Vec<(String, i64)> = args::<UniqueBytesArgs>(a)?.candidates.into_iter().map(|c| (c.path, c.size)).collect();
            out(space::unique_bytes(&c))
        }
        "duplicates.scan" => {
            let d: DupArgs = args(a)?;
            let home = util::home();
            let roots: Vec<PathBuf> = match d.roots {
                Some(r) => r.into_iter().map(PathBuf::from).collect(),
                None => dupes::DEFAULT_FOLDERS.iter().map(|f| home.join(f)).collect(),
            };
            let excluded = exclusions::Exclusions::load(&home);
            let mut groups = dupes::find_duplicates_excluding(&roots, &excluded, cancel);
            let total_groups = groups.len();
            let total_files: usize = groups.iter().map(|g| g.files.len()).sum();
            let max = d.max_groups.unwrap_or(DEFAULT_MAX_GROUPS);
            groups.truncate(max);
            out(json!({"groups": groups, "total_groups": total_groups, "total_files": total_files, "truncated": total_groups > max}))
        }

        "duplicates.remove" => {
            #[derive(Deserialize)]
            struct R { groups: Vec<dupes::RemoveGroup>, trash_dir: Option<String> }
            let r: R = args(a)?;
            out(dupes::remove(&r.groups, r.trash_dir.as_deref().map(Path::new), &safety::Denylist::new()))
        }

        "exclusions.list" => out(exclusions::list(&util::home())),
        "exclusions.add" => out(exclusions::add(&util::home(), &args::<PathArg>(a)?.path)?),
        "exclusions.remove" => out(exclusions::remove(&util::home(), &args::<PathArg>(a)?.path)?),

        "homebrew.locate" => out(homebrew::locate_brew().map(|p| util::s(&p))),
        "homebrew.load_packages" => out(homebrew::load_packages(args::<BrewArgs>(a)?.brew_path.as_deref().map(Path::new), cancel)),
        "homebrew.parse" => {
            let p: BrewParse = args(a)?;
            out(homebrew::parse(p.json.as_bytes(), Path::new(&p.brew_path), cancel))
        }
        "homebrew.uninstall" => {
            let u: BrewUninstall = args(a)?;
            out(homebrew::uninstall(&u.kind, &u.name, u.zap, u.brew_path.as_deref().map(Path::new)))
        }

        "updates.scan" => out(updates::scan(cancel)?),
        "updates.upgrade" => out(updates::upgrade(&args::<UpgradeArg>(a)?.token, cancel)?),

        "shredder.shred" => {
            let s: ShredArgs = args(a)?;
            out(shredder::shred(&s.paths, s.passes))
        }
        "shredder.is_safe_candidate" => out(shredder::safe_canonical_candidate(Path::new(&args::<PathArg>(a)?.path), &safety::Denylist::new()).is_some()),
        "maintenance.run" => out(maintenance::run_user_action(&args::<ActionArg>(a)?.action)),

        "monitor.system" => out(monitor::system_stats()),
        "monitor.processes" => out(monitor::process_samples()),
        "process.protection_reason" => {
            let p: PolicyArgs = args(a)?;
            out(monitor::protection_reason(p.pid, &p.name, p.current_pid))
        }
        "process.signal" => {
            let s: SignalArgs = args(a)?;
            out(monitor::signal(s.pid, s.signal))
        }
        "memory.reclaim_candidates" => out(monitor::reclaim_candidates(&args(a)?)),
        "trash.new_application_entries" => {
            let t: TrashDiffArgs = args(a)?;
            out(trash_watch::new_application_entries(&t.previous, &t.current, &t.ignoring))
        }

        "safety.is_blocked" => out(safety::is_blocked(Path::new(&args::<PathArg>(a)?.path))),
        "safety.is_allowed_for_helper" => out(safety::is_allowed_for_helper(Path::new(&args::<PathArg>(a)?.path))),

        m if m.starts_with("helper.") => Err("privileged methods are not available through this entry point".into()),
        other => Err(format!("unknown method: {other}")),
    }
}

/// Root-helper entry point. Deliberately separate from `call` so the app-side surface can
/// never reach privileged operations (and the helper never exposes scanners).
pub fn helper_call(method: &str, request: &[u8]) -> Option<Vec<u8>> {
    Some(match method {
        "helper.move" => helper::move_to_privileged_trash(request),
        "helper.restore" => helper::restore(request),
        "helper.delete" => helper::delete_permanently(request),
        "helper.maintenance" => helper::run_maintenance(request),
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn c(method: &str, a: Value) -> Result<Value, String> {
        call(method, &a, &AtomicBool::new(false))
    }

    #[test]
    fn dispatches_and_reports_errors() {
        assert_eq!(c("engine.version", json!({})).unwrap(), json!(env!("CARGO_PKG_VERSION")));
        assert!(c("nope", json!({})).is_err());
        assert!(c("junk.scan", json!({"deep_scan": "nope"})).unwrap_err().contains("invalid arguments"));
        assert!(c("helper.move", json!({})).is_err(), "privileged methods must not be reachable");
        assert_eq!(c("safety.is_blocked", json!({"path": "/System/Library"})).unwrap(), json!(true));
        let m = c("leftovers.match_score", json!({"filename":"slack","normalized_file":"slack","bundle_id":"unknown","normalized_name":"slack","normalized_executable":"slack","developer_name":"Slack"})).unwrap();
        assert_eq!(m["score"], 60);
    }

    #[test]
    fn duplicates_scan_truncates_and_reports_totals() {
        let d = tempfile::tempdir().unwrap();
        for i in 0..6u8 {
            std::fs::write(d.path().join(format!("a{i}")), vec![i; 10_000]).unwrap();
            std::fs::write(d.path().join(format!("b{i}")), vec![i; 10_000]).unwrap();
        }
        let r = c("duplicates.scan", json!({"roots": [util::s(d.path())], "max_groups": 2})).unwrap();
        assert_eq!(r["groups"].as_array().unwrap().len(), 2);
        assert_eq!(r["total_groups"], 6);
        assert_eq!(r["truncated"], true);
    }

    #[test]
    fn helper_entry_point_only_knows_helper_methods() {
        assert!(helper_call("junk.scan", b"{}").is_none());
        assert!(helper_call("helper.maintenance", br#"{"action":"nope"}"#).is_some());
    }
}
