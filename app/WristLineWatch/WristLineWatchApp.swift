import SwiftUI
import WatchKit
import HealthKit

/// HealthKit is only used to wake the Watch app, recording starts from the iPhone command.
@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// The iPhone launches the app with `startWatchApp`. The view model is created right away so its callbacks are set, then the command is read from the application context.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        _ = RecordingViewModel.shared
        PhoneTransfer.shared.processReceivedApplicationContextNow()
    }
}

@main
struct WristLineWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self)
    private var appDelegate

    var body: some Scene {
        WindowGroup { RecordingView() }
    }
}
