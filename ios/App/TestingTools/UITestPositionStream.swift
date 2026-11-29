#if DEBUG
import Foundation

// The E2E tests of the pocket wait until the position stream of the app gives no more positions: the app ended it
// (off screen, with no Live Activity to follow), or iOS stopped it, as iOS does about 10 s after an app that keeps
// it leaves the screen (`insufficientlyInUse`). A test then knows that only the keeper of the background, or
// nothing, gives the app positions, with no wait for a time.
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
