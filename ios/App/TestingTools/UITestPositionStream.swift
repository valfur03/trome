#if DEBUG
import Foundation

// The E2E tests of the background wait until the app has ended its position stream (off screen, with no Live
// Activity to follow), so that no position of the stream reaches it after that, with no wait for a time.
enum UITestPositionStream {
    static let stoppedSignal = "TROME.UITests.location.streamStopped"

    static func postStopped() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(stoppedSignal as CFString),
            nil,
            nil,
            true
        )
    }
}
#endif
