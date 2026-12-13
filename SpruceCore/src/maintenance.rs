//! Fixed maintenance commands. No path, executable or argument ever comes from a client.

use serde::Serialize;
use std::process::{Command, Stdio};

#[derive(Debug, Serialize)]
pub struct Outcome {
    pub ok: bool,
    pub error: Option<String>,
}

impl Outcome {
    pub fn success() -> Self {
        Self { ok: true, error: None }
    }
    pub fn failure(msg: impl Into<String>) -> Self {
        Self { ok: false, error: Some(msg.into()) }
    }
}

pub fn run_process(exe: &str, args: &[&str]) -> Outcome {
    use std::os::unix::fs::PermissionsExt;
    let executable = std::fs::metadata(exe).map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0).unwrap_or(false);
    if !executable {
        return Outcome::failure(format!("{exe} was not found on this system."));
    }
    match Command::new(exe).args(args).stdout(Stdio::null()).stderr(Stdio::piped()).output() {
        Err(e) => Outcome::failure(e.to_string()),
        Ok(out) if out.status.success() => Outcome::success(),
        Ok(out) => {
            let msg = String::from_utf8_lossy(&out.stderr).trim().to_string();
            Outcome::failure(if msg.is_empty() { format!("Exited with status {}.", out.status.code().unwrap_or(-1)) } else { msg })
        }
    }
}

/// User-session actions only; root-only ones live in `helper`.
pub fn run_user_action(action: &str) -> Outcome {
    match action {
        "restart_finder" => run_process("/usr/bin/killall", &["Finder"]),
        "restart_dock" => run_process("/usr/bin/killall", &["Dock"]),
        _ => Outcome::failure("This action requires the privileged helper."),
    }
}
