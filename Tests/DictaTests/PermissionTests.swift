import Testing
@testable import Dicta

@Suite struct PermissionTests {
    @Test func olderVersionsAlwaysShowAllPermissions() {
        #expect(Permission.needed(granted: [], accessibilityIsOverride: false) == Permission.allCases)
        #expect(Permission.needed(
            granted: [.accessibility, .inputMonitoring],
            accessibilityIsOverride: false
        ) == Permission.allCases)
    }

    @Test func inputMonitoringShowsOnlyIfTheOverrideDidNotIncludeIt() {
        #expect(!Permission.needed(granted: [], accessibilityIsOverride: true).contains(.inputMonitoring))
        #expect(!Permission.needed(
            granted: [.accessibility, .inputMonitoring],
            accessibilityIsOverride: true
        ).contains(.inputMonitoring))
        #expect(Permission.needed(
            granted: [.accessibility],
            accessibilityIsOverride: true
        ).contains(.inputMonitoring))
    }
}
