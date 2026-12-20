import SwiftUI

enum AppColor {
    static let accent = Color(red: 1.0, green: 0.478, blue: 0.161)
    static let accentSoft = Color(red: 1.0, green: 0.62, blue: 0.33)
    static let bg = Color(red: 0.055, green: 0.058, blue: 0.070)
    static let card = Color(red: 0.105, green: 0.110, blue: 0.128)
    static let cardHi = Color(red: 0.145, green: 0.152, blue: 0.174)
    static let text = Color(red: 0.95, green: 0.95, blue: 0.96)
    static let sub = Color(red: 0.62, green: 0.64, blue: 0.68)
    static let line = Color.white.opacity(0.08)
    static let ok = Color(red: 0.32, green: 0.80, blue: 0.52)
    static let warn = Color(red: 1.0, green: 0.76, blue: 0.30)
    static let bad = Color(red: 1.0, green: 0.42, blue: 0.42)
}

enum AppInfo {
    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "v\(v)(\(b))"
    }
}

extension View {
    /// iOS 26 原生液态玻璃；低版本（理论上不存在）退回毛玻璃。
    @ViewBuilder
    func glassPanel(corner: CGFloat = 20) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
    }

    @ViewBuilder
    func glassChip(corner: CGFloat = 14) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

struct PosterSkeleton: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(AppColor.card)
            .overlay(
                Image(systemName: "film")
                    .font(.system(size: 22))
                    .foregroundStyle(AppColor.sub.opacity(0.5))
            )
    }
}

struct ErrorBox: View {
    let message: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 26))
                .foregroundStyle(AppColor.warn)
            Text(message)
                .font(.footnote)
                .foregroundStyle(AppColor.sub)
                .multilineTextAlignment(.center)
            if let retry {
                Button("重试", action: retry)
                    .buttonStyle(.borderedProminent)
                    .tint(AppColor.accent)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}