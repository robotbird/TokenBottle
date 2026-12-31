import Foundation

// MARK: - 智谱 GLM Coding Plan：服务端额度接口（监控接口，非正式对外 API）
//   GET {host}/api/monitor/usage/quota/limit   authorization: <key>
//   limits[] 以 type + unit + number 识别：TOKENS_LIMIT/3/5 = 5h，TOKENS_LIMIT/6/1 = 周，TIME_LIMIT/5/1 = MCP 月
final class ZhipuCodingPlanQuota: QuotaSource {
    let providerID = "zhipu-coding-plan"
    let host: String
    private let key: String?
    private let session: URLSession = URLSession(configuration: .ephemeral)

    init(key: String?, host: String = "https://open.bigmodel.cn") {
        self.key = key
        self.host = host
    }

    var isConfigured: Bool { key != nil }

    func fetch(_ completion: @escaping (Result<AccountSnapshot, Error>) -> Void) {
        guard let key, let url = URL(string: host + "/api/monitor/usage/quota/limit") else {
            completion(.failure(QuotaError.notConfigured(L10n.t("未找到智谱 Coding Plan Key", en: "Zhipu Coding Plan key not found"))))
            return
        }
        var req = URLRequest(url: url)
        req.setValue(key, forHTTPHeaderField: "authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("TokenBottle/0.1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        session.dataTask(with: req) { data, resp, err in
            let done = { (r: Result<AccountSnapshot, Error>) in DispatchQueue.main.async { completion(r) } }
            if let err { done(.failure(QuotaError.network(err.localizedDescription))); return }
            guard let http = resp as? HTTPURLResponse else { done(.failure(QuotaError.invalidResponse(L10n.t("无 HTTP 响应", en: "No HTTP response")))); return }
            guard http.statusCode == 200, let data else {
                done(.failure(QuotaError.http(http.statusCode)))
                return
            }
            do { done(.success(try Self.parse(data))) } catch { done(.failure(error)) }
        }.resume()
    }

    static func parse(_ data: Data) throws -> AccountSnapshot {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: Any],
              let limits = d["limits"] as? [[String: Any]] else {
            throw QuotaError.invalidResponse(L10n.t("返回结构不符合预期", en: "Unexpected response structure"))
        }
        var snap = AccountSnapshot(fetchedAt: Date())
        for l in limits {
            let type = l["type"] as? String ?? ""
            let unit = (l["unit"] as? NSNumber)?.intValue ?? -1
            let number = (l["number"] as? NSNumber)?.intValue ?? -1
            let pct = (l["percentage"] as? NSNumber)?.doubleValue ?? 0
            var reset: Date?
            if let ms = l["nextResetTime"] as? NSNumber { reset = Date(timeIntervalSince1970: ms.doubleValue / 1000) }
            else if let s = l["nextResetTime"] as? String, let ms = Double(s) { reset = Date(timeIntervalSince1970: ms / 1000) }
            switch (type, unit, number) {
            case ("TOKENS_LIMIT", 3, 5):
                snap.primary = QuotaSnapshot(window: .fiveHour, usedPercent: pct, resetsAt: reset, total: nil, used: nil)
            case ("TOKENS_LIMIT", 6, 1):
                snap.weekly = QuotaSnapshot(window: .weekly, usedPercent: pct, resetsAt: reset, total: nil, used: nil)
            case ("TIME_LIMIT", 5, 1):
                snap.tool = QuotaSnapshot(window: .toolMonthly, usedPercent: pct, resetsAt: reset,
                                          total: (l["usage"] as? NSNumber)?.intValue, used: (l["currentValue"] as? NSNumber)?.intValue)
            default:
                break   // 未知额度项：忽略，不按位置猜
            }
        }
        if let lv = d["level"] as? NSNumber { snap.planName = lv.stringValue } else { snap.planName = d["level"] as? String }
        return snap
    }
}
