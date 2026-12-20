import SwiftUI
import UIKit

struct LogView: View {
    @ObservedObject private var log = AppLog.shared
    @State private var copied = false

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            if log.entries.isEmpty {
                EmptyHint(text: "暂无日志", icon: "doc.text")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(log.entries.reversed()) { e in
                            HStack(alignment: .top, spacing: 6) {
                                Text(e.level)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(color(e.level))
                                    .frame(width: 12)
                                Text(e.line)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(AppColor.text.opacity(0.85))
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .navigationTitle("诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(copied ? "已复制" : "复制全部") {
                    UIPasteboard.general.string = log.allText()
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        await MainActor.run { copied = false }
                    }
                }
                Button("清空") { log.clear() }
            }
        }
    }

    private func color(_ level: String) -> Color {
        switch level {
        case "E": return AppColor.bad
        case "W": return AppColor.warn
        default: return AppColor.ok
        }
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(LinearGradient(colors: [AppColor.accent, AppColor.accentSoft],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                            Image(systemName: "play.tv.fill")
                                .font(.system(size: 38, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 88, height: 88)

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("追剧").font(.system(size: 24, weight: .heavy))
                            Text(AppInfo.version).font(.system(size: 11)).foregroundStyle(AppColor.sub)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("这是一个 iOS 26 的多源影视聚合播放器：片源配置与 4K追剧 的 config/plugins 完全兼容，App 本身不含任何视频内容。")
                            Text("· 首页 / 搜索 / 详情多线路 / 选集 / 倍速手势 / 弹幕")
                            Text("· 直播频道、收藏、观看记录、下载管理")
                            Text("· 源配置在线更新，也可自己加 MacCMS 采集站")
                            Text("· 所有数据只存在本机，没有账号体系")
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 16))

                        Text("代码仅供技术学习与交流，请勿用于商业用途。")
                            .font(.system(size: 10))
                            .foregroundStyle(AppColor.sub.opacity(0.7))
                    }
                    .padding(20)
                }
            }
            .navigationTitle("关于")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}