import Foundation

/// Must match the `MachServices` key in the embedded launchd plist, and the plist's own
/// filename/Label (fmdigitech.Spruce.Helper[.plist]).
let helperMachServiceName = "fmdigitech.Spruce.Helper"

/// Every method takes/returns JSON-encoded Codable payloads rather than NSSecureCoding
/// types — the simplest robust way to share plain Swift structs across an NSXPCConnection.
@objc protocol HelperXPCProtocol {
    /// Re-validates and moves the given paths into the helper's privileged staging area.
    func moveToPrivilegedTrash(requestData: Data, reply: @escaping (Data) -> Void)

    /// Restores previously staged items back to their original paths.
    func restore(requestData: Data, reply: @escaping (Data) -> Void)

    /// Permanently deletes previously staged items.
    func deletePermanently(requestData: Data, reply: @escaping (Data) -> Void)

    /// Runs one of the fixed, argument-free maintenance actions defined in Shared.
    func runMaintenance(requestData: Data, reply: @escaping (Data) -> Void)

    func ping(reply: @escaping (String) -> Void)
}
