#if WAKE_LOG
import CoreLocation
import TROMECore
import UIKit

/// The location session of the test switch of a walk build (`HeldSessionArm`): a `CLBackgroundActivitySession` with no
/// position asked, the lightest way that Core Location gives to keep an app in use in the background (iOS 17).
/// iOS shows its location indicator while the app is in the background. At a launch that iOS made in the background,
/// the app creates it again at once to join the session of the previous process, as Apple's engineers ask; it never
/// lets it go when the app ends, as that is a cause of an app that iOS does not bring back.
@MainActor
final class CoreLocationHeldSession: HeldLocationSession {
    private var session: CLBackgroundActivitySession?

    func hold() {
        if session == nil {
            session = CLBackgroundActivitySession()
        }
    }

    func release() {
        session?.invalidate()
        session = nil
    }

    /// The test switch that holds the session (`ios/guide/testing-tools.md`), made by the composition root in the
    /// init of the app, so that a launch that iOS made in the background holds the session again at once, as Apple
    /// asks. It hears when iOS ends the app, for the seconds from a swipe.
    static func makeArm(wakeLog: WakeLog?) -> HeldSessionArm {
        let arm = HeldSessionArm(
            storage: UserDefaults.standard, session: CoreLocationHeldSession(), wakeLog: wakeLog, install: install()
        )
        arm.launch()
        NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak arm] _ in
            MainActor.assumeIsolated {
                arm?.appWillTerminate()
            }
        }
        return arm
    }

    /// This install of the app: iOS puts each install and each update in a new folder, so its path changes with
    /// them; the build number and commit are added for an install that would keep it.
    static func install(bundle: Bundle = .main) -> String {
        let build = AppBuild(infoDictionary: bundle.infoDictionary)
        return [bundle.bundleURL.path, build.number ?? "", build.commit ?? ""].joined(separator: " ")
    }
}
#endif
