import SwiftUI

@main
struct WristLineApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Without an active session, files received in the background are not delivered.
        _ = WatchReceiver.shared

        // SwiftUI can't set the font of large titles.
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: DisplayFont.uiFont(size: 36)]
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(.dark)
        }
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            Tab("Sessions", systemImage: "flag.checkered") {
                HomeView()
            }
            Tab("Progress", systemImage: "chart.line.uptrend.xyaxis") {
                TrendsView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(Palette.accent)
    }
}

/// Only used to lock the app in portrait.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .portrait
    }
}
