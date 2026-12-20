import SwiftUI

struct LiveView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                Text("直播频道准备中")
                    .foregroundStyle(AppColor.sub)
            }
            .navigationTitle("直播")
        }
    }
}
