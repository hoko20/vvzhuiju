import SwiftUI
import Combine

enum AppTheme: String, CaseIterable, Identifiable {
    case dark, light, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return "深色"
        case .light: return "浅色"
        case .system: return "跟随系统"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

/// 全局设置。用 UserDefaults 持久化，不需要「保存」按钮。
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @AppStorage("app.theme") private var themeRaw: String = AppTheme.dark.rawValue
    @AppStorage("app.danmaku") var danmakuOn: Bool = true
    @AppStorage("app.speed") var speed: Double = 1.0
    @AppStorage("app.autoplayNext") var autoplayNext: Bool = true
    @AppStorage("app.configURL") var configURL: String = AppSettings.defaultConfigURL

    static let defaultConfigURL =
        "https://ghproxy.net/https://raw.githubusercontent.com/muyuewang/4K-Zhuiju/main/config/plugins/index.json"

    var theme: AppTheme {
        get { AppTheme(rawValue: themeRaw) ?? .dark }
        set {
            themeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    private init() {}
}