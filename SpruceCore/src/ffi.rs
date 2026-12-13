//! C ABI consumed by Swift. Four functions plus a cancel token; everything else goes through
//! `spruce_call`. Strings returned must be released with `spruce_string_free`.

use crate::api;
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, Ordering};

/// Opaque cancellation flag shared between Swift and a running job.
pub struct SpruceCancel(AtomicBool);

#[unsafe(no_mangle)]
pub extern "C" fn spruce_cancel_new() -> *mut SpruceCancel {
    Box::into_raw(Box::new(SpruceCancel(AtomicBool::new(false))))
}

/// # Safety
/// `token` must come from `spruce_cancel_new` and not have been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn spruce_cancel_set(token: *const SpruceCancel) {
    // SAFETY: caller guarantees `token` is null or a live token.
    if let Some(t) = unsafe { token.as_ref() } {
        t.0.store(true, Ordering::Relaxed);
    }
}

/// # Safety
/// `token` must come from `spruce_cancel_new`; no job may still be using it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn spruce_cancel_free(token: *mut SpruceCancel) {
    if !token.is_null() {
        // SAFETY: non-null and, per the contract, produced by `Box::into_raw` and freed once.
        drop(unsafe { Box::from_raw(token) });
    }
}

fn to_c(s: String) -> *mut c_char {
    CString::new(s).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `p` must be null or a valid NUL-terminated string that outlives `'a`.
unsafe fn text<'a>(p: *const c_char) -> Option<&'a str> {
    // SAFETY: forwarded from this function's contract.
    if p.is_null() { None } else { unsafe { CStr::from_ptr(p) }.to_str().ok() }
}

/// Runs `method` with JSON `args`. Returns `{"ok": <value>}` or `{"error": "<message>"}`;
/// null only when the arguments are not valid UTF-8 text.
///
/// # Safety
/// `method` and `args_json` must be valid NUL-terminated strings; `cancel` may be null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn spruce_call(method: *const c_char, args_json: *const c_char, cancel: *const SpruceCancel) -> *mut c_char {
    // SAFETY: the caller upholds the string and token contracts above.
    let (Some(method), Some(args_json)) = (unsafe { text(method) }, unsafe { text(args_json) }) else { return std::ptr::null_mut() };
    let fallback = AtomicBool::new(false);
    let flag = unsafe { cancel.as_ref() }.map(|t| &t.0).unwrap_or(&fallback);
    let reply = catch_unwind(AssertUnwindSafe(|| match serde_json::from_str::<Value>(args_json) {
        Ok(a) => match api::call(method, &a, flag) {
            Ok(v) => json!({ "ok": v }),
            Err(e) => json!({ "error": e }),
        },
        Err(e) => json!({ "error": format!("invalid JSON: {e}") }),
    }))
    .unwrap_or_else(|_| json!({ "error": "engine panicked" }));
    to_c(reply.to_string())
}

/// Root-helper entry point (`helper.move|restore|delete|maintenance`). Takes and returns the
/// same JSON documents the XPC protocol carries. Null for an unknown method.
///
/// # Safety
/// `method` and `request_json` must be valid NUL-terminated strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn spruce_helper_call(method: *const c_char, request_json: *const c_char) -> *mut c_char {
    // SAFETY: the caller upholds the string contract above.
    let (Some(method), Some(request)) = (unsafe { text(method) }, unsafe { text(request_json) }) else { return std::ptr::null_mut() };
    catch_unwind(AssertUnwindSafe(|| api::helper_call(method, request.as_bytes())))
        .ok()
        .flatten()
        .map(|bytes| to_c(String::from_utf8_lossy(&bytes).into_owned()))
        .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `s` must be a pointer returned by this library, freed at most once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn spruce_string_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: non-null and, per the contract, from `CString::into_raw` and freed once.
        drop(unsafe { CString::from_raw(s) });
    }
}
