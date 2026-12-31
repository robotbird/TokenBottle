import Foundation

// MARK: - Claude Code 的 OAuth 登录凭据（macOS：Keychain "Claude Code-credentials"，回退 ~/.claude/.credentials.json）
//   两处可能不一致（anthropics/claude-code#91180）：取「未过期且 expiresAt 最晚」的那个。token 会过期、由 Claude Code 刷新，
//   因此只能每次请求现读，绝不保存（spec D9）。
enum OAuthCredentials {
    struct Info {
        let token: String
        let subscriptionType: String?     // "max" / "pro"
        let expiresAt: Date?
        let source: String
    }

    static func read(service: String, file: String) -> Info? {
        var candidates: [Info] = []
        if let f = parse(json: FileManager.default.contents(atPath: file), source: "~/.claude/.credentials.json") { candidates.append(f) }
        if let k = fromKeychain(service: service) { candidates.append(k) }
        guard !candidates.isEmpty else { return nil }
        let now = Date()
        let valid = candidates.filter { ($0.expiresAt ?? .distantFuture) > now }
        return (valid.isEmpty ? candidates : valid).max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
    }

    /// 是否存在登录凭据（检测用；不取密码，不弹钥匙串授权）
    static func exists(service: String, file: String) -> Bool {
        FileManager.default.fileExists(atPath: file) || keychainLookup(service: service, password: false) != nil
    }

    /// {"claudeAiOauth":{"accessToken":"…","refreshToken":"…","expiresAt":1737480000000,"subscriptionType":"max"}}
    static func parse(json data: Data?, source: String) -> Info? {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let oauth = (obj["claudeAiOauth"] as? [String: Any]) ?? obj
        guard let tok = (oauth["accessToken"] as? String) ?? (oauth["access_token"] as? String), !tok.isEmpty else { return nil }
        let exp = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return Info(token: tok, subscriptionType: oauth["subscriptionType"] as? String, expiresAt: exp, source: source)
    }

    private static func fromKeychain(service: String) -> Info? {
        guard let out = keychainLookup(service: service, password: true) else { return nil }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if let info = parse(json: trimmed.data(using: .utf8), source: "Keychain") { return info }
        return Info(token: trimmed, subscriptionType: nil, expiresAt: nil, source: "Keychain")
    }

    /// /usr/bin/security find-generic-password [-w]；取密码（-w）时系统可能弹钥匙串授权
    private static func keychainLookup(service: String, password: Bool) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = password ? ["find-generic-password", "-s", service, "-w"] : ["find-generic-password", "-s", service]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Claude 订阅（Claude Code Pro / Max）：GET https://api.anthropic.com/api/oauth/usage
//   Authorization: Bearer <accessToken> · anthropic-beta: oauth-2025-04-20 · 固定 User-Agent
//   响应（undocumented）：{"five_hour":{"utilization":4.0,"resets_at":"2026-04-16T17:45:00Z"},
//                         "seven_day":{"utilization":31.0,"resets_at":"2026-04-20T09:00:00Z"}}  任一字段可能为 null
final class AnthropicOAuthQuota: QuotaSource {
    let providerID = "claude-subscription"
    let host = "https://api.anthropic.com"
    private let tokenProvider: () -> String?
    private let session = URLSession(configuration: .ephemeral)

    static let betaHeader = "oauth-2025-04-20"

    init(tokenProvider: @escaping () -> String?) {
        self.tokenProvider = tokenProvider
    }

    func fetch(_ completion: @escaping (Result<AccountSnapshot, Error>) -> Void) {
        guard let token = tokenProvider(), !token.isEmpty, let url = URL(string: host + "/api/oauth/usage") else {
            completion(.failure(QuotaError.notConfigured(L10n.t("未授权读取 Claude Code 登录凭据", en: "Not authorized to read Claude Code credentials"))))
            return
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue(Self.betaHeader, forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("TokenBottle/0.1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        session.dataTask(with: req) { data, resp, err in
            let done = { (r: Result<AccountSnapshot, Error>) in DispatchQueue.main.async { completion(r) } }
            if let err { done(.failure(QuotaError.network(err.localizedDescription))); return }
            guard let http = resp as? HTTPURLResponse else { done(.failure(QuotaError.invalidResponse(L10n.t("无 HTTP 响应", en: "No HTTP response")))); return }
            guard http.statusCode == 200, let data else { done(.failure(QuotaError.http(http.statusCode))); return }
            do { done(.success(try Self.parse(data))) } catch { done(.failure(error)) }
        }.resume()
    }

    static func parse(_ data: Data) throws -> AccountSnapshot {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw QuotaError.invalidResponse(L10n.t("返回结构不符合预期", en: "Unexpected response structure"))
        }
        var snap = AccountSnapshot(fetchedAt: Date())
        snap.primary = window(obj["five_hour"] ?? obj["fiveHour"])
        snap.weekly = window(obj["seven_day"] ?? obj["sevenDay"])
        guard snap.primary != nil || snap.weekly != nil else {
            throw QuotaError.invalidResponse(L10n.t("未找到额度窗口", en: "No quota window found"))
        }
        return snap
    }

    private static func window(_ v: Any?) -> QuotaSnapshot? {
        guard let d = v as? [String: Any], let pct = num(d["utilization"] ?? d["percentage"]) else { return nil }
        let r = d["resets_at"] ?? d["resetsAt"]
        var reset: Date?
        if let s = r as? String { reset = LogWatcher.parseISO(s) }
        else if let n = r as? NSNumber { let t = n.doubleValue; reset = Date(timeIntervalSince1970: t > 1e12 ? t / 1000 : t) }
        return QuotaSnapshot(window: .fiveHour, usedPercent: max(0, min(100, pct)), resetsAt: reset, total: nil, used: nil)
    }

    private static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}
