import SwiftUI

struct LivePlayRequest: Identifiable {
    let id = UUID()
    var channel: LiveChannel
    var line: LiveLine
}

struct LiveView: View {
    @ObservedObject private var live = LiveLibrary.shared

    @State private var section = "全部"
    @State private var keyword = ""
    @State private var play: LivePlayRequest?
    @State private var pickerChannel: LiveChannel?
    @State private var alert: String?

    private var list: [LiveChannel] {
        let base = live.search(keyword)
        if keyword.trimmingCharacters(in: .whitespaces).isEmpty {
            return section == "全部" ? base : base.filter { $0.section == section }
        }
        return base
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    searchBar
                    sectionBar
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(list) { ch in
                                channelRow(ch)
                            }
                            if list.isEmpty {
                                EmptyHint(text: "没有找到频道", icon: "tv")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $play) { req in
                SimplePlayerView(url: req.line.url, title: req.channel.name,
                                 headers: req.line.ua.isEmpty ? [:] : ["User-Agent": req.line.ua])
            }
            .confirmationDialog("选择线路", isPresented: Binding(
                get: { pickerChannel != nil },
                set: { if !$0 { pickerChannel = nil } }
            ), titleVisibility: .visible) {
                if let ch = pickerChannel {
                    let lines = ch.playableLines
                    ForEach(lines.indices, id: \.self) { idx in
                        Button("线路 \(idx + 1)") {
                            play = LivePlayRequest(channel: ch, line: lines[idx])
                            pickerChannel = nil
                        }
                    }
                }
            }
            .alert("提示", isPresented: Binding(
                get: { alert != nil },
                set: { if !$0 { alert = nil } }
            )) {
                Button("知道了", role: .cancel) { alert = nil }
            } message: {
                Text(alert ?? "")
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("直播")
                .font(.system(size: 26, weight: .heavy))
                .foregroundStyle(AppColor.text)
            Text("\(live.channels.count) 个频道")
                .font(.system(size: 10))
                .foregroundStyle(AppColor.sub)
                .padding(.top, 6)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(AppColor.sub)
            TextField("搜索频道", text: $keyword)
                .font(.system(size: 13))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppColor.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var sectionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChipButton(title: "全部", selected: section == "全部") { section = "全部" }
                ForEach(live.sections, id: \.self) { s in
                    ChipButton(title: s, selected: section == s) { section = s }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func channelRow(_ ch: LiveChannel) -> some View {
        Button {
            guard ch.playable else {
                alert = "这个频道的线路是 FLV/RTMP 格式，iOS 播放器不支持；可以试试其他频道。"
                return
            }
            if ch.playableLines.count > 1 {
                pickerChannel = ch
            } else if let line = ch.playableLines.first {
                play = LivePlayRequest(channel: ch, line: line)
            }
        } label: {
            HStack(spacing: 12) {
                RemoteImage(url: ch.logo, contentMode: .fit)
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppColor.line))

                VStack(alignment: .leading, spacing: 3) {
                    Text(ch.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppColor.text)
                        .lineLimit(1)
                    Text(ch.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(AppColor.sub)
                        .lineLimit(1)
                }
                Spacer()
                if ch.lines.count > 1 {
                    Badge(text: "\(ch.lines.count) 线路", color: AppColor.accentSoft)
                }
                Image(systemName: "play.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(ch.playable ? AppColor.accent : AppColor.sub.opacity(0.5))
            }
            .padding(10)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}