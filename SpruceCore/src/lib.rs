//! Spruce engine: everything that touches the filesystem, processes or system counters.
//! Swift owns the UI, app state and Apple-framework glue; this crate owns the work.

pub mod api;
pub mod catalog;
pub mod devtools;
pub mod dupes;
pub mod exclusions;
pub mod ffi;
pub mod helper;
pub mod homebrew;
pub mod junk;
pub mod leftovers;
pub mod maintenance;
pub mod monitor;
pub mod optimization;
pub mod orphans;
pub mod pool;
pub mod privacy;
pub mod removal;
pub mod safety;
pub mod scan;
pub mod shredder;
pub mod slimming;
pub mod space;
pub mod storage;
pub mod trash_watch;
pub mod updates;
pub mod util;
