//! System and process sampling (Mach host statistics + libproc), process-termination policy
//! and the automatic memory-reclaim selection.

use crate::util;
use serde::{Deserialize, Serialize};
use std::ffi::c_void;
use std::sync::Mutex;

mod sys {
    use std::ffi::c_void;

    #[repr(C)]
    pub struct HostCpuLoadInfo {
        pub cpu_ticks: [u32; 4],
    }

    #[repr(C)]
    pub struct VmStatistics64 {
        pub free_count: u32,
        pub active_count: u32,
        pub inactive_count: u32,
        pub wire_count: u32,
        pub zero_fill_count: u64,
        pub reactivations: u64,
        pub pageins: u64,
        pub pageouts: u64,
        pub faults: u64,
        pub cow_faults: u64,
        pub lookups: u64,
        pub hits: u64,
        pub purges: u64,
        pub purgeable_count: u32,
        pub speculative_count: u32,
        pub decompressions: u64,
        pub compressions: u64,
        pub swapins: u64,
        pub swapouts: u64,
        pub compressor_page_count: u32,
        pub throttled_count: u32,
        pub external_page_count: u32,
        pub internal_page_count: u32,
        pub total_uncompressed_pages_in_compressor: u64,
    }

    #[repr(C)]
    pub struct RusageInfoV2 {
        pub ri_uuid: [u8; 16],
        pub ri_user_time: u64,
        pub ri_system_time: u64,
        pub ri_pkg_idle_wkups: u64,
        pub ri_interrupt_wkups: u64,
        pub ri_pageins: u64,
        pub ri_wired_size: u64,
        pub ri_resident_size: u64,
        pub ri_phys_footprint: u64,
        pub ri_proc_start_abstime: u64,
        pub ri_proc_exit_abstime: u64,
        pub ri_child_user_time: u64,
        pub ri_child_system_time: u64,
        pub ri_child_pkg_idle_wkups: u64,
        pub ri_child_interrupt_wkups: u64,
        pub ri_child_pageins: u64,
        pub ri_child_elapsed_abstime: u64,
        pub ri_diskio_bytesread: u64,
        pub ri_diskio_byteswritten: u64,
    }

    #[repr(C)]
    pub struct Timebase {
        pub numer: u32,
        pub denom: u32,
    }

    unsafe extern "C" {
        #[link_name = "mach_host_self"]
        pub fn sys_mach_host_self() -> u32;
        #[link_name = "host_statistics"]
        pub fn sys_host_statistics(host: u32, flavor: i32, info: *mut i32, count: *mut u32) -> i32;
        #[link_name = "host_statistics64"]
        pub fn sys_host_statistics64(host: u32, flavor: i32, info: *mut i32, count: *mut u32) -> i32;
        #[link_name = "host_page_size"]
        pub fn sys_host_page_size(host: u32, size: *mut usize) -> i32;
        #[link_name = "mach_timebase_info"]
        pub fn sys_mach_timebase_info(info: *mut Timebase) -> i32;
        #[link_name = "proc_listpids"]
        pub fn sys_proc_listpids(kind: u32, info: u32, buffer: *mut c_void, size: i32) -> i32;
        #[link_name = "proc_pid_rusage"]
        pub fn sys_proc_pid_rusage(pid: i32, flavor: i32, buffer: *mut c_void) -> i32;
        #[link_name = "proc_name"]
        pub fn sys_proc_name(pid: i32, buffer: *mut c_void, size: u32) -> i32;
    }

    pub const HOST_CPU_LOAD_INFO: i32 = 3;
    pub const HOST_VM_INFO64: i32 = 4;
    pub const PROC_ALL_PIDS: u32 = 1;
    pub const RUSAGE_INFO_V2: i32 = 2;
}

#[derive(Debug, Clone, Copy)]
struct CpuTicks {
    user: u32,
    system: u32,
    idle: u32,
    nice: u32,
}

fn cpu_ticks() -> Option<CpuTicks> {
    unsafe {
        let mut info = sys::HostCpuLoadInfo { cpu_ticks: [0; 4] };
        let mut count = (std::mem::size_of::<sys::HostCpuLoadInfo>() / 4) as u32;
        let r = sys::sys_host_statistics(sys::sys_mach_host_self(), sys::HOST_CPU_LOAD_INFO, (&mut info as *mut sys::HostCpuLoadInfo).cast(), &mut count);
        (r == 0).then(|| CpuTicks { user: info.cpu_ticks[0], system: info.cpu_ticks[1], idle: info.cpu_ticks[2], nice: info.cpu_ticks[3] })
    }
}

fn cpu_usage(prev: CpuTicks, cur: CpuTicks) -> f64 {
    let user = cur.user.wrapping_sub(prev.user) as f64;
    let system = cur.system.wrapping_sub(prev.system) as f64;
    let idle = cur.idle.wrapping_sub(prev.idle) as f64;
    let nice = cur.nice.wrapping_sub(prev.nice) as f64;
    let total = user + system + idle + nice;
    if total > 0.0 { (user + system + nice) / total } else { 0.0 }
}

fn physical_memory() -> u64 {
    let mut value: u64 = 0;
    let mut len = std::mem::size_of::<u64>();
    let name = std::ffi::CString::new("hw.memsize").unwrap();
    unsafe { libc::sysctlbyname(name.as_ptr(), (&mut value as *mut u64).cast::<c_void>(), &mut len, std::ptr::null_mut(), 0) };
    value
}

/// Mirrors Activity Monitor's "Memory Used": active + wired + compressed pages.
fn memory_used() -> u64 {
    unsafe {
        let host = sys::sys_mach_host_self();
        let mut stats: sys::VmStatistics64 = std::mem::zeroed();
        let mut count = (std::mem::size_of::<sys::VmStatistics64>() / 4) as u32;
        if sys::sys_host_statistics64(host, sys::HOST_VM_INFO64, (&mut stats as *mut sys::VmStatistics64).cast(), &mut count) != 0 {
            return 0;
        }
        let mut page: usize = 0;
        if sys::sys_host_page_size(host, &mut page) != 0 || page == 0 {
            page = 16384;
        }
        (stats.active_count as u64 + stats.wire_count as u64 + stats.compressor_page_count as u64) * page as u64
    }
}

#[derive(Debug, Serialize)]
pub struct SystemStats {
    pub cpu_usage: f64,
    pub memory_used_fraction: f64,
    pub memory_used_bytes: u64,
    pub memory_total_bytes: u64,
    pub disk_free_bytes: i64,
    pub disk_total_bytes: i64,
}

static CPU_PREV: Mutex<Option<CpuTicks>> = Mutex::new(None);

pub fn system_stats() -> SystemStats {
    let current = cpu_ticks();
    let usage = {
        let mut prev = CPU_PREV.lock().unwrap_or_else(|e| e.into_inner());
        let u = match (*prev, current) {
            (Some(p), Some(c)) => cpu_usage(p, c),
            _ => 0.0,
        };
        *prev = current;
        u
    };
    let used = memory_used();
    let total = physical_memory();
    let (disk_total, disk_free) = util::volume_usage(&util::home());
    SystemStats {
        cpu_usage: usage,
        memory_used_fraction: if total > 0 { used as f64 / total as f64 } else { 0.0 },
        memory_used_bytes: used,
        memory_total_bytes: total,
        disk_free_bytes: disk_free as i64,
        disk_total_bytes: disk_total as i64,
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct ProcessSample {
    pub pid: i32,
    pub name: String,
    pub memory_bytes: u64,
    /// Fraction of one core (1.5 = 150%), like Activity Monitor / `top`.
    pub cpu_fraction: f64,
}

struct ProcState {
    prev_cpu_ns: std::collections::HashMap<i32, u64>,
    prev_at: Option<std::time::Instant>,
}

static PROCS: Mutex<Option<ProcState>> = Mutex::new(None);

fn timebase() -> (u64, u64) {
    let mut tb = sys::Timebase { numer: 0, denom: 0 };
    unsafe { sys::sys_mach_timebase_info(&mut tb) };
    if tb.denom == 0 { (1, 1) } else { (tb.numer as u64, tb.denom as u64) }
}

fn list_pids() -> Vec<i32> {
    unsafe {
        let size = sys::sys_proc_listpids(sys::PROC_ALL_PIDS, 0, std::ptr::null_mut(), 0);
        if size <= 0 {
            return Vec::new();
        }
        let mut pids = vec![0i32; size as usize / 4 + 16];
        let got = sys::sys_proc_listpids(sys::PROC_ALL_PIDS, 0, pids.as_mut_ptr().cast(), (pids.len() * 4) as i32);
        if got <= 0 {
            return Vec::new();
        }
        pids.truncate(got as usize / 4);
        pids.into_iter().filter(|p| *p > 0).collect()
    }
}

fn proc_name(pid: i32) -> String {
    let mut buf = [0u8; 1024];
    let n = unsafe { sys::sys_proc_name(pid, buf.as_mut_ptr().cast(), buf.len() as u32) };
    if n > 0 { String::from_utf8_lossy(&buf[..n as usize]).into_owned() } else { format!("PID {pid}") }
}

/// `proc_pid_rusage` only succeeds for processes the caller owns (or as root), so
/// system/root-owned processes are skipped, like an unprivileged Activity Monitor.
pub fn process_samples() -> Vec<ProcessSample> {
    let (numer, denom) = timebase();
    let now = std::time::Instant::now();
    let mut guard = PROCS.lock().unwrap_or_else(|e| e.into_inner());
    let state = guard.get_or_insert(ProcState { prev_cpu_ns: Default::default(), prev_at: None });
    let elapsed = state.prev_at.map(|t| now.duration_since(t).as_secs_f64()).unwrap_or(0.0);

    let mut next = std::collections::HashMap::with_capacity(state.prev_cpu_ns.len());
    let mut out = Vec::new();
    for pid in list_pids() {
        let mut info: sys::RusageInfoV2 = unsafe { std::mem::zeroed() };
        let r = unsafe { sys::sys_proc_pid_rusage(pid, sys::RUSAGE_INFO_V2, (&mut info as *mut sys::RusageInfoV2).cast()) };
        if r != 0 {
            continue;
        }
        // Mach absolute time -> nanoseconds (1:1 on Intel, 125:3 on Apple silicon).
        let cpu_ns = ((info.ri_user_time as u128 + info.ri_system_time as u128) * numer as u128 / denom as u128) as u64;
        next.insert(pid, cpu_ns);
        let cpu_fraction = match state.prev_cpu_ns.get(&pid) {
            Some(prev) if elapsed > 0.0 && cpu_ns >= *prev => (cpu_ns - prev) as f64 / 1e9 / elapsed,
            _ => 0.0,
        };
        if info.ri_phys_footprint == 0 {
            continue;
        }
        out.push(ProcessSample { pid, name: proc_name(pid), memory_bytes: info.ri_phys_footprint, cpu_fraction });
    }
    state.prev_cpu_ns = next;
    state.prev_at = Some(now);
    out.sort_by_key(|a| std::cmp::Reverse(a.memory_bytes));
    out
}

pub fn protection_reason(pid: i32, name: &str, current_pid: i32) -> Option<&'static str> {
    if pid <= 1 {
        return Some("Critical macOS processes cannot be ended from Spruce.");
    }
    if pid == current_pid {
        return Some("Spruce cannot end its own process.");
    }
    const CRITICAL: &[&str] = &["kernel_task", "launchd", "windowserver", "loginwindow", "systemuiserver"];
    if CRITICAL.contains(&name.to_lowercase().as_str()) {
        return Some("Critical macOS processes cannot be ended from Spruce.");
    }
    None
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SignalKind {
    Probe,
    Term,
    Kill,
}

/// `ok`, `no_longer_running`, `permission_denied` or `rejected`.
pub fn signal(pid: i32, kind: SignalKind) -> &'static str {
    let sig = match kind {
        SignalKind::Probe => 0,
        SignalKind::Term => libc::SIGTERM,
        SignalKind::Kill => libc::SIGKILL,
    };
    if unsafe { libc::kill(pid, sig) } == 0 {
        return "ok";
    }
    match std::io::Error::last_os_error().raw_os_error() {
        Some(libc::ESRCH) => "no_longer_running",
        Some(libc::EPERM) => "permission_denied",
        _ => "rejected",
    }
}

#[derive(Debug, Deserialize)]
pub struct RunningApp {
    pub pid: i32,
    pub name: String,
    pub bundle_path: Option<String>,
    /// `activationPolicy == .regular`
    pub is_regular: bool,
}

#[derive(Debug, Deserialize)]
pub struct PidMemory {
    pub pid: i32,
    /// Physical footprint in bytes.
    pub bytes: u64,
}

#[derive(Debug, Deserialize)]
pub struct ReclaimRequest {
    pub apps: Vec<RunningApp>,
    pub memory: Vec<PidMemory>,
    #[serde(default)]
    pub visible_pids: Vec<i32>,
    pub frontmost_pid: Option<i32>,
    pub own_pid: i32,
    /// `true` for the automatic selection, `false` for the plain candidate list.
    pub auto: bool,
}

#[derive(Debug, Serialize, PartialEq)]
pub struct ReclaimCandidate {
    pub pid: i32,
    pub name: String,
    pub bundle_path: Option<String>,
    pub memory_bytes: u64,
}

/// Below this, an app isn't worth the interruption of quitting it.
const MIN_RECLAIMABLE: u64 = 300 * 1024 * 1024;

pub fn reclaim_candidates(req: &ReclaimRequest) -> Vec<ReclaimCandidate> {
    let memory: std::collections::HashMap<i32, u64> = req.memory.iter().map(|m| (m.pid, m.bytes)).collect();
    let visible: std::collections::HashSet<i32> = req.visible_pids.iter().copied().collect();
    let mut out: Vec<ReclaimCandidate> = req
        .apps
        .iter()
        .filter(|a| a.is_regular && a.pid != req.own_pid)
        .filter_map(|a| {
            let m = *memory.get(&a.pid)?;
            (m > 0).then(|| ReclaimCandidate { pid: a.pid, name: a.name.clone(), bundle_path: a.bundle_path.clone(), memory_bytes: m })
        })
        .collect();
    out.sort_by_key(|a| std::cmp::Reverse(a.memory_bytes));
    if req.auto {
        out.retain(|c| Some(c.pid) != req.frontmost_pid && !visible.contains(&c.pid) && c.memory_bytes >= MIN_RECLAIMABLE);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn system_stats_are_sane() {
        let _ = system_stats();
        std::thread::sleep(std::time::Duration::from_millis(200));
        let s = system_stats();
        assert!(s.memory_total_bytes > 1 << 30);
        assert!(s.memory_used_bytes > 0 && s.memory_used_fraction <= 1.5);
        assert!((0.0..=1.0).contains(&s.cpu_usage));
        assert!(s.disk_total_bytes > 0 && s.disk_free_bytes <= s.disk_total_bytes);
    }

    #[test]
    fn process_samples_include_this_process() {
        let me = std::process::id() as i32;
        let _ = process_samples();
        std::thread::sleep(std::time::Duration::from_millis(100));
        let list = process_samples();
        let mine = list.iter().find(|p| p.pid == me).expect("own process listed");
        assert!(mine.memory_bytes > 0);
        assert!(list.windows(2).all(|w| w[0].memory_bytes >= w[1].memory_bytes));
    }

    #[test]
    fn termination_policy() {
        assert!(protection_reason(1, "launchd", 500).is_some());
        assert!(protection_reason(500, "Spruce", 500).is_some());
        assert!(protection_reason(300, "WindowServer", 500).is_some());
        assert!(protection_reason(300, "Safari", 500).is_none());
    }

    #[test]
    fn signal_probe_distinguishes_missing_and_alive() {
        assert_eq!(signal(std::process::id() as i32, SignalKind::Probe), "ok");
        assert_eq!(signal(0x7fff_fff0, SignalKind::Probe), "no_longer_running");
    }

    #[test]
    fn auto_reclaim_skips_frontmost_visible_small_and_self() {
        let gb = 1u64 << 30;
        let app = |pid, name: &str| RunningApp { pid, name: name.into(), bundle_path: None, is_regular: true };
        let req = ReclaimRequest {
            apps: vec![app(1, "Front"), app(2, "Visible"), app(3, "Small"), app(4, "Idle"), app(5, "Self")],
            memory: [(1, gb), (2, gb), (3, 10 << 20), (4, 2 * gb), (5, gb)].into_iter().map(|(pid, bytes)| PidMemory { pid, bytes }).collect(),
            visible_pids: vec![2],
            frontmost_pid: Some(1),
            own_pid: 5,
            auto: true,
        };
        let c = reclaim_candidates(&req);
        assert_eq!(c.iter().map(|c| c.pid).collect::<Vec<_>>(), vec![4]);
        let all = reclaim_candidates(&ReclaimRequest { auto: false, ..req });
        assert_eq!(all.len(), 4);
    }
}
