//! `spruce-cli`: the engine's junk scan from a terminal.
//!
//!     spruce-cli scan  [--deep] [--no-developer] [--no-orphans] [--no-storage] [--json]
//!     spruce-cli clean [same flags] [--yes]
//!
//! `clean` is a dry run unless `--yes` is given. With `--yes` it only moves the *pre-selected*
//! items to the Trash (never deletes), exactly what the app does by default.

use spruce_core::junk::{self, JunkItem, ScanOptions};
use spruce_core::removal::{self, TrashItem};
use spruce_core::safety::Denylist;
use std::collections::BTreeMap;
use std::process::ExitCode;
use std::sync::atomic::AtomicBool;

fn human(bytes: i64) -> String {
    let b = bytes as f64;
    match bytes {
        n if n >= 1_000_000_000 => format!("{:.1} GB", b / 1e9),
        n if n >= 1_000_000 => format!("{:.1} MB", b / 1e6),
        n if n >= 1_000 => format!("{:.0} KB", b / 1e3),
        _ => format!("{bytes} B"),
    }
}

fn usage() -> ExitCode {
    eprintln!("usage: spruce-cli <scan|clean> [--deep] [--no-developer] [--no-orphans] [--no-storage] [--json] [--yes]");
    ExitCode::from(2)
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(command) = args.first().map(String::as_str) else { return usage() };
    if command != "scan" && command != "clean" {
        return usage();
    }
    let flag = |f: &str| args.iter().any(|a| a == f);
    let opts = ScanOptions { deep_scan: flag("--deep"), developer: !flag("--no-developer"), orphans: !flag("--no-orphans"), storage: !flag("--no-storage") };

    let result = junk::scan(opts, &AtomicBool::new(false));
    if flag("--json") {
        println!("{}", serde_json::to_string_pretty(&result.items).unwrap_or_default());
    } else {
        let mut by_category: BTreeMap<&str, Vec<&JunkItem>> = BTreeMap::new();
        for item in &result.items {
            by_category.entry(item.category).or_default().push(item);
        }
        for (category, items) in &by_category {
            let total: i64 = items.iter().map(|i| i.size).sum();
            println!("\n{category}  ({} items, {})", items.len(), human(total));
            for i in items.iter().take(12) {
                println!("  [{}] {:>9}  {}", if i.is_selected { "x" } else { " " }, human(i.size), i.path);
            }
            if items.len() > 12 {
                println!("  … and {} more", items.len() - 12);
            }
        }
        let selected: i64 = result.items.iter().filter(|i| i.is_selected).map(|i| i.size).sum();
        println!("\n[x] = pre-selected. {} reclaimable by default.", human(selected));
    }

    if command == "clean" {
        let picked: Vec<TrashItem> = result.items.iter().filter(|i| i.is_selected && !i.is_protected).map(|i| TrashItem { path: i.path.clone(), size: Some(i.size) }).collect();
        if !flag("--yes") {
            eprintln!("Dry run: {} pre-selected items would be moved to the Trash. Re-run with --yes to do it.", picked.len());
            return ExitCode::SUCCESS;
        }
        let moved = removal::move_to_trash(&picked, None, &Denylist::new());
        let freed: i64 = moved.moved.iter().map(|m| m.size).sum();
        eprintln!("Moved {} items ({}) to the Trash; {} skipped.", moved.moved.len(), human(freed), moved.skipped.len());
    }
    ExitCode::SUCCESS
}
