//! Thread-pool policy. Scans are IO-bound and parallel `stat` is syscall-heavy, so using
//! every core mostly burns CPU for little wall-clock gain. Cap the pool, and run its workers
//! at utility QoS so macOS schedules them on efficiency cores and keeps the UI smooth.
//! `RAYON_NUM_THREADS` still overrides the size.

use std::sync::Once;

static INIT: Once = Once::new();

pub fn init() {
    INIT.call_once(|| {
        if std::env::var_os("RAYON_NUM_THREADS").is_some() {
            return;
        }
        let cores = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4);
        let threads = (cores / 2).clamp(2, 8);
        let _ = rayon::ThreadPoolBuilder::new()
            .num_threads(threads)
            .start_handler(|_| unsafe {
                libc::pthread_set_qos_class_self_np(libc::qos_class_t::QOS_CLASS_UTILITY, 0);
            })
            .build_global();
    });
}
