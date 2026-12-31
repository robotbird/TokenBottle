import Foundation
import AppKit

// MARK: - 站点（仅有多站点的厂商才有多个）
struct Site: Identifiable, Hashable {
    let id: String          // "cn" / "intl"
    let nameZH: String      // "国内站"
    let nameEN: String      // "China"
    let host: String        // "https://open.bigmodel.cn"
    var name: String { L10n.t(nameZH, en: nameEN) }
    var hostLabel: String { host.replacingOccurrences(of: "https://", with: "") }
}

// MARK: - Key 需求：不要 / API Key（环境变量 + 可自动读取的"提示位置"）/ OAuth 登录凭据（显式授权、现读、不保存）
enum KeyRequirement {
    case none
    case apiKey(env: [String], hints: [KeyHint], helpURL: String?)
    case oauth(keychainService: String, file: String, helpURL: String?)

    var needsKey: Bool {
        switch self { case .none: return false; default: return true }
    }
    var isOAuth: Bool { if case .oauth = self { return true }; return false }
    var hints: [KeyHint] { if case .apiKey(_, let h, _) = self { return h }; return [] }
    var helpURL: String? {
        switch self {
        case .none: return nil
        case .apiKey(_, _, let u): return u
        case .oauth(_, _, let u): return u
        }
    }
}

// MARK: - 自动读取位置：从厂商自家 CLI 的配置文件里找 Key（只判断"能否解析到"，界面始终显示来源）
//   决策（2026-12-30）：智谱 Key 不从 Claude Code / Codex 等其他工具的配置读取，由用户手填或环境变量。
enum KeyHint {
    case kimiConfig                          // ~/.kimi/config.toml|.json：api_key
    case kimiCredentials                     // ~/.kimi-code/credentials/kimi-code.json：access_token

    var label: String {
        switch self {
        case .kimiConfig: return "~/.kimi/config.toml"
        case .kimiCredentials: return "~/.kimi-code/credentials/kimi-code.json"
        }
    }

    /// 返回 (key, 来源标签)；找不到返回 nil。不抛错、不输出 Key。
    func resolve() -> (key: String, source: String)? {
        let home = NSHomeDirectory()
        switch self {
        case .kimiConfig:
            for f in ["config.toml", "config.json"] {
                let path = home + "/.kimi/" + f
                if f.hasSuffix(".toml"), let txt = try? String(contentsOfFile: path, encoding: .utf8) {
                    for raw in txt.split(separator: "\n") {
                        let line = raw.trimmingCharacters(in: .whitespaces)
                        if line.hasPrefix("api_key"), let v = Self.quotedValue(line), !v.isEmpty { return (v, "~/.kimi/config.toml") }
                    }
                } else if let data = FileManager.default.contents(atPath: path),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let v = Self.findString("api_key", in: obj) {
                    return (v, "~/.kimi/config.json")
                }
            }
            return nil

        case .kimiCredentials:
            guard let data = FileManager.default.contents(atPath: home + "/.kimi-code/credentials/kimi-code.json"),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tok = obj["access_token"] as? String, !tok.isEmpty else { return nil }
            return (tok, label)
        }
    }

    /// `key = "value"` / `key = 'value'` → value
    private static func quotedValue(_ line: String) -> String? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let rest = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        guard let first = rest.first, first == "\"" || first == "'" else { return nil }
        let body = rest.dropFirst()
        guard let end = body.firstIndex(of: first) else { return nil }
        return String(body[..<end])
    }

    private static func findString(_ key: String, in obj: [String: Any]) -> String? {
        if let v = obj[key] as? String { return v }
        for v in obj.values {
            if let sub = v as? [String: Any], let found = findString(key, in: sub) { return found }
        }
        return nil
    }
}

// MARK: - 厂商目录条目：一家厂商的一种账户。目录是数据不是代码——加一家 = 加一条 + 一个 QuotaSource。
struct ProviderDef: Identifiable {
    let id: String                     // "zhipu-coding-plan"
    let vendorName: String             // "智谱"（品牌名，不翻译）
    let displayNameZH: String          // "智谱 Coding Plan"
    let displayNameEN: String          // "Zhipu Coding Plan"
    var displayName: String { L10n.t(displayNameZH, en: displayNameEN) }
    let color: SIMD4<Float>
    let logoAsset: String?             // "glm" → Assets/glm.png；缺失则不画
    let modelPrefixes: [String]        // 用量路由：model 名前缀（小写）
    let providerHints: [String]        // 用量路由：pi-agent / Codex 的 provider 名（包含匹配）
    let baseURLHints: [String]         // 检测：Claude Code BASE_URL 包含
    let key: KeyRequirement
    let sites: [Site]
    let defaultSite: String
    let defaultHost: String
    let defaultShape: Int32            // 0 试管 / 1 酒瓶
    let capacityEstimate: Float        // 本地事件折算液位用的估计容量
    let pollIntervalDefault: Int       // 秒
    let makeQuotaSource: (QuotaSourceConfig) -> QuotaSource

    var needsKey: Bool { key.needsKey }
    func site(_ id: String?) -> Site? { sites.first { $0.id == (id ?? defaultSite) } }
    func host(for siteID: String?) -> String { site(siteID)?.host ?? defaultHost }

    /// 用量是否属于这家（按模型名）
    func matches(model: String) -> Bool {
        let m = model.lowercased()
        return modelPrefixes.contains { m.hasPrefix($0) }
    }
}

// MARK: - 目录（本期三条：都有 5 小时滚动窗口 + 周窗口的订阅制账户）
enum ProviderCatalog {
    static let zhipu = ProviderDef(
        id: "zhipu-coding-plan", vendorName: "智谱", displayNameZH: "智谱 Coding Plan", displayNameEN: "Zhipu Coding Plan",
        color: rgb(30, 155, 215), logoAsset: "glm",
        modelPrefixes: ["glm"], providerHints: ["zai-coding", "zai"], baseURLHints: ["bigmodel", "z.ai"],
        // Key 只来自环境变量或用户手填；不从 Claude Code / Codex 的配置读取（检测仍会看 BASE_URL 域名，不读 token）
        key: .apiKey(env: ["ZAI_API_KEY", "BIGMODEL_API_KEY", "ZHIPU_API_KEY"], hints: [], helpURL: "https://open.bigmodel.cn"),
        sites: [Site(id: "cn", nameZH: "国内站", nameEN: "China", host: "https://open.bigmodel.cn"),
                Site(id: "intl", nameZH: "海外站", nameEN: "Global", host: "https://api.z.ai")],
        defaultSite: "cn", defaultHost: "https://open.bigmodel.cn",
        defaultShape: 0, capacityEstimate: 2_500_000, pollIntervalDefault: 120,
        makeQuotaSource: { ZhipuCodingPlanQuota(key: $0.key, host: $0.host) })

    static let openai = ProviderDef(
        id: "openai-chatgpt", vendorName: "OpenAI", displayNameZH: "ChatGPT · Codex", displayNameEN: "ChatGPT · Codex",
        color: rgb(16, 163, 127), logoAsset: "gpt",
        modelPrefixes: ["gpt", "o1", "o3", "o4", "codex", "chatgpt"], providerHints: ["openai", "chatgpt"], baseURLHints: [],
        key: .none,
        sites: [], defaultSite: "", defaultHost: "",
        defaultShape: 1, capacityEstimate: 1_500_000, pollIntervalDefault: 30,
        makeQuotaSource: { _ in CodexRolloutQuota() })

    static let kimi = ProviderDef(
        id: "kimi-code", vendorName: "Kimi", displayNameZH: "Kimi Code", displayNameEN: "Kimi Code",
        color: rgb(122, 90, 248), logoAsset: "kimi",
        modelPrefixes: ["kimi", "moonshot"], providerHints: ["kimi", "moonshot"], baseURLHints: ["api.kimi.com", "api.moonshot"],
        key: .apiKey(env: ["KIMI_API_KEY", "MOONSHOT_API_KEY"],
                     hints: [.kimiConfig, .kimiCredentials],
                     helpURL: "https://www.kimi.com/code"),
        sites: [], defaultSite: "", defaultHost: "https://api.kimi.com",
        defaultShape: 0, capacityEstimate: 1_500_000, pollIntervalDefault: 120,
        makeQuotaSource: { KimiCodingQuota(key: $0.key ?? "", userAgent: $0.userAgent) })

    // Claude Code 订阅（Pro / Max）：OAuth 登录凭据现读，不保存；默认不授权（spec D9）
    static let claude = ProviderDef(
        id: "claude-subscription", vendorName: "Claude", displayNameZH: "Claude 订阅", displayNameEN: "Claude Subscription",
        color: rgb(217, 119, 87), logoAsset: "claude",
        modelPrefixes: ["claude"], providerHints: ["anthropic", "claude"], baseURLHints: [],
        key: .oauth(keychainService: "Claude Code-credentials", file: NSHomeDirectory() + "/.claude/.credentials.json",
                     helpURL: "https://code.claude.com/docs/en/authentication"),
        sites: [], defaultSite: "", defaultHost: "https://api.anthropic.com",
        defaultShape: 1, capacityEstimate: 2_000_000, pollIntervalDefault: 120,
        makeQuotaSource: { cfg in AnthropicOAuthQuota(tokenProvider: cfg.tokenProvider ?? { cfg.key }) })

    static let all: [ProviderDef] = [zhipu, openai, kimi, claude]
    static func def(_ id: String) -> ProviderDef? { all.first { $0.id == id } }

    /// 首次启动 / 重置后一个厂商都没检测到时的默认容器（也是入口）
    static let defaultContainerProviderIDs = [zhipu.id, openai.id]

    // MARK: 用量路由：先按模型名，再按 provider 提示，Codex 默认归 OpenAI；都不匹配 → nil
    static func route(_ e: UsageEvent) -> String? {
        if let d = all.first(where: { $0.matches(model: e.model) }) { return d.id }
        if let p = e.provider?.lowercased(), let d = all.first(where: { d in d.providerHints.contains { p.contains($0) } }) { return d.id }
        if e.kind == .codex { return openai.id }
        return nil
    }
}
