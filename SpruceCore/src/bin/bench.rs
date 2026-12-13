use spruce_core::{dupes, scan};
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;
use std::time::Instant;

fn main() {
    spruce_core::pool::init();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cancel = AtomicBool::new(false);
    match args.first().map(String::as_str) {
        Some("scan") => {
            let root = PathBuf::from(&args[1]);
            let t = Instant::now();
            let entries = scan::scan_children(&root, &cancel);
            let total: u64 = entries.iter().map(|e| e.size).sum();
            println!("scan: {} entries, {} bytes, {:.3}s", entries.len(), total, t.elapsed().as_secs_f64());
            for e in entries.iter().take(5) {
                println!("  {:>14}  {}", e.size, e.name);
            }
        }
        Some("dupes") => {
            let roots: Vec<PathBuf> = args[1..].iter().map(PathBuf::from).collect();
            let t = Instant::now();
            let groups = dupes::find_duplicates(&roots, &cancel);
            let reclaim: u64 = groups.iter().map(|g| g.reclaimable()).sum();
            let files: usize = groups.iter().map(|g| g.files.len()).sum();
            println!("dupes: {} groups, {} files, {} reclaimable bytes, {:.3}s", groups.len(), files, reclaim, t.elapsed().as_secs_f64());
        }
        _ => eprintln!("usage: spruce-bench scan <dir> | dupes <dir>..."),
    }
}
