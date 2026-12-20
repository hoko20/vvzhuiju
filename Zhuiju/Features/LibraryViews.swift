import SwiftUI

struct DownloadsView: View {
    @ObservedObject private var store = DownloadStore.shared
    @State private var playing: DownloadItem?

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            if store.items.isEmpty {
                EmptyHint(text: "还没有下载任务。在详情页长按某一集即可下载。", icon: "arrow.down.circle")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.items) { item in
                            row(item)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("下载管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.items.contains(where: { $0.state == .done }) {
                Button("清空已完成") { store.clearDone() }
                    .font(.system(size: 12))
            }
        }
        .fullScreenCover(item: $playing) { item in
            SimplePlayerView(url: item.filePath, title: "\(item.dramaName) \(item.episodeLabel)")
        }
    }

    private func row(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.dramaName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppColor.text)
                        .lineLimit(1)
                    Text("\(item.episodeLabel) · \(item.kind == "hls" ? "HLS" : "MP4")")
                        .font(.system(size: 10))
                        .foregroundStyle(AppColor.sub)
                }
                Spacer()
                Text(item.state.title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(stateColor(item.state))
            }

            if item.state == .downloading || item.state == .paused || item.state == .waiting {
                ProgressView(value: item.progress)
                    .tint(AppColor.accent)
                HStack {
                    Text(item.sizeText)
                        .font(.system(size: 10))
                        .foregroundStyle(AppColor.sub)
                    Spacer()
                    Text("\(Int(item.progress * 100))%")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppColor.sub)
                }
            }

            if !item.error.isEmpty {
                Text(item.error)
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.bad)
            }

            HStack(spacing: 8) {
                if item.state == .done {
                    Button("播放") { playing = item }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(AppColor.accent, in: Capsule())
                } else if item.state == .downloading || item.state == .waiting {
                    Button("暂停") { store.pause(item) }
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AppColor.cardHi, in: Capsule())
                } else {
                    Button("继续") { store.resume(item) }
                        .font(.system(size: 12))
                        .foregroundStyle(AppColor.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AppColor.cardHi, in: Capsule())
                }
                Button("删除", role: .destructive) { store.remove(item) }
                    .font(.system(size: 12))
                    .foregroundStyle(AppColor.bad)
                Spacer()
                Text(item.createdAt.formatted(date: .numeric, time: .shortened))
                    .font(.system(size: 9))
                    .foregroundStyle(AppColor.sub.opacity(0.7))
            }
        }
        .padding(12)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func stateColor(_ s: DownloadState) -> Color {
        switch s {
        case .done: return AppColor.ok
        case .failed: return AppColor.bad
        case .downloading: return AppColor.accent
        default: return AppColor.sub
        }
    }
}

struct FavoritesView: View {
    @ObservedObject private var store = FavoritesStore.shared

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            if store.items.isEmpty {
                EmptyHint(text: "还没有收藏。详情页点「收藏」就会出现在这里。", icon: "heart")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108, maximum: 150), spacing: 12, alignment: .top)],
                              spacing: 14) {
                        ForEach(store.items) { d in
                            NavigationLink {
                                DetailView(drama: d)
                            } label: {
                                PosterBody(drama: d)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("取消收藏", role: .destructive) { store.remove(d) }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("收藏")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.items.isEmpty {
                Button("清空") { store.clear() }
                    .font(.system(size: 12))
            }
        }
    }
}

struct HistoryView: View {
    @ObservedObject private var store = HistoryStore.shared

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            if store.items.isEmpty {
                EmptyHint(text: "还没有观看记录", icon: "clock")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.items) { entry in
                            NavigationLink {
                                DetailView(drama: entry.drama)
                            } label: {
                                HStack(spacing: 12) {
                                    RemoteImage(url: entry.drama.pic)
                                        .frame(width: 46, height: 66)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.drama.name)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(AppColor.text)
                                            .lineLimit(1)
                                        Text(entry.episodeLabel)
                                            .font(.system(size: 10))
                                            .foregroundStyle(AppColor.sub)
                                        ProgressView(value: entry.progress)
                                            .tint(AppColor.accent)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(AppColor.sub)
                                }
                                .padding(8)
                                .background(AppColor.card, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("删除这条记录", role: .destructive) { store.remove(entry) }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("最近观看")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.items.isEmpty {
                Button("清空") { store.clear() }
                    .font(.system(size: 12))
            }
        }
    }
}