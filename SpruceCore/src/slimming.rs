//! App slimming: language packs (`*.lproj`) the user never reads, and the Mach-O slices of
//! universal binaries that this Mac can never run.
//!
//! Safety rules, all enforced again in `apply` because paths come from the UI:
//! * Apple apps, anything under `/System`, Mac App Store apps (sealed by the store) and apps the
//!   user cannot write to are never offered or touched;
//! * a folder of language packs is only trimmed if at least one pack survives next to it;
//! * unrecognised pack names are kept;
//! * removed language folders and the original binary of a thinned file go to the Trash, so
//!   everything is restorable.

use crate::removal::{self, TrashItem};
use crate::safety::Denylist;
use crate::scan;
use crate::util;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};

const CPU_I386: u32 = 7;
const CPU_X86_64: u32 = 0x0100_0007;
const CPU_ARM64: u32 = 0x0100_000c;
const FAT_MAGIC: u32 = 0xcafe_babe;
const FAT_MAGIC_64: u32 = 0xcafe_babf;
/// Binaries smaller than this can't repay the trouble.
const MIN_BINARY_BYTES: u64 = 64 * 1024;

#[derive(Debug, Deserialize)]
pub struct ScanArgs {
    /// Application folders to inspect; defaults to `/Applications` and `~/Applications`.
    pub roots: Option<Vec<String>>,
    /// Language codes to keep, e.g. `["it", "en"]` (English and `Base` are always kept).
    #[serde(default)]
    pub keep_languages: Vec<String>,
    /// `"arm64"` or `"x86_64"`; detected when absent.
    pub host_arch: Option<String>,
}

#[derive(Debug, Serialize, Default)]
pub struct SlimApp {
    pub path: String,
    pub name: String,
    pub bundle_id: String,
    pub size: i64,
    pub language_bytes: i64,
    pub language_paths: Vec<String>,
    pub arch_bytes: i64,
    pub arch_paths: Vec<String>,
    /// Architectures that would be removed, e.g. `["x86_64"]`.
    pub arch_names: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct SlimScan {
    pub apps: Vec<SlimApp>,
    /// Apps that were left out because they must not be modified.
    pub skipped: usize,
    pub host_arch: String,
}

// ───────────────────────────── Mach-O fat headers ─────────────────────────────

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Slice {
    pub cpu: u32,
    pub sub: u32,
    pub size: u64,
}

impl Slice {
    pub fn arch_name(&self) -> Option<&'static str> {
        match self.cpu {
            CPU_X86_64 => Some("x86_64"),
            CPU_ARM64 if self.sub & 0xff == 2 => Some("arm64e"),
            CPU_ARM64 => Some("arm64"),
            CPU_I386 => Some("i386"),
            _ => None,
        }
    }
}

fn be32(b: &[u8]) -> u32 {
    u32::from_be_bytes([b[0], b[1], b[2], b[3]])
}

fn be64(b: &[u8]) -> u64 {
    u64::from_be_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]])
}

/// Parses the header of a universal binary. `head` holds the file's first bytes (at least the
/// header) and `file_len` its real length. Java class files share the magic number, so every
/// slice must have a known CPU type and lie inside the file.
pub fn parse_fat(head: &[u8], file_len: u64) -> Option<Vec<Slice>> {
    if head.len() < 8 {
        return None;
    }
    let wide = match be32(head) {
        FAT_MAGIC => false,
        FAT_MAGIC_64 => true,
        _ => return None,
    };
    let n = be32(&head[4..]) as usize;
    let entry = if wide { 32 } else { 20 };
    if n == 0 || n > 8 || head.len() < 8 + n * entry {
        return None;
    }
    let mut slices = Vec::with_capacity(n);
    for i in 0..n {
        let e = &head[8 + i * entry..];
        let (offset, size) = if wide { (be64(&e[8..]), be64(&e[16..])) } else { (be32(&e[8..]) as u64, be32(&e[12..]) as u64) };
        let slice = Slice { cpu: be32(e), sub: be32(&e[4..]), size };
        if slice.arch_name().is_none() && !matches!(slice.cpu, 12 | 18 | 0x0100_0012 | 0x0200_000c) {
            return None;
        }
        if offset.checked_add(size)? > file_len {
            return None;
        }
        slices.push(slice);
    }
    Some(slices)
}

pub fn read_fat(path: &Path) -> Option<Vec<Slice>> {
    let mut f = fs::File::open(path).ok()?;
    let len = f.metadata().ok()?.len();
    let mut head = vec![0u8; 8 + 8 * 32];
    let n = f.read(&mut head).ok()?;
    head.truncate(n);
    parse_fat(&head, len)
}

pub fn detect_host_arch() -> &'static str {
    let mut value: libc::c_int = 0;
    let mut len = std::mem::size_of::<libc::c_int>();
    let name = b"hw.optional.arm64\0";
    let rc = unsafe { libc::sysctlbyname(name.as_ptr().cast(), (&mut value as *mut libc::c_int).cast(), &mut len, std::ptr::null_mut(), 0) };
    if rc == 0 && value == 1 {
        "arm64"
    } else {
        "x86_64"
    }
}

fn host_cpu(host: &str) -> u32 {
    if host == "arm64" {
        CPU_ARM64
    } else {
        CPU_X86_64
    }
}

// ───────────────────────────── language packs ─────────────────────────────

const LEGACY_NAMES: &[(&str, &str)] = &[
    ("english", "en"), ("french", "fr"), ("german", "de"), ("italian", "it"), ("dutch", "nl"),
    ("swedish", "sv"), ("spanish", "es"), ("danish", "da"), ("portuguese", "pt"), ("norwegian", "no"),
    ("japanese", "ja"), ("finnish", "fi"), ("greek", "el"), ("turkish", "tr"), ("korean", "ko"),
    ("russian", "ru"), ("polish", "pl"),
];

/// `true` when the `.lproj` folder must stay. Unknown names stay.
pub fn keep_language(folder: &str, keep: &HashSet<String>) -> bool {
    let stem = folder.strip_suffix(".lproj").unwrap_or(folder).to_lowercase().replace('_', "-");
    if stem == "base" {
        return true;
    }
    let code = LEGACY_NAMES.iter().find(|(n, _)| *n == stem).map(|(_, c)| c.to_string()).unwrap_or_else(|| stem.split('-').next().unwrap_or("").to_string());
    let looks_like_code = (2..=3).contains(&code.len()) && code.bytes().all(|b| b.is_ascii_lowercase());
    if !looks_like_code {
        return true;
    }
    code == "en" || keep.contains(&code)
}

fn normalise_keep(langs: &[String]) -> HashSet<String> {
    langs.iter().map(|l| l.to_lowercase().replace('_', "-").split('-').next().unwrap_or("").to_string()).filter(|l| !l.is_empty()).collect()
}

// ───────────────────────────── bundle inspection ─────────────────────────────

struct Inspection {
    lproj_dirs: Vec<PathBuf>,
    fat_files: Vec<(PathBuf, Vec<Slice>)>,
}

fn inspect(dir: &Path, cancel: &AtomicBool, out: &mut Inspection) {
    if cancel.load(Ordering::Relaxed) {
        return;
    }
    let Ok(rd) = fs::read_dir(dir) else { return };
    for e in rd.flatten() {
        let Ok(ft) = e.file_type() else { continue };
        let path = e.path();
        if ft.is_dir() {
            if path.extension().map(|x| x == "lproj").unwrap_or(false) {
                out.lproj_dirs.push(path);
            } else {
                inspect(&path, cancel, out);
            }
        } else if ft.is_file() {
            let executable = e.metadata().map(|m| m.permissions().mode() & 0o111 != 0 && m.len() >= MIN_BINARY_BYTES).unwrap_or(false);
            let dylib = path.extension().map(|x| x == "dylib" || x == "so").unwrap_or(false);
            if (executable || dylib)
                && let Some(slices) = read_fat(&path) {
                    out.fat_files.push((path, slices));
                }
        }
    }
}

fn bundle_info(app: &Path) -> (String, String) {
    let dict = plist::Value::from_file(app.join("Contents/Info.plist")).ok().and_then(|v| v.into_dictionary());
    let get = |k: &str| dict.as_ref().and_then(|d| d.get(k)).and_then(|v| v.as_string()).map(str::to_string);
    let name = get("CFBundleDisplayName").or_else(|| get("CFBundleName")).unwrap_or_else(|| app.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
    (name, get("CFBundleIdentifier").unwrap_or_default())
}

/// Why an app must be left alone, if it must.
fn off_limits(app: &Path, bundle_id: &str) -> Option<&'static str> {
    let p = util::s(app);
    if p.starts_with("/System/") {
        Some("system")
    } else if bundle_id.starts_with("com.apple.") {
        Some("Apple app")
    } else if app.join("Contents/_MASReceipt").exists() {
        Some("Mac App Store app")
    } else if !util::is_writable(app) || !util::is_writable(&app.join("Contents")) {
        Some("not writable")
    } else {
        None
    }
}

fn app_bundles(roots: &[PathBuf]) -> Vec<PathBuf> {
    let mut apps = Vec::new();
    for root in roots {
        let Ok(rd) = fs::read_dir(root) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            if p.extension().map(|x| x == "app").unwrap_or(false) {
                apps.push(p);
            } else if e.file_type().map(|t| t.is_dir()).unwrap_or(false) && e.file_name().as_encoded_bytes().first() != Some(&b'.')
                && let Ok(inner) = fs::read_dir(&p) {
                    apps.extend(inner.flatten().map(|i| i.path()).filter(|i| i.extension().map(|x| x == "app").unwrap_or(false)));
                }
        }
    }
    apps
}

/// Language folders that may go: those not kept, and only in folders where one pack survives.
fn removable_languages(dirs: &[PathBuf], keep: &HashSet<String>) -> Vec<PathBuf> {
    let mut by_parent: BTreeMap<PathBuf, Vec<&PathBuf>> = BTreeMap::new();
    for d in dirs {
        if let Some(parent) = d.parent() {
            by_parent.entry(parent.to_path_buf()).or_default().push(d);
        }
    }
    let mut out = Vec::new();
    for (_, group) in by_parent {
        let (kept, gone): (Vec<_>, Vec<_>) = group.into_iter().partition(|d| keep_language(&d.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default(), keep));
        if !kept.is_empty() {
            out.extend(gone.into_iter().cloned());
        }
    }
    out
}

fn slim_app(app: &Path, keep: &HashSet<String>, host: &str, cancel: &AtomicBool) -> Option<SlimApp> {
    let mut found = Inspection { lproj_dirs: Vec::new(), fat_files: Vec::new() };
    inspect(app, cancel, &mut found);

    let gone = removable_languages(&found.lproj_dirs, keep);
    let language_bytes: i64 = gone.iter().map(|d| scan::dir_size(d, cancel) as i64).sum();

    let cpu = host_cpu(host);
    let mut arch_bytes = 0i64;
    let mut arch_paths = Vec::new();
    let mut names: HashSet<&'static str> = HashSet::new();
    for (path, slices) in &found.fat_files {
        if !slices.iter().any(|s| s.cpu == cpu) {
            continue; // never strip a file of the only slice we can run
        }
        let extra: Vec<&Slice> = slices.iter().filter(|s| s.cpu != cpu).collect();
        if extra.is_empty() || extra.iter().any(|s| s.arch_name().is_none()) {
            continue;
        }
        arch_bytes += extra.iter().map(|s| s.size as i64).sum::<i64>();
        names.extend(extra.iter().filter_map(|s| s.arch_name()));
        arch_paths.push(util::s(path));
    }
    if language_bytes == 0 && arch_bytes == 0 {
        return None;
    }
    let (name, bundle_id) = bundle_info(app);
    let mut arch_names: Vec<String> = names.into_iter().map(str::to_string).collect();
    arch_names.sort();
    let mut language_paths: Vec<String> = gone.iter().map(|d| util::s(d)).collect();
    language_paths.sort();
    arch_paths.sort();
    Some(SlimApp {
        path: util::s(app),
        name,
        bundle_id,
        size: scan::dir_size(app, cancel) as i64,
        language_bytes,
        language_paths,
        arch_bytes,
        arch_paths,
        arch_names,
    })
}

pub fn scan(args: &ScanArgs, cancel: &AtomicBool) -> SlimScan {
    let home = util::home();
    let roots: Vec<PathBuf> = match &args.roots {
        Some(r) => r.iter().map(PathBuf::from).collect(),
        None => vec![PathBuf::from("/Applications"), home.join("Applications")],
    };
    let host = args.host_arch.clone().unwrap_or_else(|| detect_host_arch().to_string());
    let keep = normalise_keep(&args.keep_languages);

    let eligible: Vec<PathBuf> = app_bundles(&roots).into_iter().filter(|a| off_limits(a, &bundle_info(a).1).is_none()).collect();
    let skipped = app_bundles(&roots).len() - eligible.len();
    let mut apps: Vec<SlimApp> = eligible.par_iter().filter_map(|a| slim_app(a, &keep, &host, cancel)).collect();
    apps.sort_by_key(|a| std::cmp::Reverse(a.language_bytes + a.arch_bytes));
    SlimScan { apps, skipped, host_arch: host }
}

// ───────────────────────────── applying ─────────────────────────────

#[derive(Debug, Deserialize)]
pub struct ApplyArgs {
    #[serde(default)]
    pub language_paths: Vec<String>,
    #[serde(default)]
    pub thin_paths: Vec<String>,
    pub host_arch: Option<String>,
    pub trash_dir: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct Thinned {
    pub path: String,
    pub saved: i64,
    pub trash_path: String,
}

#[derive(Debug, Serialize, Default)]
pub struct ApplyResult {
    pub languages_removed: Vec<removal::Moved>,
    pub thinned: Vec<Thinned>,
    pub failed: Vec<String>,
}

/// The `.app` folder that contains `path` (as `.../X.app/Contents/...`), if any.
fn enclosing_app(path: &Path) -> Option<PathBuf> {
    let mut prefix = PathBuf::new();
    let mut comps = path.components().peekable();
    while let Some(c) = comps.next() {
        prefix.push(c);
        let is_app = c.as_os_str().to_string_lossy().ends_with(".app");
        if is_app && comps.peek().map(|n| n.as_os_str() == "Contents").unwrap_or(false) {
            return Some(prefix);
        }
    }
    None
}

fn allowed(path: &Path, deny: &Denylist) -> bool {
    if deny.is_blocked(path) {
        return false;
    }
    let Some(app) = enclosing_app(path) else { return false };
    let (_, bundle_id) = bundle_info(&app);
    off_limits(&app, &bundle_id).is_none()
}

fn thin_one(path: &Path, host: &str, trash_dir: Option<&Path>, deny: &Denylist) -> Result<Thinned, String> {
    let slices = read_fat(path).ok_or("Not a universal binary.")?;
    let cpu = host_cpu(host);
    let keep: Vec<&Slice> = slices.iter().filter(|s| s.cpu == cpu).collect();
    let drop: Vec<&Slice> = slices.iter().filter(|s| s.cpu != cpu).collect();
    if keep.is_empty() || drop.is_empty() {
        return Err("Nothing to remove, or no slice for this Mac.".into());
    }
    let tmp = path.with_file_name(format!(".spruce-thin-{}", util::uuid_v4()));
    let mut cmd = Command::new("/usr/bin/lipo");
    cmd.arg(path);
    if keep.len() == 1 {
        cmd.args(["-thin", keep[0].arch_name().ok_or("Unknown architecture.")?]);
    } else {
        for d in &drop {
            cmd.args(["-remove", d.arch_name().ok_or("Unknown architecture.")?]);
        }
    }
    cmd.arg("-output").arg(&tmp).stdout(Stdio::null()).stderr(Stdio::piped());
    let out = cmd.output().map_err(|e| e.to_string())?;
    if !out.status.success() {
        let _ = fs::remove_file(&tmp);
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    let original = fs::metadata(path).map_err(|e| e.to_string())?;
    let _ = fs::set_permissions(&tmp, original.permissions());
    let after = fs::metadata(&tmp).map(|m| m.len()).unwrap_or(original.len());

    let moved = removal::move_to_trash(&[TrashItem { path: util::s(path), size: Some(original.len() as i64) }], trash_dir, deny);
    let Some(entry) = moved.moved.into_iter().next() else {
        let _ = fs::remove_file(&tmp);
        return Err("The original could not be moved to the Trash, so nothing was changed.".into());
    };
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = util::move_path(Path::new(&entry.trash_path), path); // put the original back
        let _ = fs::remove_file(&tmp);
        return Err(e.to_string());
    }
    Ok(Thinned { path: util::s(path), saved: original.len() as i64 - after as i64, trash_path: entry.trash_path })
}

pub fn apply(args: &ApplyArgs, deny: &Denylist, cancel: &AtomicBool) -> ApplyResult {
    let mut result = ApplyResult::default();
    let trash_dir = args.trash_dir.as_deref().map(Path::new);
    let host = args.host_arch.clone().unwrap_or_else(|| detect_host_arch().to_string());

    let (langs, rejected): (Vec<&String>, Vec<&String>) = args
        .language_paths
        .iter()
        .partition(|p| Path::new(p.as_str()).extension().map(|e| e == "lproj").unwrap_or(false) && allowed(Path::new(p.as_str()), deny));
    result.failed.extend(rejected.into_iter().cloned());
    let items: Vec<TrashItem> = langs.iter().map(|p| TrashItem { path: (*p).clone(), size: None }).collect();
    let moved = removal::move_to_trash(&items, trash_dir, deny);
    result.languages_removed = moved.moved;
    result.failed.extend(moved.skipped);

    for p in &args.thin_paths {
        if cancel.load(Ordering::Relaxed) {
            break;
        }
        let path = Path::new(p);
        if !allowed(path, deny) {
            result.failed.push(p.clone());
            continue;
        }
        match thin_one(path, &host, trash_dir, deny) {
            Ok(t) => result.thinned.push(t),
            Err(_) => result.failed.push(p.clone()),
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn keep(langs: &[&str]) -> HashSet<String> {
        normalise_keep(&langs.iter().map(|s| s.to_string()).collect::<Vec<_>>())
    }

    #[test]
    fn language_rules_keep_base_english_preferred_and_unknown() {
        let k = keep(&["it-IT", "en-US"]);
        for kept in ["Base.lproj", "en.lproj", "English.lproj", "en_GB.lproj", "it.lproj", "Italian.lproj", "it_IT.lproj", "Chinese.lproj", "weird-name.lproj", "Localizable.lproj"] {
            assert!(keep_language(kept, &k), "{kept} should stay");
        }
        for gone in ["fr.lproj", "French.lproj", "de.lproj", "zh-Hans.lproj", "pt_BR.lproj", "ja.lproj"] {
            assert!(!keep_language(gone, &k), "{gone} should go");
        }
    }

    fn fat_header(slices: &[(u32, u32, u32, u32)]) -> Vec<u8> {
        let mut b = Vec::new();
        b.extend(FAT_MAGIC.to_be_bytes());
        b.extend((slices.len() as u32).to_be_bytes());
        for (cpu, sub, off, size) in slices {
            for v in [*cpu, *sub, *off, *size, 12] {
                b.extend(v.to_be_bytes());
            }
        }
        b
    }

    #[test]
    fn parses_universal_headers_and_rejects_java_classes() {
        let h = fat_header(&[(CPU_X86_64, 3, 4096, 1000), (CPU_ARM64, 0, 8192, 2000)]);
        let s = parse_fat(&h, 10_192).unwrap();
        assert_eq!(s.len(), 2);
        assert_eq!(s[0].arch_name(), Some("x86_64"));
        assert_eq!(s[1].arch_name(), Some("arm64"));
        assert!(parse_fat(&h, 5_000).is_none(), "slice past end of file");
        // A Java class file: same magic, version bytes where the slice count would be.
        let mut java = FAT_MAGIC.to_be_bytes().to_vec();
        java.extend([0, 0, 0, 52]);
        assert!(parse_fat(&java, 4096).is_none());
    }

    fn app_with(root: &Path, name: &str, langs: &[&str]) -> PathBuf {
        let app = root.join(format!("{name}.app"));
        let res = app.join("Contents/Resources");
        fs::create_dir_all(&res).unwrap();
        let mut d = plist::Dictionary::new();
        d.insert("CFBundleIdentifier".into(), format!("com.test.{}", name.to_lowercase()).into());
        d.insert("CFBundleName".into(), name.into());
        plist::Value::Dictionary(d).to_file_xml(app.join("Contents/Info.plist")).unwrap();
        for l in langs {
            fs::create_dir_all(res.join(format!("{l}.lproj"))).unwrap();
            fs::write(res.join(format!("{l}.lproj/Localizable.strings")), vec![1u8; 20_000]).unwrap();
        }
        app
    }

    #[test]
    fn scan_and_apply_remove_only_unneeded_languages() {
        let apps = tempfile::tempdir().unwrap();
        let trash = tempfile::tempdir().unwrap();
        let app = app_with(apps.path(), "Demo", &["en", "it", "fr", "de"]);
        // Mac App Store and Apple apps are never offered.
        let mas = app_with(apps.path(), "Store", &["en", "fr"]);
        fs::create_dir_all(mas.join("Contents/_MASReceipt")).unwrap();
        let apple = app_with(apps.path(), "Apple", &["en", "fr"]);
        let mut d = plist::Dictionary::new();
        d.insert("CFBundleIdentifier".into(), "com.apple.thing".into());
        plist::Value::Dictionary(d).to_file_xml(apple.join("Contents/Info.plist")).unwrap();
        // A pack folder where nothing would survive is left alone.
        let lonely = app_with(apps.path(), "Lonely", &["fr", "de"]);

        let r = scan(&ScanArgs { roots: Some(vec![util::s(apps.path())]), keep_languages: vec!["it".into()], host_arch: Some("arm64".into()) }, &AtomicBool::new(false));
        assert_eq!(r.skipped, 2);
        assert_eq!(r.apps.len(), 1, "{:?}", r.apps.iter().map(|a| &a.name).collect::<Vec<_>>());
        let demo = &r.apps[0];
        assert_eq!(demo.language_paths.len(), 2);
        assert!(demo.language_paths.iter().all(|p| p.ends_with("fr.lproj") || p.ends_with("de.lproj")));
        assert!(lonely.exists());

        let out = apply(
            &ApplyArgs { language_paths: demo.language_paths.clone(), thin_paths: vec![], host_arch: Some("arm64".into()), trash_dir: Some(util::s(trash.path())) },
            &Denylist::new(),
            &AtomicBool::new(false),
        );
        assert_eq!(out.languages_removed.len(), 2, "{:?}", out.failed);
        assert!(app.join("Contents/Resources/it.lproj").exists() && app.join("Contents/Resources/en.lproj").exists());
        assert!(!app.join("Contents/Resources/fr.lproj").exists());
        assert!(trash.path().join("fr.lproj").exists(), "removed packs are recoverable from the Trash");
    }

    #[test]
    fn apply_refuses_paths_outside_modifiable_apps() {
        let dir = tempfile::tempdir().unwrap();
        let stray = dir.path().join("fr.lproj");
        fs::create_dir_all(&stray).unwrap();
        let mas = app_with(dir.path(), "Store", &["en", "fr"]);
        fs::create_dir_all(mas.join("Contents/_MASReceipt")).unwrap();
        let out = apply(
            &ApplyArgs {
                language_paths: vec![util::s(&stray), util::s(&mas.join("Contents/Resources/fr.lproj"))],
                thin_paths: vec![util::s(&mas.join("Contents/MacOS/x"))],
                host_arch: None,
                trash_dir: Some(util::s(&dir.path().join("trash"))),
            },
            &Denylist::new(),
            &AtomicBool::new(false),
        );
        assert!(out.languages_removed.is_empty() && out.thinned.is_empty());
        assert_eq!(out.failed.len(), 3);
        assert!(stray.exists() && mas.join("Contents/Resources/fr.lproj").exists());
    }

    /// Builds a real universal binary with clang and thins it with lipo; skipped without Xcode tools.
    #[test]
    fn thins_a_real_universal_binary_and_keeps_the_original_in_the_trash() {
        let tools = ["/usr/bin/clang", "/usr/bin/lipo"].iter().all(|t| Path::new(t).exists());
        if !tools {
            return;
        }
        let apps = tempfile::tempdir().unwrap();
        let trash = tempfile::tempdir().unwrap();
        let app = app_with(apps.path(), "Fat", &["en"]);
        fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
        let src = apps.path().join("m.c");
        // Padding so the binary clears MIN_BINARY_BYTES.
        fs::write(&src, "static char pad[200000] = {1}; int main(void){return pad[0]-1;}").unwrap();
        let bin = app.join("Contents/MacOS/Fat");
        let built = Command::new("/usr/bin/clang").args(["-arch", "arm64", "-arch", "x86_64", "-o"]).arg(&bin).arg(&src).output().unwrap();
        if !built.status.success() {
            return; // no universal SDK available
        }
        let before = fs::metadata(&bin).unwrap().len();

        let r = scan(&ScanArgs { roots: Some(vec![util::s(apps.path())]), keep_languages: vec![], host_arch: Some("arm64".into()) }, &AtomicBool::new(false));
        let fat = r.apps.iter().find(|a| a.name == "Fat").expect("universal app is listed");
        assert_eq!(fat.arch_names, vec!["x86_64".to_string()]);
        assert_eq!(fat.arch_paths, vec![util::s(&bin)]);

        let out = apply(
            &ApplyArgs { language_paths: vec![], thin_paths: fat.arch_paths.clone(), host_arch: Some("arm64".into()), trash_dir: Some(util::s(trash.path())) },
            &Denylist::new(),
            &AtomicBool::new(false),
        );
        assert_eq!(out.thinned.len(), 1, "{:?}", out.failed);
        assert!(read_fat(&bin).is_none(), "the result is now a thin binary");
        assert!(fs::metadata(&bin).unwrap().len() < before);
        assert_eq!(fs::metadata(&out.thinned[0].trash_path).unwrap().len(), before, "original preserved");
        assert!(fs::metadata(&bin).unwrap().permissions().mode() & 0o111 != 0, "still executable");
    }
}
