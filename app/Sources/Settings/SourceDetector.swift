import Foundation

// MARK: - 环境检测（spec §3.3）：两层——日志来源层（全局）+ 厂商层（按目录）
enum LogSourceState { case found, notFound, disabled }
struct LogSourceStatus: Identifiable {
    let id: String              // "claudeCode" | "codex" | "piAgent"
    let label: String
    let state: LogSourceState
    let recentFiles: Int        // 近 48 h 修改的 jsonl 数
    let baseURLHost: String?    // 仅 Claude Code：settings.json 的 BASE_URL 域名（不含路径 / token）
}

enum VendorState { case inUseReady, inUseNeedsKey, inUseNeedsConsent, installedIdle, notFound, disabled, comingSoon }
struct VendorStatus: Identifiable {
    let providerID: String
    let state: VendorState
    let recentTokens: Int       // 近 48 h 按路由归到这家的 token
    let keySource: String?      // 来源标签，不含 Key
    var id: String { providerID }
    var def: ProviderDef? { ProviderCatalog.def(providerID) }

    /// 行内状态文案（引导 / 设置共用）
    var statusText: String {
        let usage = recentTokens > 0 ? L10n.t("近 48h \(fmtTokens(Float(recentTokens))) tokens", en: "\(fmtTokens(Float(recentTokens))) tokens in 48h") : ""
        let usagePart = usage.isEmpty ? "" : " · " + usage
        switch state {
        case .inUseReady:
            if let keySource {
                if keySource == L10n.t("设置中保存", en: "saved in settings") { return "● " + L10n.t("已在用", en: "In use") + usagePart + " · " + L10n.t("Key 已保存", en: "Key saved") }
                if keySource.hasPrefix(L10n.t("环境变量", en: "env ")) { return "● " + L10n.t("已在用", en: "In use") + usagePart + " · " + L10n.t("Key 来自", en: "Key from") + " " + keySource }
                if keySource.hasPrefix(L10n.t("手动粘贴", en: "Pasted manually")) { return "● " + L10n.t("已在用", en: "In use") + usagePart + " · " + L10n.t("手动 accessToken", en: "manual accessToken") }
                return "● " + L10n.t("已在用", en: "In use") + usagePart + " · " + L10n.t("Key 已自动读取", en: "Key read automatically") + "（\(keySource)）"
            }
            return "● " + L10n.t("已在用", en: "In use") + usagePart + " · " + L10n.t("无需配置", en: "no setup needed")
        case .inUseNeedsKey: return "● " + L10n.t("已在用", en: "In use") + usagePart + " · ⚠ " + L10n.t("需要 API Key", en: "API key needed")
        case .inUseNeedsConsent: return "● " + L10n.t("已在用", en: "In use") + usagePart + " · " + L10n.t("需授权读取 Claude Code 登录凭据", en: "needs access to Claude Code credentials")
        case .installedIdle: return "○ " + L10n.t("已安装，近 48 小时无用量", en: "Installed, no usage in 48h")
        case .notFound: return "○ " + L10n.t("未检测到本地用量，可直接添加", en: "No local usage found; add it anyway")
        case .disabled: return "○ " + L10n.t("已关闭", en: "Off")
        case .comingSoon: return "○ " + L10n.t("计划中", en: "Coming soon")
        }
    }
}

struct DetectionReport {
    let logSources: [LogSourceStatus]
    let vendors: [VendorStatus]     // 按目录顺序
    let took: TimeInterval
    var anyLogFound: Bool { logSources.contains { $0.state == .found } }
    var anyInstalled: Bool { logSources.contains { $0.state != .notFound } || vendors.contains { $0.state != .notFound } }
    func vendor(_ id: String) -> VendorStatus? { vendors.first { $0.providerID == id } }
    func logSource(_ id: String) -> LogSourceStatus? { logSources.first { $0.id == id } }
    /// 引导第 2 步顶部提示：什么都没检测到
    var showNothingFoundHint: Bool { !anyInstalled }
    /// 任一 Key 来自其他工具的配置文件 → 显示自动读取告知 + 开关
    var hasAutoReadKey: Bool { vendors.contains { KeyStore.isAutoRead($0.keySource) } }
    /// 引导预勾选：已在用的厂商
    var precheckedProviderIDs: [String] { vendors.filter { $0.state == .inUseReady || $0.state == .inUseNeedsKey || $0.state == .inUseNeedsConsent }.map(\.providerID) }
}

enum SourceDetector {
    static let budget: TimeInterval = 5

    /// 后台检测；回调在主线程。5 s 内未完成则先给"无用量统计"的结果，完成后再给一次。
    static func detect(completion: @escaping (DetectionReport) -> Void) {
        let t0 = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let logs = logLayer()
            var finished = false
            DispatchQueue.main.asyncAfter(deadline: .now() + budget) {
                guard !finished else { return }
                finished = true
                completion(build(logs: logs, tokens: [:], sawRateLimits: false, t0: t0))
            }
            // 用量探针：独立 LogWatcher 实例，只收集不派发，不写 offset，不影响主监听
            let probe = LogWatcher()
            probe.isProbing = true
            probe.scan(backfill: true) {
                guard !finished else { return }
                finished = true
                let since = Date().addingTimeInterval(-48 * 3600)
                var tokens: [String: Int] = [:]
                for e in probe.probeEvents where e.time >= since {
                    if let pid = ProviderCatalog.route(e) { tokens[pid, default: 0] += e.tokens }
                }
                completion(build(logs: logs, tokens: tokens, sawRateLimits: probe.probeSawCodexRateLimits, t0: t0))
            }
        }
    }

    private static func build(logs: [LogSourceStatus], tokens: [String: Int], sawRateLimits: Bool, t0: Date) -> DetectionReport {
        let vendors = ProviderCatalog.all.map { vendor($0, tokens: tokens, logs: logs, sawRateLimits: sawRateLimits) }
        let report = DetectionReport(logSources: logs, vendors: vendors, took: Date().timeIntervalSince(t0))
        if DataHub.logEvents { print(String(format: "[detect] %.0f ms · logs %@ · vendors %@", report.took * 1000,
                                             logs.map { "\($0.id)=\($0.recentFiles)" }.joined(separator: " "),
                                             vendors.map { "\($0.providerID)=\($0.state)/\($0.recentTokens)" }.joined(separator: " "))) }
        return report
    }

    // MARK: 日志来源层：目录存在 + 近 48 h 文件数 + Claude Code 的 BASE_URL 域名
    private static func logLayer() -> [LogSourceStatus] {
        let enabled = SettingsStore.shared.localSources
        return LogSource.allCases.map { ls in
            let n = enabled.contains(ls.id) ? countRecent(ls.root()) : 0
            return LogSourceStatus(id: ls.id, label: ls.label,
                                   state: !enabled.contains(ls.id) ? .disabled : (n > 0 ? .found : .notFound),
                                   recentFiles: n,
                                   baseURLHost: ls == .claudeCode ? claudeBaseHost() : nil)
        }
    }

    private static func countRecent(_ root: String) -> Int {
        var n = 0
        let since = Date().addingTimeInterval(-48 * 3600)
        if let en = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let u as URL in en where u.pathExtension == "jsonl" {
                if let m = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m >= since { n += 1 }
            }
        }
        return n
    }

    /// 只取域名（不含路径、不读 token）
    static func claudeBaseHost() -> String? {
        guard let data = FileManager.default.contents(atPath: NSHomeDirectory() + "/.claude/settings.json"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let env = obj["env"] as? [String: Any],
              let base = env["ANTHROPIC_BASE_URL"] as? String,
              !base.isEmpty, let host = URL(string: base)?.host else { return nil }
        return host
    }

    // MARK: 厂商层
    private static func vendor(_ def: ProviderDef, tokens: [String: Int], logs: [LogSourceStatus], sawRateLimits: Bool) -> VendorStatus {
        let used = tokens[def.id] ?? 0
        let host = logs.first { $0.id == LogSource.claudeCode.id }?.baseURLHost
        let baseHint = host.map { h in def.baseURLHints.contains { h.contains($0) } } ?? false
        let resolved = KeyStore.shared.resolve(for: def)

        if def.id == ProviderCatalog.openai.id {
            let codex = logs.first { $0.id == LogSource.codex.id }
            if used > 0 || sawRateLimits { return VendorStatus(providerID: def.id, state: .inUseReady, recentTokens: used, keySource: nil) }
            if (codex?.recentFiles ?? 0) > 0 || CodexRolloutQuota.binaryPath != nil || FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.codex") {
                return VendorStatus(providerID: def.id, state: .installedIdle, recentTokens: 0, keySource: nil)
            }
            return VendorStatus(providerID: def.id, state: .notFound, recentTokens: 0, keySource: nil)
        }

        if def.key.isOAuth {
            // Claude 订阅：近 48 h 有 claude-* 用量 → 已在用；凭据存在但未授权 → 需授权
            if used > 0 {
                return VendorStatus(providerID: def.id, state: resolved != nil ? .inUseReady : .inUseNeedsConsent, recentTokens: used, keySource: resolved?.source)
            }
            if case .oauth(let service, let file, _) = def.key, OAuthCredentials.exists(service: service, file: file) || FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.claude") {
                return VendorStatus(providerID: def.id, state: .installedIdle, recentTokens: 0, keySource: resolved?.source)
            }
            return VendorStatus(providerID: def.id, state: .notFound, recentTokens: 0, keySource: nil)
        }

        if used > 0 || baseHint {
            return VendorStatus(providerID: def.id, state: resolved != nil ? .inUseReady : .inUseNeedsKey, recentTokens: used, keySource: resolved?.source)
        }
        if installed(def) {
            return VendorStatus(providerID: def.id, state: .installedIdle, recentTokens: 0, keySource: resolved?.source)
        }
        return VendorStatus(providerID: def.id, state: .notFound, recentTokens: 0, keySource: nil)
    }

    /// 装了会用到这家的 CLI（但近 48 h 没有该厂商用量）
    private static func installed(_ def: ProviderDef) -> Bool {
        let home = NSHomeDirectory()
        switch def.id {
        case ProviderCatalog.zhipu.id:
            return FileManager.default.fileExists(atPath: home + "/.claude/settings.json") || FileManager.default.fileExists(atPath: home + "/.codex")
        case ProviderCatalog.kimi.id:
            return FileManager.default.fileExists(atPath: home + "/.kimi") || FileManager.default.fileExists(atPath: home + "/.kimi-code")
        default:
            return false
        }
    }
}
