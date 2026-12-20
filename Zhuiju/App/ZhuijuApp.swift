import SwiftUI

@main
struct ZhuijuApp: App {
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .preferredColorScheme(settings.theme.colorScheme)
                .tint(AppColor.accent)
        }
    }
}