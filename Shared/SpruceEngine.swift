import Foundation

/// The single door from Swift into the Rust engine (`SpruceCore`). Swift owns the UI and
/// Apple-framework glue; every scan, file operation and system sample goes through here.
///
/// Calls are JSON in / JSON out over the C ABI in `spruce_core.h`. Keys are snake_case on the
/// Rust side and camelCase in Swift; the coders below translate.
nonisolated enum SpruceEngine {
    struct Failure: LocalizedError, Sendable {
        let message: String
        var errorDescription: String? { message }
    }

    /// Cancels a running engine job from any thread.
    final class Cancel: @unchecked Sendable {
        fileprivate let raw: OpaquePointer?

        init() { raw = spruce_cancel_new() }
        func cancel() { spruce_cancel_set(raw) }
        deinit { spruce_cancel_free(raw) }
    }

    struct NoArgs: Encodable, Sendable {}

    private struct Envelope<T: Decodable>: Decodable {
        let result: Result<T, Failure>

        private enum Keys: String, CodingKey { case ok, error }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            if let message = try container.decodeIfPresent(String.self, forKey: .error) {
                result = .failure(Failure(message: message))
            } else {
                result = .success(try container.decode(T.self, forKey: .ok))
            }
        }
    }

    /// Synchronous call; blocks the calling thread for the duration of the job, so use
    /// `run` from async code and keep this for instant methods.
    static func call<T: Decodable, A: Encodable>(_ method: String, _ args: A, cancel: Cancel? = nil) throws -> T {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let json = String(decoding: try encoder.encode(args), as: UTF8.self)

        #if DEBUG
        if DemoData.isEnabled, let demo = DemoData.reply(to: method, argsJSON: json) {
            let demoDecoder = JSONDecoder()
            demoDecoder.keyDecodingStrategy = .convertFromSnakeCase
            return try demoDecoder.decode(Envelope<T>.self, from: demo).result.get()
        }
        #endif

        guard let raw = spruce_call(method, json, cancel?.raw) else {
            throw Failure(message: "The engine returned no result for \(method).")
        }
        defer { spruce_string_free(raw) }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope = try decoder.decode(Envelope<T>.self, from: Data(bytes: raw, count: strlen(raw)))
        return try envelope.result.get()
    }

    static func call<T: Decodable>(_ method: String, cancel: Cancel? = nil) throws -> T {
        try call(method, NoArgs(), cancel: cancel)
    }

    /// Runs a job off the caller's actor. Cancelling the surrounding Task stops the job.
    static func run<T: Decodable & Sendable, A: Encodable & Sendable>(
        _ method: String,
        _ args: A,
        priority: TaskPriority = .userInitiated
    ) async throws -> T {
        let token = Cancel()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: priority) {
                try call(method, args, cancel: token)
            }.value
        } onCancel: {
            token.cancel()
        }
    }

    static func run<T: Decodable & Sendable>(_ method: String, priority: TaskPriority = .userInitiated) async throws -> T {
        try await run(method, NoArgs(), priority: priority)
    }

    /// Path-only argument shared by many methods.
    struct PathArg: Encodable, Sendable {
        let path: String
    }
}
