// Proves Swift can call the Rust engine through include/spruce_core.h.
//   swiftc -O -import-objc-header include/spruce_core.h bench/ffi_smoke.swift \
//     target/release/libspruce_core.a -o bench/out/ffi_smoke && bench/out/ffi_smoke ~/Desktop
import Foundation

func call(_ method: String, _ args: String, cancel: OpaquePointer? = nil) -> String {
    guard let raw = spruce_call(method, args, cancel) else { return "{\"error\":\"nil\"}" }
    defer { spruce_string_free(raw) }
    return String(cString: raw)
}

let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSHomeDirectory()
print("version:", call("engine.version", "{}"))
print("blocked /System:", call("safety.is_blocked", "{\"path\":\"/System\"}"))
let cancel = spruce_cancel_new()
defer { spruce_cancel_free(cancel) }
let dupes = call("duplicates.scan", "{\"roots\":[\"\(folder)\"],\"max_groups\":3}", cancel: cancel)
print("duplicates reply bytes:", dupes.utf8.count)
