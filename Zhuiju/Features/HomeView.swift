import SwiftUI

struct HomeView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                VStack(spacing: 10) {
                    Text("追剧")
                        .font(.largeTitle.bold())
                        .foregroundStyle(AppColor.text)
                    Text("正在搭建数据源…")
                        .font(.footnote)
                        .foregroundStyle(AppColor.sub)
                }
            }
            .navigationTitle("首页")
        }
    }
}