import Foundation

// MARK: - 额度快照（所有厂商共用）
struct QuotaSnapshot {
    enum Window { case fiveHour, weekly, toolMonthly }
    let window: Window
    let usedPercent: Double        // 0...100
    let resetsAt: Date?            // 下次重置
    let total: Int?                // 工具额度：总量
    let used: Int?                 // 工具额度：已用
    var level: Float { Float(max(0, min(100, 100 - usedPercent)) / 100) }
}

/// 一次额度查询的结果（泛化自原 PlanSnapshot；本期只有窗口型）
struct AccountSnapshot {
    var primary: QuotaSnapshot?    // 5 小时窗
    var weekly: QuotaSnapshot?     // 周窗
    var tool: QuotaSnapshot?       // MCP 月度（智谱）
    var limitReached: String?      // rate_limit_reached_type
    var planName: String?
    var fetchedAt: Date
}

/// 额度接口错误（UI 据此给出明确文案）
enum QuotaError: Error, LocalizedError {
    case notConfigured(String)          // 未配置 Key
    case http(Int)
    case invalidResponse(String)
    case network(String)
    case notFound(String)               // 本地无快照

    var errorDescription: String? {
        switch self {
        case .notConfigured(let s): return s
        case .http(let code): return "HTTP \(code)"
        case .invalidResponse(let s): return s
        case .network(let s): return L10n.t("网络错误：", en: "Network error: ") + s
        case .notFound(let s): return s
        }
    }
}

/// 每家厂商一个实现；统一产出 AccountSnapshot。回调在主线程。
protocol QuotaSource: AnyObject {
    var providerID: String { get }
    func fetch(_ completion: @escaping (Result<AccountSnapshot, Error>) -> Void)
}

/// 构造 QuotaSource 所需的上下文
struct QuotaSourceConfig {
    var key: String?
    var host: String
    var userAgent: String?
    /// OAuth 类账户：每次请求现取 token（会过期、由 CLI 刷新，不能保存）
    var tokenProvider: (() -> String?)? = nil
}

// MARK: - 「验证并保存」的结果（引导 / 设置共用）
enum VerifyOutcome {
    case ok(AccountSnapshot)
    case http(Int)
    case network(String)
    case invalidResponse(String)

    /// HUD / 引导里的一行结果文案
    var summary: String {
        switch self {
        case .ok(let snap):
            let plan = snap.planName.map { L10n.t("套餐 \($0) · ", en: "\($0) plan · ") } ?? ""
            if let p = snap.primary {
                let cd = p.resetsAt.map { " · " + L10n.t("\(fmtCountdown(max(0, $0.timeIntervalSinceNow)))后重置", en: "resets in \(fmtCountdown(max(0, $0.timeIntervalSinceNow)))") } ?? ""
                return "✓ " + plan + L10n.t("5 小时额度已用 \(Int(p.usedPercent.rounded()))%", en: "5-hour quota \(Int(p.usedPercent.rounded()))% used") + cd
            }
            if let w = snap.weekly { return "✓ " + plan + L10n.t("周额度已用 \(Int(w.usedPercent.rounded()))%", en: "weekly quota \(Int(w.usedPercent.rounded()))% used") }
            return "✓ " + L10n.t("验证成功", en: "Verified")
        case .http(let code):
            if code == 401 || code == 403 { return "✗ " + L10n.t("Key 无效或无权限，请检查后重新粘贴", en: "Invalid or unauthorized key; check and paste again") }
            return "✗ " + L10n.t("服务返回 HTTP \(code)，请稍后重试", en: "Server returned HTTP \(code); try again later")
        case .network: return "✗ " + L10n.t("无法连接，请检查网络", en: "Cannot connect; check your network")
        case .invalidResponse(let s): return "✗ " + L10n.t("返回结构不符合预期：", en: "Unexpected response: ") + s
        }
    }
}

enum KeyVerifier {
    /// OAuth 类账户：显式授权后，用 Claude Code 的登录凭据（现读）验证一次；回调在主线程
    static func authorize(def: ProviderDef, settings: SettingsStore, completion: @escaping (VerifyOutcome) -> Void) {
        guard case .oauth(let service, let file, _) = def.key else { return }
        settings.oauthGranted.insert(def.id)
        guard let info = OAuthCredentials.read(service: service, file: file) else {
            completion(.invalidResponse(L10n.t("未找到 Claude Code 的登录凭据（请先在 Claude Code 里登录）", en: "Claude Code credentials not found (log in to Claude Code first)")))
            return
        }
        let source = def.makeQuotaSource(QuotaSourceConfig(key: nil, host: def.defaultHost, userAgent: nil, tokenProvider: { info.token }))
        source.fetch { result in
            switch result {
            case .success(let snap): completion(.ok(snap))
            case .failure(let err):
                if let q = err as? QuotaError {
                    switch q {
                    case .http(let code): completion(.http(code))
                    case .network(let s): completion(.network(s))
                    case .invalidResponse(let s), .notFound(let s), .notConfigured(let s): completion(.invalidResponse(s))
                    }
                } else { completion(.network((err as NSError).localizedDescription)) }
            }
        }
    }

    /// 用输入框里的 Key + 站点构造临时 QuotaSource（不读 KeyStore），调一次额度接口。回调在主线程。
    static func verify(def: ProviderDef, key: String, site: String?, userAgent: String?,
                       completion: @escaping (VerifyOutcome) -> Void) {
        let host = site.flatMap { id in def.sites.first { $0.id == id }?.host } ?? def.defaultHost
        let source = def.makeQuotaSource(QuotaSourceConfig(key: key, host: host, userAgent: userAgent))
        source.fetch { result in
            switch result {
            case .success(let snap): completion(.ok(snap))
            case .failure(let err):
                if let q = err as? QuotaError {
                    switch q {
                    case .http(let code): completion(.http(code))
                    case .network(let s): completion(.network(s))
                    case .invalidResponse(let s), .notFound(let s): completion(.invalidResponse(s))
                    case .notConfigured(let s): completion(.invalidResponse(s))
                    }
                } else {
                    completion(.network((err as NSError).localizedDescription))
                }
            }
        }
    }
}
