import Foundation

// MARK: - 多 Key 存储 + 解析链（spec §5.2 / §5.4）
//   1. 环境变量（目录 envVars）
//   2. KeyStore：~/.config/tokenbottle/…（0600）—— 用户在设置里保存的
//   3. 自动读取（仅当 autoReadKeyFromOtherTools）：目录 keyHints 逐条尝试
//   4. 都没有 → nil（模拟模式）
final class KeyStore {
    static let shared = KeyStore()
    static let changed = Notification.Name("KeyStoreDidChange")   // userInfo: ["providerID": String]

    let dir = NSHomeDirectory() + "/.config/tokenbottle"

    /// 智谱沿用历史文件 glm_key，其余 keys/<providerID>
    func fileURL(for providerID: String) -> URL {
        if providerID == ProviderCatalog.zhipu.id { return URL(fileURLWithPath: dir + "/glm_key") }
        return URL(fileURLWithPath: dir + "/keys/" + providerID)
    }

    /// 设置中保存的 Key（不含环境变量 / 自动读取）
    func stored(for providerID: String) -> String? {
        guard let s = try? String(contentsOf: fileURL(for: providerID), encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// 写入：目录 0700、文件 0600，临时文件 + rename 避免半写
    func set(_ key: String, for providerID: String) throws {
        let url = fileURL(for: providerID)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        try key.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8)!.write(to: tmp, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: tmp, to: url)
        NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["providerID": providerID])
    }

    func delete(for providerID: String) {
        let url = fileURL(for: providerID)
        if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) }
        NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["providerID": providerID])
    }

    /// 完整解析链。返回 (key, 来源标签)。
    func resolve(for def: ProviderDef) -> (key: String, source: String)? {
        switch def.key {
        case .none:
            return nil
        case .apiKey(let env, let hints, _):
            let envProc = ProcessInfo.processInfo.environment
            for e in env { if let v = envProc[e], !v.isEmpty { return (v, L10n.t("环境变量 \(e)", en: "env \(e)")) } }
            if let k = stored(for: def.id) { return (k, L10n.t("设置中保存", en: "saved in settings")) }
            if SettingsStore.shared.autoReadKeyFromOtherTools {
                for h in hints { if let r = h.resolve() { return r } }
            }
            return nil
        case .oauth(let service, let file, _):
            // 仅当用户显式授权；token 每次请求现读（DataHub.configure 用 tokenProvider），这里只做一次性判断
            if SettingsStore.shared.oauthGranted.contains(def.id), let info = OAuthCredentials.read(service: service, file: file) {
                return (info.token, L10n.t("Claude Code 登录凭据（现读，不保存）", en: "Claude Code credentials (read on demand, never saved)"))
            }
            if let k = stored(for: def.id) { return (k, L10n.t("手动粘贴（会过期）", en: "pasted manually (expires)")) }
            return nil
        }
    }

    /// 是否来自"其他工具的配置文件"（引导里要显式告知）
    static func isAutoRead(_ source: String?) -> Bool {
        guard let source else { return false }
        return source.hasPrefix("~/")
    }

    var storedIDs: [String] { ProviderCatalog.all.map(\.id).filter { stored(for: $0) != nil } }

    /// 掩码：若干个 • + 末 4 位
    static func mask(_ key: String, dots: Int = 10) -> String {
        guard key.count > 4 else { return String(repeating: "•", count: key.count) }
        return String(repeating: "•", count: dots) + key.suffix(4)
    }
}
