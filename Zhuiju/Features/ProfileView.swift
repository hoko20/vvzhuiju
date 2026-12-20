import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                VStack(spacing: 6) {
                    Text("追剧").font(.title2.bold())
                    Text(AppInfo.version).font(.caption).foregroundStyle(AppColor.sub)
                }
                .foregroundStyle(AppColor.text)
            }
            .navigationTitle("我的")
        }
    }
}
