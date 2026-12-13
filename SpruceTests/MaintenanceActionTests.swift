import Testing
@testable import Spruce

struct MaintenanceActionTests {
    @Test func rootOnlyActionsRouteThroughPrivilegedHelper() {
        #expect(MaintenanceAction.rebuildSpotlight.privilegedAction == .rebuildSpotlight)
        #expect(MaintenanceAction.flushDNSCache.privilegedAction == .flushDNSCache)
        #expect(MaintenanceAction.thinSnapshots.privilegedAction == .thinLocalSnapshots)
    }

    @Test func userSessionActionsRemainUnprivileged() {
        #expect(MaintenanceAction.restartFinder.privilegedAction == nil)
        #expect(MaintenanceAction.restartDock.privilegedAction == nil)
    }
}
