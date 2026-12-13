import Foundation

/// Accepts XPC connections only from the main Spruce app, verified by a code-signing
/// requirement (identifier + Team ID) set on the listener itself — per Apple's documented
/// behavior, a connection that doesn't match is rejected automatically before the delegate
/// is even consulted. The helper never executes shell commands or accepts arbitrary
/// commands — only the fixed set of validated file operations in `HelperService`.
final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: HelperXPCProtocol.self)
        newConnection.exportedObject = HelperService()
        newConnection.resume()
        return true
    }
}

let delegate = HelperDelegate()
let listener = NSXPCListener(machServiceName: helperMachServiceName)
listener.setConnectionCodeSigningRequirement(
    "identifier \"fmdigitech.Spruce\" and anchor apple generic and certificate leaf[subject.OU] = \"48W4Z4X56T\""
)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
