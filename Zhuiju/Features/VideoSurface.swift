import SwiftUI
import AVFoundation

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.player = player
        return v
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        uiView.player = player
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    var player: AVPlayer? {
        get { playerLayer.player }
        set {
            playerLayer.player = newValue
            playerLayer.videoGravity = .resizeAspect
        }
    }
}

/// 直播 / 本地文件用的简易播放器
struct SimplePlayerView: View {
    let url: String
    let title: String
    var headers: [String: String] = [:]

    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var error: String?
    @State private var showControls = true
    @State private var playing = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                PlayerSurface(player: player).ignoresSafeArea()
            }
            if let error {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                        .foregroundStyle(AppColor.warn)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                }
            }
            if showControls {
                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(.black.opacity(0.45), in: Circle())
                        }
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    Spacer()

                    HStack(spacing: 26) {
                        Button { togglePlay() } label: {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 54)
                                .background(.black.opacity(0.45), in: Circle())
                        }
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark.circle") .font(.system(size: 20))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 40)
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden()
        .onTapGesture {
            withAnimation { showControls.toggle() }
        }
        .task { setup() }
        .onDisappear {
            player?.pause()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func setup() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
        UIApplication.shared.isIdleTimerDisabled = true
        let u: URL?
        if url.hasPrefix("/") {
            u = URL(fileURLWithPath: url)
        } else {
            u = URL(string: url)
        }
        guard let u else { error = "地址不合法"; return }
        var options: [String: Any] = [:]
        if !headers.isEmpty && url.hasPrefix("http") { options["AVURLAssetHTTPHeaderFieldsKey"] = headers }
        let asset = AVURLAsset(url: u, options: options.isEmpty ? nil : options)
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.play()
        player = p
        playing = true

        NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                               object: item, queue: .main) { note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            error = err?.localizedDescription ?? "播放失败"
        }
    }

    private func togglePlay() {
        guard let player else { return }
        if playing {
            player.pause()
        } else {
            player.play()
        }
        playing.toggle()
    }
}