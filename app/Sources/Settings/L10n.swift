import Foundation

// MARK: - 轻量本地化：所有用户可见文案经 L10n.t 取值；语言跟随系统或由设置指定，运行时切换、无需重启
enum L10n {
    enum Lang { case zh, en }

    private static let lock = NSLock()
    private static var current: Lang = .zh

    static var lang: Lang {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// 由 AppDelegate 在启动与设置变更时调用（避免在非主线程读 SettingsStore）
    static func update(preference: String) {
        let resolved: Lang
        switch preference {
        case "en": resolved = .en
        case "zh-Hans": resolved = .zh
        default: resolved = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? .zh : .en   // "auto"
        }
        lock.lock(); current = resolved; lock.unlock()
    }

    /// 取当前语言的文案；带插值时两侧用同样的值
    static func t(_ zh: String, en: String) -> String { lang == .zh ? zh : en }
}
