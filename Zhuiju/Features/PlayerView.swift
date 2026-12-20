import SwiftUI
import AVFoundation
import UIKit

struct PlayerView: View {
    let request: PlayRequest

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var registry = SourceRegistry.shared
    @ObservedObject private var history = HistoryStore.shared
    @EnvironmentObject private var settings: AppSettings

    @State private var player: AVPlayer?
    @State private var timeToken: Any?
    @State private var endToken: NSObjectProtocol?
    @State private var isPlaying = false
    @State private var position: Double = 0
    @State private var duration: Double = 0
    @State private var isSeeking = false
    @State private var seekTarget: Double = 0

    @State private var episodeIndex: Int
    @State private var lineID: String
    @State private var speed: Double = 1.0
    @State private var autoplayNext = true
    @State private var resolving = true
    @State private var error: String?
    @State private var autoTries = 0

    @State private var showControls = true
    @State private var showEpisodes = false
    @State private var showLines = false
    @State private var showSpeed = false
    @State private var danmakuOn = true
    @State private var danmaku: [DanmakuItem] = []

    @State private var playURL: String = ""
    @State private var showCast = false
    @State private var hud: String?
    @State private var dragKind: DragKind = .none
    @State private var dragBase: Double = 0
    @State private var dragValue: Double = 0
    @State private var hideTask: Task<Void, Never>?
    @State private var lastSave = Date.distantPast

    init(request: PlayRequest) {
        self.request = request
        _episodeIndex = State(initialValue: request.episodeIndex)
        _lineID = State(initialValue: request.lineID)
    }

    private enum DragKind { case none, seek, vertical }

    private var detail: DramaDetail { request.detail }
    private var lines: [SourceLine] { detail.lines }
    private var line: SourceLine? { lines.first { $0.id == lineID } ?? lines.first }
    private var currentVideo: DramaVideo? {
        guard let line, episodeIndex >= 0, episodeIndex < line.videos.count else { return nil }
        return line.videos[episodeIndex]
    }
    private var source: (any VideoSource)? {
        registry.source(id: request.sourceID) ?? registry.current
    }
    private var isLandscape: Bool {
        UIScreen.main.bounds.width > UIScreen.main.bounds.height
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                PlayerSurface(player: player).ignoresSafeArea()
            }
            if danmakuOn, let player {
                DanmakuOverlay(items: danmaku, player: player, enabled: danmakuOn)
                    .ignoresSafeArea()
                    .padding(.top, 36)
            }

            gestureLayer

            if showControls {
                controls
                    .transition(.opacity)
            }

            if resolving {
                VStack(spacing: 12) {
                    ProgressView().tint(AppColor.accent)
                    Text("正在解析线路…")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(22)
                .glassPanel(corner: 18)
            }

            if let error {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(AppColor.warn)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    HStack(spacing: 12) {
                        Button("重试") { start() }
                            .buttonStyle(.borderedProminent)
                            .tint(AppColor.accent)
                        Button("换条线路") {
                            showLines = true
                            withAnimation { self.error = nil }
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                }
                .padding(22)
                .frame(maxWidth: 320)
                .glassPanel(corner: 20)
            }

            if let hud {
                Text(hud)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.6), in: Capsule())
            }

            if showEpisodes {
                episodePanel
            }
            if showLines {
                linePanel
            }
            if showSpeed {
                speedMenu
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showCast) { CastSheet(url: playURL) }
        .onAppear {
            activateAudio()
            UIApplication.shared.isIdleTimerDisabled = true
            speed = settings.speed
            danmakuOn = settings.danmakuOn
            autoplayNext = settings.autoplayNext
            start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            saveHistory(force: true)
            detach()
        }
    }

    // MARK: - 手势

    private var gestureLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in handleDrag(v) }
                    .onEnded { _ in endDrag() }
            )
            .onTapGesture(count: 2) { togglePlay() }
            .onTapGesture { poke() }
            .onLongPressGesture(minimumDuration: 0.4, maximumDistance: 20, pressing: { pressing in
                guard let player else { return }
                if pressing {
                    if player.rate > 0 { player.rate = 2.0; hud = "2x 快进中" }
                } else {
                    if player.rate > 0 { player.rate = Float(speed) }
                    hud = nil
                }
            }, perform: {})
    }

    private func handleDrag(_ v: DragGesture.Value) {
        if dragKind == .none {
            dragKind = abs(v.translation.width) > abs(v.translation.height) ? .seek : .vertical
            if dragKind == .seek {
                dragBase = position
                seekTarget = position
                isSeeking = true
                poke()
            } else {
                dragBase = 0
                dragValue = 0
            }
        }
        if dragKind == .seek {
            let width = UIScreen.main.bounds.width
            guard duration > 0, width > 0 else { return }
            seekTarget = min(max(0, dragBase + Double(v.translation.width / width) * duration), duration)
            hud = timeText(seekTarget)
        } else {
            let delta = Double(-v.translation.height / 260)
            if v.startLocation.x < UIScreen.main.bounds.width / 2 {
                if dragValue == 0 { dragBase = Double(UIScreen.main.brightness) }
                dragValue = 1
                let target = min(max(0, dragBase + delta), 1)
                UIScreen.main.brightness = CGFloat(target)
                hud = "亮度 \(Int(target * 100))%"
            } else {
                if dragValue == 0 { dragBase = Double(player?.volume ?? 1) }
                dragValue = 1
                let target = Float(min(max(0, dragBase + delta), 1))
                player?.volume = target
                hud = "音量 \(Int(target * 100))%"
            }
        }
    }

    private func endDrag() {
        if dragKind == .seek {
            seek(to: seekTarget)
            isSeeking = false
        }
        dragKind = .none
        dragValue = 0
        hideHUDSoon()
    }

    // MARK: - 控制层

    private var controls: some View {
        VStack {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.drama.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text("\(currentVideo?.epLabel ?? "") · \(line?.name ?? "")")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer()
                if let player, player.rate > 0 {
                    Text("\(String(format: "%.2g", speed))x")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            Spacer()

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(timeText(isSeeking ? seekTarget : position))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .monospacedDigit()
                    Slider(value: Binding(
                        get: { isSeeking ? seekTarget : position },
                        set: { seekTarget = $0 }
                    ), in: 0...max(duration, 1), onEditingChanged: { editing in
                        if editing {
                            isSeeking = true
                            seekTarget = position
                            poke()
                        } else {
                            seek(to: seekTarget)
                            isSeeking = false
                        }
                    })
                    .tint(AppColor.accent)
                    Text(timeText(duration))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .monospacedDigit()
                }

                HStack(spacing: 0) {
                    controlButton(isPlaying ? "pause.fill" : "play.fill", size: 22) { togglePlay() }
                    controlButton("forward.end.fill", size: 16) { playNext() }
                        .disabled((line?.videos.count ?? 0) <= 1)
                    Spacer()
                    controlButton("list.bullet", size: 16) {
                        withAnimation { showEpisodes.toggle(); showLines = false }
                        poke()
                    }
                    controlButton("arrow.triangle.2.circlepath", size: 16) {
                        withAnimation { showLines.toggle(); showEpisodes = false }
                        poke()
                    }
                    controlButton("speedometer", size: 16) {
                        withAnimation { showSpeed.toggle(); showEpisodes = false; showLines = false }
                        poke()
                    }
                    Spacer()
                    Button {
                        danmakuOn.toggle()
                        settings.danmakuOn = danmakuOn
                    } label: {
                        Image(systemName: danmakuOn ? "text.bubble.fill" : "text.bubble")
                            .font(.system(size: 16))
                            .foregroundStyle(danmakuOn ? AppColor.accent : .white)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    controlButton("airplayvideo", size: 16) { showCast = true }
                    controlButton("rotate.right", size: 16) { rotate() }
                }
                .padding(.horizontal, 8)
                .padding(.top, 2)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
            )
        }
        .background(
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
        )
    }

    private func controlButton(_ icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    private var speedMenu: some View {
        ZStack {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { withAnimation { showSpeed = false } }
            VStack(spacing: 6) {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { v in
                Button {
                    setSpeed(v)
                    withAnimation { showSpeed = false }
                } label: {
                    HStack {
                        Text("\(String(format: "%.2g", v))x")
                            .font(.system(size: 13, weight: speed == v ? .semibold : .regular))
                        Spacer()
                        if speed == v { Image(systemName: "checkmark").font(.system(size: 10)) }
                    }
                    .foregroundStyle(speed == v ? AppColor.accent : .white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
            .frame(width: 150)
            .glassPanel(corner: 16)
        }
    }

    private var episodePanel: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("选集").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Text(line?.name ?? "").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button {
                        withAnimation { showEpisodes = false }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 90), spacing: 8)], spacing: 8) {
                        let episodes = line?.videos ?? []
                        ForEach(episodes.indices, id: \.self) { idx in
                            let v = episodes[idx]
                            Button {
                                episodeIndex = idx
                                autoTries = 0
                                withAnimation { showEpisodes = false }
                                start()
                            } label: {
                                Text(v.epLabel)
                                    .font(.system(size: 12, weight: idx == episodeIndex ? .semibold : .regular))
                                    .foregroundStyle(idx == episodeIndex ? .white : .white.opacity(0.85))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 34)
                                    .background(idx == episodeIndex ? AppColor.accent : Color.white.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .background(Color.black.opacity(0.3).ignoresSafeArea())
    }

    private var linePanel: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("播放线路").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    Button {
                        withAnimation { showLines = false }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    }
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(lines) { l in
                            Button {
                                lineID = l.id
                                autoTries = 0
                                if episodeIndex >= l.videos.count { episodeIndex = max(0, l.videos.count - 1) }
                                withAnimation { showLines = false }
                                start()
                            } label: {
                                HStack {
                                    Text(l.name)
                                        .font(.system(size: 13, weight: l.id == lineID ? .semibold : .regular))
                                    Spacer()
                                    Text("\(l.videos.count) 集")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.white.opacity(0.55))
                                    if l.id == lineID {
                                        Image(systemName: "checkmark").font(.system(size: 10))
                                    }
                                }
                                .foregroundStyle(l.id == lineID ? AppColor.accent : .white)
                                .padding(.horizontal, 12)
                                .frame(height: 38)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .background(Color.black.opacity(0.3).ignoresSafeArea())
    }

    // MARK: - 播放

    private func nextLineID() -> String? {
        guard let idx = lines.firstIndex(where: { $0.id == lineID }) else {
            return lines.first(where: { !$0.videos.isEmpty })?.id
        }
        for l in lines.dropFirst(idx + 1) where !l.videos.isEmpty {
            return l.id
        }
        return nil
    }

    private func start() {
        guard let source, let video = currentVideo else {
            resolving = false
            error = "没有可播放的剧集"
            return
        }
        resolving = true
        error = nil
        detach()
        Task {
            do {
                let target = try await source.resolve(video)
                await MainActor.run {
                    autoTries = 0
                    attach(url: target.url, headers: target.headers)
                }
                if let pid = Int(detail.id), pid > 0 {
                    let items = await DanmakuService.shared.fetch(dramaID: detail.id, episode: video.episode)
                    await MainActor.run { danmaku = items }
                }
            } catch {
                await MainActor.run {
                    if autoTries < 2, let next = nextLineID() {
                        autoTries += 1
                        lineID = next
                        if let l = lines.first(where: { $0.id == next }), episodeIndex >= l.videos.count {
                            episodeIndex = max(0, l.videos.count - 1)
                        }
                        hud = "线路不可用，正在换线…"
                        resolving = false
                        start()
                    } else {
                        resolving = false
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }

    private func attach(url: String, headers: [String: String]) {
        let target: URL?
        if url.hasPrefix("http://") || url.hasPrefix("https://") {
            target = URL(string: url)
        } else {
            target = URL(fileURLWithPath: url)
        }
        guard let target else {
            resolving = false
            error = "播放地址不合法"
            return
        }

        var options: [String: Any] = [:]
        if !headers.isEmpty, url.hasPrefix("http") {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: target, options: options.isEmpty ? nil : options)
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.volume = 1
        player = p
        playURL = url
        resolving = false
        position = 0
        duration = 0
        observe(p)
        endToken = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                          object: item, queue: .main) { _ in
            if autoplayNext { nextEpisode() }
        }
        p.playImmediately(atRate: Float(speed))
        isPlaying = true
        poke()
        AppLog.i("PLAY", "开始播放 \(request.drama.name) \(currentVideo?.epLabel ?? "") \(target.absoluteString.prefix(80))")
    }

    private func observe(_ p: AVPlayer) {
        if let timeToken { p.removeTimeObserver(timeToken); self.timeToken = nil }
        timeToken = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { time in
            position = max(0, time.seconds.isFinite ? time.seconds : 0)
            if let d = p.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
            isPlaying = p.rate > 0
            saveHistory(force: false)
        }
    }

    private func detach() {
        if let endToken {
            NotificationCenter.default.removeObserver(endToken)
            self.endToken = nil
        }
        if let player, let timeToken {
            player.removeTimeObserver(timeToken)
            self.timeToken = nil
        }
        player?.pause()
        player = nil
    }

    private func togglePlay() {
        guard let player else { return }
        if player.rate > 0 {
            player.pause()
            isPlaying = false
        } else {
            player.playImmediately(atRate: Float(speed))
            isPlaying = true
            poke()
        }
    }

    private func playNext() {
        nextEpisode()
    }

    private func nextEpisode() {
        guard let line, episodeIndex + 1 < line.videos.count else { return }
        episodeIndex += 1
        start()
    }

    private func seek(to seconds: Double) {
        guard let player else { return }
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        position = seconds
    }

    private func setSpeed(_ v: Double) {
        speed = v
        settings.speed = v
        if let player, player.rate > 0 {
            player.rate = Float(v)
        }
    }

    private func boostOn() {
        guard let player, player.rate > 0 else { return }
        player.rate = 2.0
        hud = "2x 快进中"
        Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await MainActor.run {
                if player.rate > 0 { player.rate = Float(speed) }
                hud = nil
            }
        }
    }

    private func activateAudio() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback, options: [])
        try? s.setActive(true)
    }

    private func rotate() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let mask: UIInterfaceOrientationMask = isLandscape ? .portrait : .landscapeRight
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
    }

    private func poke() {
        withAnimation { showControls = true }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if isPlaying && !showEpisodes && !showLines && !showSpeed && !isSeeking {
                    withAnimation { showControls = false }
                }
            }
        }
    }

    private func hideHUDSoon() {
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await MainActor.run { if dragKind == .none { hud = nil } }
        }
    }

    private func saveHistory(force: Bool) {
        guard let video = currentVideo, duration > 0, position > 1 else { return }
        if !force && Date().timeIntervalSince(lastSave) < 5 { return }
        lastSave = Date()
        HistoryStore.shared.update(drama: request.drama, video: video, position: position, duration: duration)
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let s = Int(seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%02d:%02d", m, sec)
    }
}