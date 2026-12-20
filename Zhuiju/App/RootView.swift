import SwiftUI

struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var tab: RootTab = .home

    var body: some View {
        TabView(selection: $tab) {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }
                .tag(RootTab.home)

            LiveView()
                .tabItem { Label("直播", systemImage: "tv.fill") }
                .tag(RootTab.live)

            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
                .tag(RootTab.profile)
        }
    }
}

enum RootTab: Hashable {
    case home, live, profile
}