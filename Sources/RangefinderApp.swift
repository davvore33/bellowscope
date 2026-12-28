import SwiftUI

@main
struct RangefinderApp: App {
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    init() {
        DiagnosticsReporter.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .fullScreenCover(isPresented: .init(
                    get: { !hasCompletedOnboarding },
                    set: { isPresented in hasCompletedOnboarding = !isPresented }
                )) {
                    OnboardingView { hasCompletedOnboarding = true }
                }
        }
    }
}
