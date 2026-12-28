import Testing
@testable import Dicta

@Suite struct PermissionTests {
    @Test func olderVersionsAlwaysShowAllPermissions() {
        #expect(Permission.needed(states: [:], accessibilityIsOverride: false) == Permission.allCases)
        #expect(Permission.needed(
            states: [.accessibility: .granted, .inputMonitoring: .granted],
            accessibilityIsOverride: false
        ) == Permission.allCases)
    }

    @Test func inputMonitoringShowsOnlyIfTheOverrideDidNotIncludeIt() {
        #expect(!Permission.needed(states: [:], accessibilityIsOverride: true).contains(.inputMonitoring))
        #expect(!Permission.needed(
            states: [.accessibility: .granted, .inputMonitoring: .granted],
            accessibilityIsOverride: true
        ).contains(.inputMonitoring))
        #expect(Permission.needed(
            states: [.accessibility: .granted, .inputMonitoring: .notDetermined],
            accessibilityIsOverride: true
        ).contains(.inputMonitoring))
    }
}
