import Testing
@testable import Spruce

struct ProcessTerminationPolicyTests {
    @Test func blocksCurrentSpruceProcess() {
        let sample = ProcessSample(pid: 42, name: "Spruce", memoryBytes: 1, cpuFraction: 0)

        #expect(ProcessTerminationPolicy.protectionReason(for: sample, currentPID: 42) != nil)
    }

    @Test func blocksCriticalMacOSProcesses() {
        for name in ["kernel_task", "launchd", "WindowServer", "loginwindow", "SystemUIServer"] {
            let sample = ProcessSample(pid: 99, name: name, memoryBytes: 1, cpuFraction: 0)
            #expect(ProcessTerminationPolicy.protectionReason(for: sample, currentPID: 42) != nil)
        }
    }

    @Test func allowsOrdinaryUserProcesses() {
        let sample = ProcessSample(pid: 99, name: "Example App", memoryBytes: 1, cpuFraction: 0)

        #expect(ProcessTerminationPolicy.protectionReason(for: sample, currentPID: 42) == nil)
    }
}
