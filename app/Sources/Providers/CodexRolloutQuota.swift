import Foundation

// MARK: - OpenAI · ChatGPT 订阅（Codex）：本地 rollout 里的 rate_limits 快照，零联网
//   {"type":"event_msg","payload":{"type":"token_count","info":{...},
//    "rate_limits":{"limit_id":"codex","primary":{"used_percent":90,"window_minutes":300,"resets_at":1798614132},
//                   "secondary":{...,"window_minutes":10080,...},"plan_type":"plus",...}}}
final class CodexRolloutQuota: QuotaSource {
    let providerID = "openai-chatgpt"
    let root: String
    init(root: String = NSHomeDirectory() + "/.codex/sessions") { self.root = root }

    /// 本机 codex 可执行文件（SourceDetector 也用它判断"已安装"）
    static let searchPaths = [NSHomeDirectory() + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
    static var binaryPath: String? { searchPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }

    func fetch(_ completion: @escaping (Result<AccountSnapshot, Error>) -> Void) {
        latest(completion: completion)
    }

    /// 扫描最近修改的 rollout，取 timestamp 最新的含 rate_limits 的 token_count（后台执行，回主线程）
    func latest(maxFiles: Int = 12, completion: @escaping (Result<AccountSnapshot, Error>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            do { let snap = try self.latestSync(maxFiles: maxFiles); DispatchQueue.main.async { completion(.success(snap)) } }
            catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
    }

    private func latestSync(maxFiles: Int) throws -> AccountSnapshot {
        if let live = try? readLiveQuota() { return live }
        let files = (try? recentRollouts(limit: maxFiles)) ?? []
        var best: (Date, AccountSnapshot)?
        for url in files {
            guard let text = try? String(contentsOfFile: url.path, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                guard line.contains("\"rate_limits\""), let data = line.data(using: .utf8),
                      let snap = Self.parse(data, from: url) else { continue }
                if best == nil || snap.0 > best!.0 { best = snap }
            }
        }
        guard let best else {
            throw QuotaError.notFound(L10n.t("rollout 中未找到 rate_limits", en: "No rate_limits in rollouts"))
        }
        return best.1
    }

    /// 通过已登录的 Codex CLI 查询真实额度；不读取或输出登录凭据。
    private func readLiveQuota() throws -> AccountSnapshot {
        let process = Process()
        guard let binary = Self.binaryPath else {
            throw QuotaError.notFound(L10n.t("未找到 codex 可执行文件", en: "codex executable not found"))
        }
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
        defer {
            timeout.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            try? output.fileHandleForReading.close()
        }
        func send(_ object: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: object)
            data.append(0x0A)
            try input.fileHandleForWriting.write(contentsOf: data)
        }
        try send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "tokenbottle", "version": "0.1.0"]]])
        var pending = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 0x0A) {
                let line = Data(pending[..<nl])
                pending.removeSubrange(...nl)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let id = object["id"] as? Int else { continue }
                if id == 1 {
                    try send(["method": "initialized"])
                    try send(["id": 2, "method": "account/rateLimits/read"])
                } else if id == 2 {
                    guard let result = object["result"] as? [String: Any],
                          let limits = result["rateLimits"] as? [String: Any] else { break }
                    func quota(_ key: String, _ window: QuotaSnapshot.Window) -> QuotaSnapshot? {
                        guard let value = limits[key] as? [String: Any],
                              let used = value["usedPercent"] as? NSNumber else { return nil }
                        let reset = (value["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                        return QuotaSnapshot(window: window, usedPercent: used.doubleValue, resetsAt: reset, total: nil, used: nil)
                    }
                    var snap = AccountSnapshot(fetchedAt: Date())
                    snap.primary = quota("primary", .fiveHour)
                    snap.weekly = quota("secondary", .weekly)
                    snap.planName = limits["planType"] as? String
                    guard snap.primary != nil else { throw QuotaError.invalidResponse(L10n.t("rateLimits 无 primary", en: "rateLimits has no primary")) }
                    return snap
                }
            }
        }
        throw QuotaError.notFound(L10n.t("codex app-server 未返回 rateLimits", en: "codex app-server returned no rateLimits"))
    }

    /// 解析一行 jsonl；返回 (事件时间, 快照)
    static func parse(_ data: Data, from url: URL) -> (Date, AccountSnapshot)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "event_msg",
              let pl = obj["payload"] as? [String: Any], pl["type"] as? String == "token_count",
              let rl = pl["rate_limits"] as? [String: Any] else { return nil }
        let date = LogWatcher.parseISO(obj["timestamp"] as? String)
            ?? ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date) ?? Date()
        var snap = AccountSnapshot(fetchedAt: date)
        func q(_ w: [String: Any]?, window: QuotaSnapshot.Window) -> QuotaSnapshot? {
            guard let w, let pct = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            var reset: Date?
            if let s = (w["resets_at"] as? NSNumber)?.doubleValue, s > 0 { reset = Date(timeIntervalSince1970: s) }
            else if let s = (w["resets_in_seconds"] as? NSNumber)?.doubleValue { reset = date.addingTimeInterval(s) }
            return QuotaSnapshot(window: window, usedPercent: pct, resetsAt: reset, total: nil, used: nil)
        }
        snap.primary = q(rl["primary"] as? [String: Any], window: .fiveHour)
        snap.weekly = q(rl["secondary"] as? [String: Any], window: .weekly)
        snap.planName = rl["plan_type"] as? String
        snap.limitReached = rl["rate_limit_reached_type"] as? String
        return (date, snap)
    }

    private func recentRollouts(limit: Int) throws -> [URL] {
        var files: [(Date, URL)] = []
        let fm = FileManager.default
        if let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let u as URL in en where u.lastPathComponent.hasPrefix("rollout-") && u.pathExtension == "jsonl" {
                let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                files.append((m, u))
            }
        }
        return files.sorted { $0.0 > $1.0 }.prefix(limit).map { $0.1 }
    }
}
