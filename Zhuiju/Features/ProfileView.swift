import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @ObservedObject private var registry = SourceRegistry.shared
    @ObservedObject private var downloads = DownloadStore.shared
    @ObservedObject private var favorites = FavoritesStore.shared
    @ObservedObject private var history = HistoryStore.shared
    @EnvironmentObject private var settings: AppSettings

    @State private var showImporter = false
    @State private var alert: String?
    @State private var showAbout = false
    @State private var showClear = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        profileHeader
                        stats
                        sectionCard {
                            navRow("下载管理", icon: "arrow.down.circle", sub: "\(downloads.items.count) 个任务") {
                                DownloadsView()
                            }
                            divider
                            navRow("收藏", icon: "heart", sub: "\(favorites.items.count) 部在追") {
                                FavoritesView()
                            }
                            divider
                            navRow("最近观看", icon: "clock.arrow.circlepath", sub: "\(history.items.count) 条记录") {
                                HistoryView()
                            }
                        }
                        sectionCard {
                            navRow("数据源", icon: "antenna.radiowaves.left.and.right",
                                   sub: registry.current?.name ?? "未选择") {
                                SourceManageView()
                            }
                            divider
                            refreshRow
                            divider
                            actionRow("导入源配置", icon: "square.and.arrow.down",
                                      sub: "支持 sites[] 订阅 JSON") {
                                showImporter = true
                            }
                        }
                        sectionCard {
                            navRow("诊断日志", icon: "doc.text.magnifyingglass", sub: "排查问题时复制给我") {
                                LogView()
                            }
                            divider
                            themeRow
                            divider
                            actionRow("清空观看记录", icon: "trash", sub: "只清本机记录，不影响收藏") {
                                showClear = true
                            }
                            divider
                            actionRow("关于", icon: "info.circle", sub: AppInfo.version) {
                                showAbout = true
                            }
                        }
                        Text("本 App 不提供、不存储任何视频内容，仅聚合公开的第三方接口。")
                            .font(.system(size: 10))
                            .foregroundStyle(AppColor.sub.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                            .padding(.top, 8)
                    }
                    .padding(16)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                handleImport(result)
            }
            .alert("提示", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
                Button("知道了", role: .cancel) { alert = nil }
            } message: {
                Text(alert ?? "")
            }
            .confirmationDialog("清空全部观看记录？", isPresented: $showClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    history.clear()
                    alert = "已清空观看记录"
                }
            }
            .sheet(isPresented: $showAbout) {
                AboutView()
            }
        }
    }

    private var profileHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [AppColor.accent, AppColor.accentSoft],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 66, height: 66)
            .shadow(color: AppColor.accent.opacity(0.35), radius: 12, y: 5)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("追剧")
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundStyle(AppColor.text)
                    Text(AppInfo.version)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppColor.sub)
                }
                Text("多源聚合 · 无广告 · 数据只在本机")
                    .font(.system(size: 11))
                    .foregroundStyle(AppColor.sub)
            }
            Spacer()
        }
        .padding(.top, 6)
    }

    private var stats: some View {
        HStack(spacing: 10) {
            statItem("\(downloads.items.count)", "下载")
            statItem("\(favorites.items.count)", "收藏")
            statItem("\(history.items.count)", "观看")
            statItem("\(registry.sources.count)", "源")
        }
    }

    private func statItem(_ value: String, _ title: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(AppColor.text)
                .monospacedDigit()
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(AppColor.sub)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func sectionCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private var divider: some View {
        Divider().overlay(AppColor.line).padding(.leading, 48)
    }

    private func navRow<Destination: View>(_ title: String, icon: String, sub: String,
                                           @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            rowBody(title, icon: icon, sub: sub, trailing: "chevron.right")
        }
        .buttonStyle(.plain)
    }

    private func actionRow(_ title: String, icon: String, sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            rowBody(title, icon: icon, sub: sub, trailing: nil)
        }
        .buttonStyle(.plain)
    }

    private func rowBody(_ title: String, icon: String, sub: String, trailing: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AppColor.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14)).foregroundStyle(AppColor.text)
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 10)).foregroundStyle(AppColor.sub).lineLimit(1)
                }
            }
            Spacer()
            if let trailing {
                Image(systemName: trailing)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppColor.sub.opacity(0.7))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
    }

    private var refreshRow: some View {
        Button {
            Task { await registry.refresh() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppColor.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("刷新源配置").font(.system(size: 14)).foregroundStyle(AppColor.text)
                    Text(registry.isRefreshing ? "刷新中…" : registry.status)
                        .font(.system(size: 10))
                        .foregroundStyle(AppColor.sub)
                        .lineLimit(1)
                }
                Spacer()
                if registry.isRefreshing { ProgressView().scaleEffect(0.7) }
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
        }
        .buttonStyle(.plain)
        .disabled(registry.isRefreshing)
    }

    private var themeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AppColor.accent)
                .frame(width: 24)
            Text("外观").font(.system(size: 14)).foregroundStyle(AppColor.text)
            Spacer()
            Picker("外观", selection: Binding(
                get: { settings.theme },
                set: { settings.theme = $0 }
            )) {
                ForEach(AppTheme.allCases) { t in
                    Text(t.title).tag(t)
                }
            }
            .pickerStyle(.menu)
            .tint(AppColor.sub)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let summary = try registry.importSites(text)
            alert = summary.message
        } catch {
            alert = "导入失败：\(error.localizedDescription)"
        }
    }
}