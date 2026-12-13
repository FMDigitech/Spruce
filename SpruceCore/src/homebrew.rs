//! Homebrew packages (`HomebrewCatalog` / `HomebrewService`).

use crate::scan;
use crate::util::{self, natural_cmp};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::AtomicBool;

#[derive(Deserialize)]
struct InfoOutput {
    formulae: Vec<Formula>,
    casks: Vec<Cask>,
}

#[derive(Deserialize)]
struct Formula {
    name: String,
    installed: Vec<InstalledFormula>,
}

#[derive(Deserialize)]
struct InstalledFormula {
    version: String,
    installed_on_request: bool,
}

#[derive(Deserialize)]
struct Cask {
    token: String,
    /// A plain version string; absent or null when the cask is no longer installed.
    installed: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct Package {
    pub id: String,
    pub name: String,
    pub kind: &'static str,
    pub version: String,
    pub installed_on_request: bool,
    pub path: String,
    pub size: i64,
}

/// GUI apps don't inherit the shell `PATH`, so brew is located by absolute path.
pub fn locate_brew() -> Option<PathBuf> {
    ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].iter().map(PathBuf::from).find(|p| {
        use std::os::unix::fs::PermissionsExt;
        std::fs::metadata(p).map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0).unwrap_or(false)
    })
}

pub fn parse(data: &[u8], brew: &Path, cancel: &AtomicBool) -> Vec<Package> {
    let Ok(out) = serde_json::from_slice::<InfoOutput>(data) else { return Vec::new() };
    let prefix = brew.parent().and_then(Path::parent).unwrap_or(Path::new("/"));
    let (cellar, caskroom) = (prefix.join("Cellar"), prefix.join("Caskroom"));

    let mut pending: Vec<Package> = Vec::new();
    for f in &out.formulae {
        let Some(latest) = f.installed.last() else { continue };
        pending.push(Package {
            id: format!("formula:{}", f.name),
            name: f.name.clone(),
            kind: "formula",
            version: latest.version.clone(),
            installed_on_request: latest.installed_on_request,
            path: util::s(&cellar.join(&f.name).join(&latest.version)),
            size: 0,
        });
    }
    for c in &out.casks {
        let Some(version) = &c.installed else { continue };
        pending.push(Package {
            id: format!("cask:{}", c.token),
            name: c.token.clone(),
            kind: "cask",
            version: version.clone(),
            installed_on_request: true,
            path: util::s(&caskroom.join(&c.token).join(version)),
            size: 0,
        });
    }
    pending.par_iter_mut().for_each(|p| p.size = scan::dir_size(Path::new(&p.path), cancel) as i64);
    pending.sort_by(|a, b| natural_cmp(&a.name, &b.name));
    pending
}

pub fn load_packages(brew: Option<&Path>, cancel: &AtomicBool) -> Vec<Package> {
    let Some(brew) = brew.map(Path::to_path_buf).or_else(locate_brew) else { return Vec::new() };
    let Ok(out) = Command::new(&brew)
        .args(["info", "--json=v2", "--installed"])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output()
    else {
        return Vec::new();
    };
    parse(&out.stdout, &brew, cancel)
}

pub fn uninstall(kind: &str, name: &str, zap: bool, brew: Option<&Path>) -> bool {
    let Some(brew) = brew.map(Path::to_path_buf).or_else(locate_brew) else { return false };
    let mut args = vec!["uninstall".to_string(), if kind == "formula" { "--formula" } else { "--cask" }.to_string()];
    if zap && kind == "cask" {
        args.push("--zap".into());
    }
    args.push(name.to_string());
    Command::new(brew)
        .args(args)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURE: &str = r#"{
      "formulae": [
        {"name":"wget","installed":[{"version":"1.21.4","installed_on_request":true}]},
        {"name":"readline","installed":[{"version":"8.2.1","installed_on_request":false}]}
      ],
      "casks": [{"token":"iterm2","installed":"3.5.6"}]
    }"#;

    #[test]
    fn parses_formulae_casks_and_paths() {
        let brew = Path::new("/opt/homebrew/bin/brew");
        let pk = parse(FIXTURE.as_bytes(), brew, &AtomicBool::new(false));
        assert_eq!(pk.len(), 3);
        let wget = pk.iter().find(|p| p.name == "wget").unwrap();
        assert!(wget.installed_on_request && wget.kind == "formula");
        assert_eq!(wget.path, "/opt/homebrew/Cellar/wget/1.21.4");
        assert!(!pk.iter().find(|p| p.name == "readline").unwrap().installed_on_request);
        let it = pk.iter().find(|p| p.name == "iterm2").unwrap();
        assert!(it.installed_on_request && it.kind == "cask" && it.version == "3.5.6");
        assert_eq!(it.path, "/opt/homebrew/Caskroom/iterm2/3.5.6");
    }

    #[test]
    fn malformed_json_is_empty() {
        assert!(parse(b"not json", Path::new("/opt/homebrew/bin/brew"), &AtomicBool::new(false)).is_empty());
    }
}
