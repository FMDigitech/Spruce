//! Operations of the root helper. JSON shapes are camelCase so the Swift XPC shell can pass
//! `Data` straight through unchanged. Every path is re-validated here; the client is never
//! trusted to have checked.

use crate::maintenance::run_process;
use crate::safety::is_allowed_for_helper;
use crate::util::{self, move_path};
use serde::{Deserialize, Serialize};
use std::fs;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};

const STAGING_ROOT: &str = "/Library/Application Support/fmdigitech.Spruce/PrivilegedTrash";

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MoveItem {
    original_path: String,
    size: i64,
}

#[derive(Deserialize)]
struct MoveRequest {
    items: Vec<MoveItem>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct MovedItem {
    original_path: String,
    staged_path: String,
    size: i64,
}

#[derive(Serialize)]
struct MoveResponse {
    moved: Vec<MovedItem>,
    skipped: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RestoreItem {
    original_path: String,
    staged_path: String,
}

#[derive(Deserialize)]
struct RestoreRequest {
    items: Vec<RestoreItem>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct RestoreResponse {
    failed_original_paths: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DeleteRequest {
    staged_paths: Vec<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct DeleteResponse {
    failed_staged_paths: Vec<String>,
}

#[derive(Deserialize)]
struct MaintenanceRequest {
    action: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct MaintenanceResponse {
    succeeded: bool,
    error_message: Option<String>,
}

fn in_staging(path: &Path, root: &Path) -> bool {
    path.starts_with(root) && path != root
}

fn encode<T: Serialize>(v: &T) -> Vec<u8> {
    serde_json::to_vec(v).unwrap_or_default()
}

pub fn move_to_privileged_trash(request: &[u8]) -> Vec<u8> {
    move_to_staging(request, Path::new(STAGING_ROOT), &is_allowed_for_helper)
}

pub fn restore(request: &[u8]) -> Vec<u8> {
    restore_from(request, Path::new(STAGING_ROOT), &is_allowed_for_helper)
}

pub fn delete_permanently(request: &[u8]) -> Vec<u8> {
    delete_from(request, Path::new(STAGING_ROOT), &is_allowed_for_helper)
}

fn move_to_staging(request: &[u8], root: &Path, allowed: &dyn Fn(&Path) -> bool) -> Vec<u8> {
    let Ok(req) = serde_json::from_slice::<MoveRequest>(request) else {
        return encode(&MoveResponse { moved: vec![], skipped: vec![] });
    };
    let mut resp = MoveResponse { moved: vec![], skipped: vec![] };
    for item in req.items {
        let src = PathBuf::from(&item.original_path);
        if !allowed(&src) || fs::symlink_metadata(&src).is_err() {
            resp.skipped.push(item.original_path);
            continue;
        }
        let batch = root.join(util::uuid_v4());
        let dst = batch.join(src.file_name().unwrap_or_default());
        let ok = fs::create_dir_all(root).is_ok()
            && fs::DirBuilder::new().mode(0o700).create(&batch).is_ok()
            && move_path(&src, &dst).is_ok();
        if ok {
            resp.moved.push(MovedItem { original_path: item.original_path, staged_path: util::s(&dst), size: item.size });
        } else {
            resp.skipped.push(item.original_path);
        }
    }
    encode(&resp)
}

fn restore_from(request: &[u8], root: &Path, allowed: &dyn Fn(&Path) -> bool) -> Vec<u8> {
    let Ok(req) = serde_json::from_slice::<RestoreRequest>(request) else {
        return encode(&RestoreResponse { failed_original_paths: vec![] });
    };
    let mut failed = Vec::new();
    for item in req.items {
        let staged = PathBuf::from(&item.staged_path);
        let mut dest = PathBuf::from(&item.original_path);
        // Staged paths only ever come from `move_to_staging`, so anything outside the
        // staging root is a forged request.
        if !in_staging(&staged, root) || !allowed(&staged) || !allowed(&dest) || fs::symlink_metadata(&staged).is_err() {
            failed.push(item.original_path);
            continue;
        }
        if fs::symlink_metadata(&dest).is_ok() {
            dest = crate::removal::restored_destination(&dest);
        }
        let ok = dest.parent().map(|p| fs::create_dir_all(p).is_ok()).unwrap_or(false) && move_path(&staged, &dest).is_ok();
        if ok {
            if let Some(parent) = staged.parent() {
                let _ = fs::remove_dir(parent); // only if empty
            }
        } else {
            failed.push(item.original_path);
        }
    }
    encode(&RestoreResponse { failed_original_paths: failed })
}

fn delete_from(request: &[u8], root: &Path, allowed: &dyn Fn(&Path) -> bool) -> Vec<u8> {
    let Ok(req) = serde_json::from_slice::<DeleteRequest>(request) else {
        return encode(&DeleteResponse { failed_staged_paths: vec![] });
    };
    let mut failed = Vec::new();
    for p in req.staged_paths {
        let staged = PathBuf::from(&p);
        if !in_staging(&staged, root) || !allowed(&staged) {
            failed.push(p);
            continue;
        }
        if fs::symlink_metadata(&staged).is_ok() && util::remove_any(&staged).is_err() {
            failed.push(p);
            continue;
        }
        if let Some(parent) = staged.parent() {
            let _ = fs::remove_dir(parent); // only if empty
        }
    }
    encode(&DeleteResponse { failed_staged_paths: failed })
}

pub fn run_maintenance(request: &[u8]) -> Vec<u8> {
    let Ok(req) = serde_json::from_slice::<MaintenanceRequest>(request) else {
        return encode(&MaintenanceResponse { succeeded: false, error_message: Some("Invalid maintenance request.".into()) });
    };
    let outcome = match req.action.as_str() {
        "rebuildSpotlight" => run_process("/usr/bin/mdutil", &["-E", "/"]),
        "flushDNSCache" => {
            let first = run_process("/usr/bin/dscacheutil", &["-flushcache"]);
            if first.ok { run_process("/usr/bin/killall", &["-HUP", "mDNSResponder"]) } else { first }
        }
        // Time Machine keeps local snapshots on the startup disk; asking for "all of it, urgently"
        // lets macOS delete every snapshot it is allowed to.
        "thinLocalSnapshots" => run_process("/usr/bin/tmutil", &["thinlocalsnapshots", "/", "9999999999999", "4"]),
        _ => return encode(&MaintenanceResponse { succeeded: false, error_message: Some("Invalid maintenance request.".into()) }),
    };
    encode(&MaintenanceResponse { succeeded: outcome.ok, error_message: outcome.error })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn json<T: Serialize>(v: &T) -> Vec<u8> {
        serde_json::to_vec(v).unwrap()
    }

    #[test]
    fn stage_restore_delete_roundtrip_and_forged_paths_rejected() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("staging");
        let victim = tmp.path().join("Application Support/SomeApp");
        fs::create_dir_all(&victim).unwrap();
        fs::write(victim.join("data"), b"x").unwrap();
        let allow_all = |_: &Path| true;

        let req = serde_json::json!({"items":[{"originalPath": util::s(&victim), "size": 1}]});
        let resp: serde_json::Value = serde_json::from_slice(&move_to_staging(&json(&req), &root, &allow_all)).unwrap();
        let staged = resp["moved"][0]["stagedPath"].as_str().unwrap().to_string();
        assert!(!victim.exists() && Path::new(&staged).exists());

        let rreq = serde_json::json!({"items":[{"originalPath": util::s(&victim), "stagedPath": staged}]});
        let r: serde_json::Value = serde_json::from_slice(&restore_from(&json(&rreq), &root, &allow_all)).unwrap();
        assert!(r["failedOriginalPaths"].as_array().unwrap().is_empty());
        assert!(victim.join("data").exists());

        // A forged "staged" path outside the staging root must never be deleted.
        let dreq = serde_json::json!({"stagedPaths":[util::s(&victim)]});
        let d: serde_json::Value = serde_json::from_slice(&delete_from(&json(&dreq), &root, &allow_all)).unwrap();
        assert_eq!(d["failedStagedPaths"].as_array().unwrap().len(), 1);
        assert!(victim.join("data").exists());
    }

    #[test]
    fn disallowed_sources_are_skipped_and_bad_json_is_harmless() {
        let tmp = tempfile::tempdir().unwrap();
        let f = tmp.path().join("f");
        fs::write(&f, b"x").unwrap();
        let req = serde_json::json!({"items":[{"originalPath": util::s(&f), "size": 1}]});
        let resp: serde_json::Value = serde_json::from_slice(&move_to_staging(&json(&req), &tmp.path().join("s"), &|_| false)).unwrap();
        assert_eq!(resp["skipped"].as_array().unwrap().len(), 1);
        assert!(f.exists());
        assert!(move_to_privileged_trash(b"garbage").starts_with(b"{"));
        let m: serde_json::Value = serde_json::from_slice(&run_maintenance(br#"{"action":"rm -rf"}"#)).unwrap();
        assert_eq!(m["succeeded"], false);
    }
}
