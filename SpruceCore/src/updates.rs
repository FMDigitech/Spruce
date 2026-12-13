//! App Updates: lists outdated Homebrew casks and upgrades ONE cask per explicit request.
//!
//! Safety model: brew is only ever run with fixed arguments and without a shell. The only
//! value that reaches an argument list is a cask token, and a token must (1) match
//! `[A-Za-z0-9@._+-]`, never start with `-` or `.`, and (2) appear in the list produced by the
//! most recent scan, so the UI can't hand the engine an arbitrary argument. Children get no
//! stdin and no controlling terminal, so nothing can sit waiting on a prompt, and they are
//! killed (whole process group) when the job is cancelled or times out.

use crate::homebrew;
use crate::util;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;
use std::io::Read;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const SCAN_TIMEOUT: Duration = Duration::from_secs(300);
const UPGRADE_TIMEOUT: Duration = Duration::from_secs(30 * 60);
/// Only the end of brew's output is kept: errors and the final summary are there.
const OUTPUT_TAIL_BYTES: usize = 4_000;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct OutdatedCask {
    pub token: String,
    pub name: String,
    pub installed_version: String,
    pub latest_version: String,
    pub auto_updates: bool,
    /// The installed `.app` when it was found in `/Applications` or `~/Applications`.
    pub app_path: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct ScanResult {
    pub brew_found: bool,
    pub casks: Vec<OutdatedCask>,
}

#[derive(Debug, Clone, Serialize)]
pub struct UpgradeResult {
    pub token: String,
    pub success: bool,
    /// The tail of brew's combined output; the error text when `success` is false.
    pub output: String,
}

// MARK: - Parsing

#[derive(Deserialize)]
#[serde(untagged)]
enum OneOrMany {
    One(String),
    Many(Vec<String>),
}

#[derive(Deserialize)]
struct OutdatedOutput {
    #[serde(default)]
    casks: Vec<OutdatedEntry>,
}

#[derive(Deserialize)]
struct OutdatedEntry {
    name: String,
    #[serde(default)]
    installed_versions: Option<OneOrMany>,
    current_version: String,
}

#[derive(Debug, PartialEq)]
struct Outdated {
    token: String,
    installed_version: String,
    latest_version: String,
}

fn parse_outdated(data: &[u8]) -> Result<Vec<Outdated>, String> {
    let parsed: OutdatedOutput = serde_json::from_slice(data).map_err(|e| format!("Could not read the output of brew outdated: {e}"))?;
    Ok(parsed
        .casks
        .into_iter()
        .filter_map(|c| {
            let installed = match c.installed_versions {
                Some(OneOrMany::One(v)) => v,
                Some(OneOrMany::Many(v)) => v.last().cloned().unwrap_or_default(),
                None => String::new(),
            };
            // `brew outdated` can list casks whose version already matches (e.g. `latest`).
            if !valid_token(&c.name) || installed == c.current_version {
                return None;
            }
            Some(Outdated { token: c.name, installed_version: installed, latest_version: c.current_version })
        })
        .collect())
}

#[derive(Deserialize)]
struct InfoOutput {
    #[serde(default)]
    casks: Vec<InfoCask>,
}

#[derive(Deserialize)]
struct InfoCask {
    token: String,
    #[serde(default)]
    name: Vec<String>,
    #[serde(default)]
    auto_updates: Option<bool>,
    #[serde(default)]
    artifacts: Vec<Value>,
}

struct CaskInfo {
    display_name: Option<String>,
    auto_updates: bool,
    app_names: Vec<String>,
}

fn parse_info(data: &[u8]) -> HashMap<String, CaskInfo> {
    let Ok(parsed) = serde_json::from_slice::<InfoOutput>(data) else { return HashMap::new() };
    parsed
        .casks
        .into_iter()
        .map(|c| {
            let app_names = c
                .artifacts
                .iter()
                .filter_map(|a| a.get("app")?.as_array())
                .flatten()
                .filter_map(|v| v.as_str())
                .filter_map(|s| Path::new(s).file_name()?.to_str().map(str::to_string))
                .filter(|n| n.ends_with(".app"))
                .collect();
            let info = CaskInfo { display_name: c.name.into_iter().next(), auto_updates: c.auto_updates.unwrap_or(false), app_names };
            (c.token, info)
        })
        .collect()
}

fn find_app(names: &[String], dirs: &[PathBuf]) -> Option<String> {
    names.iter().flat_map(|n| dirs.iter().map(move |d| d.join(n))).find(|p| p.is_dir()).map(|p| util::s(&p))
}

fn app_dirs() -> Vec<PathBuf> {
    vec![PathBuf::from("/Applications"), util::home().join("Applications")]
}

// MARK: - Token validation

/// The strictest character set that still covers every real cask token
/// (`font-fira-code`, `1password@beta`, `visual-studio-code`).
pub fn valid_token(token: &str) -> bool {
    !token.is_empty()
        && token.len() <= 128
        && !token.starts_with(['-', '.'])
        && token.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '@' | '.' | '_' | '+' | '-'))
}

/// A token may be upgraded only when it is well formed and the last scan reported it.
fn authorize(token: &str, known: &[String]) -> Result<(), String> {
    if !valid_token(token) {
        return Err("That is not a valid Homebrew cask name.".into());
    }
    if !known.iter().any(|k| k == token) {
        return Err("This app was not in the latest update scan. Scan again first.".into());
    }
    Ok(())
}

// MARK: - Running brew

enum RunError {
    Cancelled,
    TimedOut,
    Spawn(String),
}

impl RunError {
    fn message(self) -> String {
        match self {
            RunError::Cancelled => "Cancelled.".into(),
            RunError::TimedOut => "Homebrew took too long and was stopped.".into(),
            RunError::Spawn(e) => format!("Could not start Homebrew: {e}"),
        }
    }
}

struct Captured {
    success: bool,
    stdout: Vec<u8>,
    stderr: Vec<u8>,
}

fn drain<R: Read + Send + 'static>(pipe: Option<R>) -> std::thread::JoinHandle<Vec<u8>> {
    std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(mut p) = pipe {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    })
}

/// Runs `brew <args>` directly (no shell), reading both pipes concurrently so a chatty child
/// can't fill them, and killing its whole process group on cancel or timeout.
fn run_brew(brew: &Path, args: &[&str], cancel: &AtomicBool, timeout: Duration) -> Result<Captured, RunError> {
    let mut cmd = Command::new(brew);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .env("HOMEBREW_NO_ENV_HINTS", "1")
        .env("HOMEBREW_NO_COLOR", "1")
        .env("HOMEBREW_NO_EMOJI", "1")
        .env("NONINTERACTIVE", "1");
    // SAFETY: only async-signal-safe `setsid` runs between fork and exec. A new session drops
    // the controlling terminal (so sudo/ssh can't wait on a tty) and makes the child its own
    // process-group leader, which lets us signal everything it spawned.
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    let mut child = cmd.spawn().map_err(|e| RunError::Spawn(e.to_string()))?;
    let (out, err) = (drain(child.stdout.take()), drain(child.stderr.take()));
    let pgid = child.id() as i32;
    let deadline = Instant::now() + timeout;

    let outcome = loop {
        match child.try_wait() {
            Ok(Some(status)) => break Ok(status.success()),
            Ok(None) => {}
            Err(e) => break Err(RunError::Spawn(e.to_string())),
        }
        let stop = if cancel.load(Ordering::Relaxed) {
            Some(RunError::Cancelled)
        } else if Instant::now() >= deadline {
            Some(RunError::TimedOut)
        } else {
            None
        };
        if let Some(reason) = stop {
            // SAFETY: signalling the process group we created above.
            unsafe { libc::killpg(pgid, libc::SIGTERM) };
            let grace = Instant::now() + Duration::from_secs(2);
            while Instant::now() < grace && matches!(child.try_wait(), Ok(None)) {
                std::thread::sleep(Duration::from_millis(20));
            }
            unsafe { libc::killpg(pgid, libc::SIGKILL) };
            let _ = child.wait();
            break Err(reason);
        }
        std::thread::sleep(Duration::from_millis(25));
    };
    let (stdout, stderr) = (out.join().unwrap_or_default(), err.join().unwrap_or_default());
    outcome.map(|success| Captured { success, stdout, stderr })
}

fn tail(bytes: &[u8]) -> String {
    let text = String::from_utf8_lossy(bytes);
    let text = text.trim();
    if text.len() <= OUTPUT_TAIL_BYTES {
        return text.to_string();
    }
    let mut start = text.len() - OUTPUT_TAIL_BYTES;
    while !text.is_char_boundary(start) {
        start += 1;
    }
    format!("…{}", &text[start..])
}

// MARK: - Scan

fn scan_with(brew: &Path, cancel: &AtomicBool, dirs: &[PathBuf]) -> Result<ScanResult, String> {
    let outdated = run_brew(brew, &["outdated", "--cask", "--greedy", "--json=v2"], cancel, SCAN_TIMEOUT).map_err(RunError::message)?;
    let entries = match parse_outdated(&outdated.stdout) {
        Ok(entries) => entries,
        // Not JSON at all: surface brew's own explanation instead of a parser message.
        Err(parse_error) if !outdated.success => {
            let text = tail(&outdated.stderr);
            return Err(if text.is_empty() { parse_error } else { text });
        }
        Err(parse_error) => return Err(parse_error),
    };
    if entries.is_empty() {
        return Ok(ScanResult { brew_found: true, casks: Vec::new() });
    }

    // Names, auto-update flags and app bundles come from `brew info`; if it fails the list is
    // still useful with the token as the name.
    let mut info_args = vec!["info", "--cask", "--json=v2"];
    info_args.extend(entries.iter().map(|e| e.token.as_str()));
    let info = match run_brew(brew, &info_args, cancel, SCAN_TIMEOUT) {
        Ok(c) => parse_info(&c.stdout),
        Err(RunError::Cancelled) => return Err(RunError::Cancelled.message()),
        Err(_) => HashMap::new(),
    };

    let mut casks: Vec<OutdatedCask> = entries
        .into_iter()
        .map(|e| {
            let i = info.get(&e.token);
            OutdatedCask {
                name: i.and_then(|i| i.display_name.clone()).unwrap_or_else(|| e.token.clone()),
                auto_updates: i.map(|i| i.auto_updates).unwrap_or(false),
                app_path: i.and_then(|i| find_app(&i.app_names, dirs)),
                token: e.token,
                installed_version: e.installed_version,
                latest_version: e.latest_version,
            }
        })
        .collect();
    casks.sort_by(|a, b| util::natural_cmp(&a.name, &b.name));
    Ok(ScanResult { brew_found: true, casks })
}

/// Tokens from the latest scan: the only ones `upgrade` will accept.
static KNOWN_TOKENS: Mutex<Vec<String>> = Mutex::new(Vec::new());

fn known_tokens() -> std::sync::MutexGuard<'static, Vec<String>> {
    KNOWN_TOKENS.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn scan(cancel: &AtomicBool) -> Result<ScanResult, String> {
    let Some(brew) = homebrew::locate_brew() else {
        known_tokens().clear();
        return Ok(ScanResult { brew_found: false, casks: Vec::new() });
    };
    let result = scan_with(&brew, cancel, &app_dirs())?;
    *known_tokens() = result.casks.iter().map(|c| c.token.clone()).collect();
    Ok(result)
}

// MARK: - Upgrade

fn upgrade_with(brew: &Path, token: &str, cancel: &AtomicBool) -> Result<UpgradeResult, String> {
    let run = run_brew(brew, &["upgrade", "--cask", token], cancel, UPGRADE_TIMEOUT).map_err(RunError::message)?;
    let mut combined = run.stdout;
    combined.extend_from_slice(&run.stderr);
    Ok(UpgradeResult { token: token.to_string(), success: run.success, output: tail(&combined) })
}

/// Upgrades exactly one cask. The caller (a click on that specific app) is the consent.
pub fn upgrade(token: &str, cancel: &AtomicBool) -> Result<UpgradeResult, String> {
    authorize(token, &known_tokens())?;
    let brew = homebrew::locate_brew().ok_or("Homebrew is not installed.")?;
    let result = upgrade_with(&brew, token, cancel)?;
    if result.success {
        known_tokens().retain(|t| t != token);
    }
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::sync::Arc;

    /// Fake-brew scripts are written and executed from several tests; a fork while another
    /// thread still holds a script open for writing fails with ETXTBSY, so they take turns.
    static SCRIPT_LOCK: Mutex<()> = Mutex::new(());

    fn fake_brew(dir: &Path, body: &str) -> PathBuf {
        let path = dir.join("brew");
        std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        path
    }

    const OUTDATED: &str = r#"{"formulae":[],"casks":[
      {"name":"iterm2","installed_versions":["3.5.5"],"current_version":"3.5.6"},
      {"name":"already-current","installed_versions":["1.0"],"current_version":"1.0"}
    ]}"#;

    const INFO: &str = r#"{"formulae":[],"casks":[{"token":"iterm2","name":["iTerm2"],"auto_updates":true,
      "artifacts":[{"app":["iTerm.app"]},{"zap":[{"trash":["~/x"]}]}]}]}"#;

    #[test]
    fn parses_outdated_fixtures() {
        assert!(parse_outdated(br#"{"formulae":[],"casks":[]}"#).unwrap().is_empty());
        assert!(parse_outdated(b"{}").unwrap().is_empty());
        let one = parse_outdated(OUTDATED.as_bytes()).unwrap();
        assert_eq!(one, vec![Outdated { token: "iterm2".into(), installed_version: "3.5.5".into(), latest_version: "3.5.6".into() }]);
        let legacy = parse_outdated(br#"{"casks":[{"name":"foo","installed_versions":"1.0","current_version":"2.0"}]}"#).unwrap();
        assert_eq!(legacy[0].installed_version, "1.0");
        assert!(parse_outdated(b"not json").is_err());
        assert!(parse_outdated(br#"{"casks":[{"name":"x"}]}"#).is_err(), "missing current_version is malformed");
    }

    #[test]
    fn outdated_entries_with_unsafe_tokens_are_dropped() {
        let data = br#"{"casks":[{"name":"--force","installed_versions":["1"],"current_version":"2"},{"name":"ok-app","installed_versions":["1"],"current_version":"2"}]}"#;
        let parsed = parse_outdated(data).unwrap();
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].token, "ok-app");
    }

    #[test]
    fn parses_info_names_flags_and_app_bundles() {
        let info = parse_info(INFO.as_bytes());
        let i = &info["iterm2"];
        assert_eq!(i.display_name.as_deref(), Some("iTerm2"));
        assert!(i.auto_updates);
        assert_eq!(i.app_names, vec!["iTerm.app".to_string()]);
        assert!(parse_info(b"garbage").is_empty());
    }

    #[test]
    fn token_validation() {
        for ok in ["iterm2", "font-fira-code", "1password@beta", "a.b_c+d", "visual-studio-code"] {
            assert!(valid_token(ok), "{ok}");
        }
        for bad in ["", "-f", "--force", ".hidden", "a b", "a;b", "a/b", "a$(x)", "a\nb", "ünï", &"a".repeat(129)] {
            assert!(!valid_token(bad), "{bad:?}");
        }
    }

    #[test]
    fn upgrade_requires_a_token_from_the_latest_scan() {
        let known = vec!["iterm2".to_string()];
        assert!(authorize("iterm2", &known).is_ok());
        assert!(authorize("firefox", &known).unwrap_err().contains("latest update scan"));
        assert!(authorize("--force", &["--force".to_string()]).unwrap_err().contains("valid"));
        assert!(authorize("iterm2", &[]).is_err());
    }

    #[test]
    fn api_upgrade_rejects_tokens_that_were_never_scanned() {
        let cancel = AtomicBool::new(false);
        assert!(upgrade("definitely-not-scanned-cask", &cancel).is_err());
        assert!(upgrade("--greedy", &cancel).is_err());
    }

    #[test]
    fn scan_runs_fixed_arguments_and_merges_info() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let apps = d.path().join("Applications");
        std::fs::create_dir_all(apps.join("iTerm.app")).unwrap();
        let brew = fake_brew(
            d.path(),
            &format!(
                "case \"$*\" in\n\"outdated --cask --greedy --json=v2\") cat <<'EOF'\n{OUTDATED}\nEOF\n;;\n\"info --cask --json=v2 iterm2\") cat <<'EOF'\n{INFO}\nEOF\n;;\n*) echo \"unexpected: $*\" >&2; exit 9;;\nesac"
            ),
        );
        let r = scan_with(&brew, &AtomicBool::new(false), std::slice::from_ref(&apps)).unwrap();
        assert!(r.brew_found);
        assert_eq!(r.casks.len(), 1);
        let c = &r.casks[0];
        assert_eq!((c.token.as_str(), c.name.as_str()), ("iterm2", "iTerm2"));
        assert_eq!((c.installed_version.as_str(), c.latest_version.as_str()), ("3.5.5", "3.5.6"));
        assert!(c.auto_updates);
        assert_eq!(c.app_path.as_deref(), Some(util::s(&apps.join("iTerm.app")).as_str()));
    }

    #[test]
    fn scan_with_nothing_outdated_is_empty_and_skips_info() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let brew = fake_brew(d.path(), "case \"$1\" in outdated) echo '{\"formulae\":[],\"casks\":[]}';; *) exit 9;; esac");
        let r = scan_with(&brew, &AtomicBool::new(false), &[]).unwrap();
        assert!(r.brew_found && r.casks.is_empty());
    }

    #[test]
    fn scan_reports_brews_own_error_text() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let brew = fake_brew(d.path(), "echo 'Error: homebrew is broken' >&2; exit 1");
        let e = scan_with(&brew, &AtomicBool::new(false), &[]).unwrap_err();
        assert!(e.contains("homebrew is broken"), "{e}");
    }

    #[test]
    fn upgrade_runs_exactly_brew_upgrade_cask_token() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let brew = fake_brew(d.path(), "echo \"args: $*\"");
        let r = upgrade_with(&brew, "iterm2", &AtomicBool::new(false)).unwrap();
        assert!(r.success);
        assert_eq!(r.output, "args: upgrade --cask iterm2");
    }

    #[test]
    fn failed_upgrade_carries_brews_error_output() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let brew = fake_brew(d.path(), "echo 'Error: sha256 mismatch' >&2; exit 1");
        let r = upgrade_with(&brew, "iterm2", &AtomicBool::new(false)).unwrap();
        assert!(!r.success);
        assert!(r.output.contains("sha256 mismatch"));
    }

    #[test]
    fn cancelling_kills_the_whole_brew_process_tree() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let brew = fake_brew(d.path(), "sleep 60 & wait");
        let cancel = Arc::new(AtomicBool::new(false));
        let flag = cancel.clone();
        let started = Instant::now();
        let stopper = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(200));
            flag.store(true, Ordering::Relaxed);
        });
        let e = upgrade_with(&brew, "iterm2", &cancel).unwrap_err();
        stopper.join().unwrap();
        assert_eq!(e, "Cancelled.");
        assert!(started.elapsed() < Duration::from_secs(10), "cancel must not wait for the child");
    }

    #[test]
    fn child_has_no_stdin_so_prompts_cannot_block() {
        let _g = SCRIPT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let d = tempfile::tempdir().unwrap();
        let brew = fake_brew(d.path(), "read answer; echo \"got:[$answer]\"");
        let r = upgrade_with(&brew, "iterm2", &AtomicBool::new(false)).unwrap();
        assert_eq!(r.output, "got:[]");
    }

    #[test]
    fn output_tail_keeps_the_end_on_a_char_boundary() {
        let long = "é".repeat(OUTPUT_TAIL_BYTES);
        let t = tail(long.as_bytes());
        assert!(t.starts_with('…') && t.len() <= OUTPUT_TAIL_BYTES + 4);
        assert_eq!(tail(b"  short  "), "short");
    }
}
