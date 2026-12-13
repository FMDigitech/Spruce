import Foundation

/// XPC shell for the privileged helper. All of the actual work — validating every path
/// against the helper allow-list, staging, restoring, deleting and the fixed maintenance
/// commands — runs in the Rust engine (`SpruceCore/src/helper.rs`). The request and
/// response documents are the same JSON the app already sends, passed through untouched.
final class HelperService: NSObject, HelperXPCProtocol {
    func moveToPrivilegedTrash(requestData: Data, reply: @escaping (Data) -> Void) {
        reply(forward("helper.move", requestData))
    }

    func restore(requestData: Data, reply: @escaping (Data) -> Void) {
        reply(forward("helper.restore", requestData))
    }

    func deletePermanently(requestData: Data, reply: @escaping (Data) -> Void) {
        reply(forward("helper.delete", requestData))
    }

    func runMaintenance(requestData: Data, reply: @escaping (Data) -> Void) {
        reply(forward("helper.maintenance", requestData))
    }

    func ping(reply: @escaping (String) -> Void) {
        reply("ok")
    }

    private func forward(_ method: String, _ request: Data) -> Data {
        guard let raw = spruce_helper_call(method, String(decoding: request, as: UTF8.self)) else {
            return Data()
        }
        defer { spruce_string_free(raw) }
        return Data(bytes: raw, count: strlen(raw))
    }
}
