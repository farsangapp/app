import Testing

@testable import FarsangCore

struct RecordingAuthorizationTests {
    @Test(arguments: [
        (PermissionStatus.notDetermined, PermissionStatus.notDetermined, RecordingReadiness.needsRequest),
        (.notDetermined, .granted, .needsRequest),
        (.notDetermined, .denied, .needsRequest),
        (.granted, .notDetermined, .needsRequest),
        (.granted, .granted, .ready),
        (.granted, .denied, .readyWithoutRoute),
        (.denied, .notDetermined, .healthDenied),
        (.denied, .granted, .healthDenied),
        (.denied, .denied, .healthDenied)
    ])
    func readinessFollowsBothPermissions(
        health: PermissionStatus, location: PermissionStatus, expected: RecordingReadiness
    ) {
        #expect(RecordingAuthorization(health: health, location: location).readiness == expected)
    }

    @Test func onlyReadyStatesCanRecord() {
        #expect(RecordingReadiness.ready.canRecord)
        #expect(RecordingReadiness.readyWithoutRoute.canRecord)
        #expect(!RecordingReadiness.needsRequest.canRecord)
        #expect(!RecordingReadiness.healthDenied.canRecord)
    }
}
