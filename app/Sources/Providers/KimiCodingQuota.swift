import Foundation

// MARK: - Kimi Code（订阅）：GET https://api.kimi.com/coding/v1/usages
//   Authorization: Bearer <key>
//   两种响应结构都要解析：
//     旧：{user:{membership:{level}}, usage:{limit,used,remaining,resetTime}, limits:[{window:{duration,timeUnit}, detail:{…}}], authentication:{scope}}
//     新：{usages:{limit_5h:{used_ratio, reset_time}, limit_7d:{…}, …}}
//   数值为字符串；resetTime 为 ISO 8601；limits[] 里 window.duration==300 且 timeUnit==MINUTE 的是 5 小时窗。
//   第一方接口但未写入公开文档；部分实现使用 User-Agent: KimiCLI/x（见 spec D9）。
final class KimiCodingQuota: QuotaSource {
    let providerID = "kimi-code"
    let host = "https://api.kimi.com"
    private let key: String
    private let userAgent: String
    private let session = URLSession(configuration: .ephemeral)

    static let defaultUserAgent = "TokenBottle/0.1.0"
    static let kimiCLIUserAgent = "KimiCLI/1.6"

    init(key: String, userAgent: String? = nil) {
        self.key = key
        self.userAgent = userAgent ?? Self.defaultUserAgent
    }

    func fetch(_ completion: @escaping (Result<AccountSnapshot, Error>) -> Void) {
        guard let url = URL(string: host + "/coding/v1/usages") else {
            completion(.failure(QuotaError.invalidResponse(L10n.t("URL 无效", en: "Invalid URL"))))
            return
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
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

        // 新结构
        if let usages = obj["usages"] as? [String: Any] {
            snap.primary = ratioWindow(usages["limit_5h"], window: .fiveHour)
            snap.weekly = ratioWindow(usages["limit_7d"], window: .weekly)
        }
        // 旧结构
        if snap.weekly == nil, let usage = obj["usage"] as? [String: Any] {
            snap.weekly = stringWindow(usage, window: .weekly)
        }
        if snap.primary == nil, let limits = obj["limits"] as? [[String: Any]] {
            for l in limits {
                guard let w = l["window"] as? [String: Any] else { continue }
                let minutes = Self.minutes(duration: (w["duration"] as? NSNumber)?.intValue ?? 0, unit: w["timeUnit"] as? String ?? "")
                if minutes == 300 || minutes == 180, let detail = l["detail"] as? [String: Any] {
                    snap.primary = stringWindow(detail, window: .fiveHour)
                    break
                }
            }
        }
        // 套餐名：LEVEL_INTERMEDIATE → Intermediate
        if let level = ((obj["user"] as? [String: Any])?["membership"] as? [String: Any])?["level"] as? String {
            snap.planName = Self.prettyLevel(level)
        }
        if let scope = (obj["authentication"] as? [String: Any])?["scope"] as? String, !scope.contains("CODING") {
            // 开放平台按量 Key（非订阅）：本期不支持，按无效处理
            throw QuotaError.invalidResponse(L10n.t("该 Key 不是 Kimi Code 订阅 Key", en: "This key is not a Kimi Code subscription key"))
        }
        guard snap.primary != nil || snap.weekly != nil else {
            throw QuotaError.invalidResponse(L10n.t("未找到额度窗口", en: "No quota window found"))
        }
        return snap
    }

    // MARK: 字段转换
    /// {limit, used | remaining, resetTime}（字符串）→ 百分比
    private static func stringWindow(_ d: [String: Any], window: QuotaSnapshot.Window) -> QuotaSnapshot? {
        guard let limit = num(d["limit"]), limit > 0 else { return nil }
        var pct: Double?
        if let used = num(d["used"]) { pct = used / limit * 100 }
        else if let remaining = num(d["remaining"]) { pct = (limit - remaining) / limit * 100 }
        guard var p = pct else { return nil }
        p = max(0, min(100, p))
        return QuotaSnapshot(window: window, usedPercent: p, resetsAt: date(d["resetTime"] ?? d["reset_time"]), total: nil, used: nil)
    }

    /// {used_ratio, reset_time} → 百分比
    private static func ratioWindow(_ v: Any?, window: QuotaSnapshot.Window) -> QuotaSnapshot? {
        guard let d = v as? [String: Any], var r = num(d["used_ratio"]) else { return nil }
        if r <= 1 { r *= 100 }
        r = max(0, min(100, r))
        return QuotaSnapshot(window: window, usedPercent: r, resetsAt: date(d["reset_time"] ?? d["resetTime"]), total: nil, used: nil)
    }

    private static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func date(_ v: Any?) -> Date? {
        if let s = v as? String {
            if let d = LogWatcher.parseISO(s) { return d }
            if let ms = Double(s) { return Date(timeIntervalSince1970: ms > 1e12 ? ms / 1000 : ms) }
        }
        if let n = v as? NSNumber { let t = n.doubleValue; return Date(timeIntervalSince1970: t > 1e12 ? t / 1000 : t) }
        return nil
    }

    private static func minutes(duration: Int, unit: String) -> Int {
        switch unit.uppercased() {
        case "TIME_UNIT_MINUTE": return duration
        case "TIME_UNIT_HOUR": return duration * 60
        case "TIME_UNIT_DAY": return duration * 1440
        case "TIME_UNIT_SECOND": return duration / 60
        default: return 0
        }
    }

    static func prettyLevel(_ level: String) -> String {
        let s = level.replacingOccurrences(of: "LEVEL_", with: "").lowercased()
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}
