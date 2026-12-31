import Foundation
import AppKit

// MARK: - 日志来源（CLI 适配器）：全局自动检测，与容器无关；只决定排放动效与今日统计（spec §2.1）
enum LogSource: CaseIterable, Identifiable, Hashable {
    case claudeCode, piAgent, codex

    var id: String {
        switch self { case .claudeCode: return "claudeCode"; case .piAgent: return "piAgent"; case .codex: return "codex" }
    }
    var label: String {
        switch self { case .claudeCode: return "Claude Code"; case .piAgent: return "pi-agent"; case .codex: return "Codex" }
    }
    var kind: UsageEvent.Kind {
        switch self { case .claudeCode: return .claudeCode; case .piAgent: return .piAgent; case .codex: return .codex }
    }
    var defaultRoot: String {
        switch self {
        case .claudeCode: return NSHomeDirectory() + "/.claude/projects"
        case .piAgent: return NSHomeDirectory() + "/.pi/agent/sessions"
        case .codex: return NSHomeDirectory() + "/.codex/sessions"
        }
    }
    /// 设置里的目录覆盖优先
    func root() -> String {
        if let o = SettingsStore.shared.sourceDirs[id], !o.isEmpty { return o }
        return defaultRoot
    }
    static func from(kind: UsageEvent.Kind) -> LogSource {
        switch kind { case .claudeCode: return .claudeCode; case .piAgent: return .piAgent; case .codex: return .codex }
    }

    /// 本机是否有任何一个编码代理的日志目录（没有就不显示「今日 tokens」，液位只随额度接口更新）
    static var anyInstalled: Bool {
        allCases.contains { FileManager.default.fileExists(atPath: $0.root()) }
    }
}

// MARK: - 用量事件（Claude Code / pi-agent / Codex → 统一结构，驱动逐次排放 + 今日统计）
struct UsageEvent {
    enum Kind { case claudeCode, piAgent, codex }
    let kind: Kind
    let model: String           // 原始模型名
    let tokens: Int
    let time: Date
    var provider: String?       // pi-agent 的 provider / Codex 的 model_provider（若有）
    var kindName: String { LogSource.from(kind: kind).label }
}

final class LogWatcher {
    struct RateLimitUpdate { let date: Date; let snapshot: AccountSnapshot }

    private(set) var roots: [(UsageEvent.Kind, String)] = []
    private let queue = DispatchQueue(label: "tb.logs", qos: .utility)   // 解析在后台，回调切回主线程
    private var offsets: [String: UInt64] = [:]       // path → 已读字节
    private var mtime: [String: Date] = [:]
    private var codexTotals: [String: Int] = [:]      // codex: path → 上一次 total_token_usage
    private var codexModel: [String: String] = [:]
    private var seenRequestIDs = Set<String>()
    private(set) var scannedFiles = 0
    private(set) var lastScanMS = 0.0

    /// 探针模式（SourceDetector 用）：不派发到主线程，只同步收集到 probeEvents；不写 offset
    var isProbing = false
    private(set) var probeEvents: [UsageEvent] = []
    private(set) var probeSawCodexRateLimits = false

    var onEvent: ((UsageEvent) -> Void)?
    var onCodexRateLimits: ((RateLimitUpdate) -> Void)?

    init() {
        applySources(SettingsStore.shared.localSources)
    }

    /// 按"设置 → 数据源"里的开关重建根目录（已读 offset 保留，按路径索引）
    func applySources(_ ids: Set<String>) {
        roots = LogSource.allCases.filter { ids.contains($0.id) }.map { ($0.kind, $0.root()) }
    }

    // 时间戳：形如 2026-12-30T04:20:29.108Z（带毫秒）；缓存解析器，创建一次
    private static let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    static func parseISO(_ s: String?) -> Date? {
        guard let s else { return nil }
        return isoFrac.date(from: s) ?? iso.date(from: s)
    }

    /// 增量扫描；首次 backfill=true 时从头读取近 48 小时内修改过的文件（统计今日用量）。后台执行，完成后回主线程。
    func scan(backfill: Bool, completion: (() -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            self.scanSync(backfill: backfill)
            if let completion { DispatchQueue.main.async(execute: completion) }
        }
    }

    private func scanSync(backfill: Bool) {
        let t0 = Date()
        let fm = FileManager.default
        let since = Date().addingTimeInterval(-48 * 3600)
        var count = 0
        for (kind, root) in roots {
            guard let en = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            for case let url as URL in en where url.pathExtension == "jsonl" {
                count += 1
                guard let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let mod = rv.contentModificationDate, mod >= since, let size = rv.fileSize.map({ UInt64($0) }) else { continue }
                let path = url.path
                if let m = mtime[path], m == mod { continue }        // 没变
                if !isProbing { mtime[path] = mod }
                let off = offsets[path]
                var start: UInt64
                if let off, off <= size {
                    start = off
                } else {
                    // 新文件：回填时从头读；否则只读尾部，避免把历史一次性灌进动画
                    start = backfill ? 0 : (size > 1 << 20 ? size - (1 << 20) : 0)
                }
                guard start < size, let h = FileHandle(forReadingAtPath: path) else { continue }
                defer { try? h.close() }
                do {
                    try h.seek(toOffset: start)
                    let data = try h.read(upToCount: Int(size - start)) ?? Data()
                    self.process(data, kind: kind, path: path, from: start)
                } catch { continue }
                if !isProbing { offsets[path] = size }
            }
        }
        scannedFiles = count
        lastScanMS = Date().timeIntervalSince(t0) * 1000
        if seenRequestIDs.count > 5000 { seenRequestIDs.removeAll(keepingCapacity: true) }
        if DataHub.logEvents && !isProbing { print(String(format: "[scan] backfill=%@ files=%d offsets=%d %.0f ms", "\(backfill)", count, offsets.count, lastScanMS)) }
    }

    private func process(_ data: Data, kind: UsageEvent.Kind, path: String, from start: UInt64) {
        var events: [UsageEvent] = []
        var rateLimits: [RateLimitUpdate] = []
        var first = true
        var pos = data.startIndex
        while pos < data.endIndex {
            guard let nl = data[pos...].firstIndex(of: 0x0A) else { break }
            let line = data[pos..<nl]
            pos = data.index(after: nl)
            if first { first = false; if start > 0 { continue } }   // 起始处的半行丢弃
            // 关键字预过滤：跳过工具输出等绝大多数行，避免逐行 JSON 解析
            let quick: Bool
            switch kind {
            case .claudeCode: quick = Self.contains(line, "\"usage\"")
            case .piAgent:    quick = Self.contains(line, "\"assistant\"")
            case .codex:      quick = Self.contains(line, "\"token_count\"") || Self.contains(line, "\"turn_context\"")
            }
            guard quick, let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            switch kind {
            case .claudeCode: if let e = parseClaude(obj) { events.append(e) }
            case .piAgent:    if let e = parsePi(obj) { events.append(e) }
            case .codex:
                parseCodex(obj, path: path, events: &events, rateLimits: &rateLimits)
            }
        }
        if isProbing {
            probeEvents.append(contentsOf: events)
            if !rateLimits.isEmpty { probeSawCodexRateLimits = true }
            return
        }
        guard !events.isEmpty || !rateLimits.isEmpty else { return }
        DispatchQueue.main.async {
            rateLimits.forEach { self.onCodexRateLimits?($0) }
            events.forEach { self.onEvent?($0) }
        }
    }

    private static func contains(_ data: Data, _ needle: String) -> Bool {
        guard let bytes = needle.data(using: .utf8) else { return false }
        return data.range(of: bytes) != nil
    }

    private func parseClaude(_ o: [String: Any]) -> UsageEvent? {
        guard o["type"] as? String == "assistant", let m = o["message"] as? [String: Any], let u = m["usage"] as? [String: Any] else { return nil }
        let rid = (o["requestId"] as? String) ?? (m["id"] as? String) ?? UUID().uuidString
        guard !seenRequestIDs.contains(rid) else { return nil }       // 同一 requestId 多行共享 usage，去重
        seenRequestIDs.insert(rid)
        let n = { (k: String) in (u[k] as? NSNumber)?.intValue ?? 0 }
        let tokens = n("input_tokens") + n("output_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens")
        guard tokens > 0 else { return nil }
        let ts = Self.parseISO(o["timestamp"] as? String) ?? Date()
        return UsageEvent(kind: .claudeCode, model: m["model"] as? String ?? "?", tokens: tokens, time: ts)
    }

    private func parsePi(_ o: [String: Any]) -> UsageEvent? {
        guard o["type"] as? String == "message", let m = o["message"] as? [String: Any], m["role"] as? String == "assistant",
              let u = m["usage"] as? [String: Any] else { return nil }
        let rid = (m["responseId"] as? String) ?? UUID().uuidString
        guard !seenRequestIDs.contains(rid) else { return nil }
        seenRequestIDs.insert(rid)
        let tokens = (u["totalTokens"] as? NSNumber)?.intValue ?? 0
        guard tokens > 0 else { return nil }
        let ts = (m["timestamp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            ?? Self.parseISO(o["timestamp"] as? String) ?? Date()
        return UsageEvent(kind: .piAgent, model: m["model"] as? String ?? "?", tokens: tokens, time: ts, provider: m["provider"] as? String)
    }

    private func parseCodex(_ o: [String: Any], path: String, events: inout [UsageEvent], rateLimits: inout [RateLimitUpdate]) {
        if o["type"] as? String == "turn_context", let pl = o["payload"] as? [String: Any], let model = pl["model"] as? String {
            codexModel[path] = model
        }
        guard o["type"] as? String == "event_msg", let pl = o["payload"] as? [String: Any], pl["type"] as? String == "token_count" else { return }
        let ts = Self.parseISO(o["timestamp"] as? String) ?? Date()
        if let rl = pl["rate_limits"], !(rl is NSNull), let d = try? JSONSerialization.data(withJSONObject: o),
           let parsed = CodexRolloutQuota.parse(d, from: URL(fileURLWithPath: path)) {
            rateLimits.append(RateLimitUpdate(date: parsed.0, snapshot: parsed.1))
        }
        guard let info = pl["info"] as? [String: Any], let tot = info["total_token_usage"] as? [String: Any],
              let total = (tot["total_tokens"] as? NSNumber)?.intValue else { return }
        let prev = codexTotals[path] ?? 0
        codexTotals[path] = max(prev, total)
        let delta = total - prev
        guard delta > 0 else { return }
        events.append(UsageEvent(kind: .codex, model: codexModel[path] ?? "?", tokens: delta, time: ts, provider: (pl["model_provider"] as? String)))
    }
}

// MARK: - 数据中枢：目录驱动的 Channel + 接口定锚 + 日志驱动（PRD 3.4）
final class DataHub {
    final class Channel {
        let providerID: String
        let def: ProviderDef
        var plan: AccountSnapshot?
        var lastError: String?
        var lastOKAt: Date?
        var todayTokens = 0
        var lastLocalEvent = Date.distantPast
        var lastRefillAt = Date.distantPast
        var quota: QuotaSource?
        var keySource: String?
        var pollInterval: TimeInterval
        var lastPoll = Date.distantPast
        var inFlight = false
        var pendingEventPoll = false
        var wantPollSoon = false          // 回填后追拉
        weak var sim: LiquidSimulation?

        init(providerID: String, def: ProviderDef) {
            self.providerID = providerID
            self.def = def
            pollInterval = TimeInterval(def.pollIntervalDefault)
        }

        var isOpenAI: Bool { providerID == ProviderCatalog.openai.id }
        var needsKey: Bool { def.needsKey }
        var capacityEstimate: Float { def.capacityEstimate }
        var color: SIMD4<Float> { def.color }
        var primary: QuotaSnapshot? { plan?.primary }
        var isLive: Bool { plan != nil }
        var isConfigured: Bool { quota != nil }
        var displayName: String {
            if isOpenAI, let p = plan?.planName, !p.isEmpty { return "ChatGPT · \(p.capitalized)" }
            return def.displayName
        }
    }

    private(set) var channels: [String: Channel] = [:]
    /// 回填期间到达、但容器尚未创建（首启预检中）的事件：按厂商缓冲，容器创建后回放
    private var pendingBackfill: [String: [UsageEvent]] = [:]
    let logs = LogWatcher()
    private var timer: Timer?
    private var lastScan = Date.distantPast
    private var started = false
    private var isBackfilling = true
    private(set) var backfillDone = false
    var onRefreshed: ((Channel) -> Void)?
    var onDropped: ((UsageEvent, String?) -> Void)?   // 路由无容器：event, providerID

    static let logEvents = ProcessInfo.processInfo.environment["TB_LOG_EVENTS"] != nil

    init() {
        logs.onEvent = { [weak self] e in self?.handle(e) }
        logs.onCodexRateLimits = { [weak self] u in
            guard let self, let ch = self.channels[ProviderCatalog.openai.id] else { return }
            self.apply(u.snapshot, to: ch)
            if !self.isBackfilling { self.onRefreshed?(ch) }
        }
    }

    func channel(_ providerID: String) -> Channel? { channels[providerID] }

    /// 按容器列表增删 Channel（目录顺序）。poll=false 时只创建不轮询（调用方先绑定 sim 再 pollNew）
    func syncContainers(_ providerIDs: [String], pollNow: Bool = true) {
        for id in providerIDs where channels[id] == nil {
            guard let def = ProviderCatalog.def(id) else { continue }
            let ch = Channel(providerID: id, def: def)
            channels[id] = ch
            configure(ch)
            if let pend = pendingBackfill.removeValue(forKey: id) { for e in pend { apply(e, to: ch) } }
            if pollNow && started { poll(ch, force: true) }   // 引导 / 设置里新增的容器立即拉一次
        }
        channels = channels.filter { providerIDs.contains($0.key) }
    }

    /// 还没轮询过的 Channel 立即拉一次（容器面板创建并绑定 sim 之后调用）
    func pollNew() {
        for ch in channels.values where ch.lastPoll == .distantPast && ch.isConfigured { poll(ch, force: true) }
    }

    /// Key / 站点 / 轮询间隔 / 自动读取开关变化后重建额度源并立即拉一次
    func reconfigure(_ providerID: String? = nil) {
        for (id, ch) in channels where providerID == nil || providerID == id {
            configure(ch)
            poll(ch, force: true)
        }
    }

    private func configure(_ ch: Channel) {
        let def = ch.def
        let site = SettingsStore.shared.site(for: def.id)
        ch.pollInterval = TimeInterval(SettingsStore.shared.pollInterval(for: def))
        switch def.key {
        case .none:
            ch.quota = def.makeQuotaSource(QuotaSourceConfig(key: nil, host: def.host(for: site), userAgent: nil))
            ch.keySource = nil
        case .apiKey:
            if let r = KeyStore.shared.resolve(for: def) {
                ch.quota = def.makeQuotaSource(QuotaSourceConfig(key: r.key, host: def.host(for: site), userAgent: SettingsStore.shared.userAgent(for: def)))
                ch.keySource = r.source
            } else {
                ch.quota = nil
                ch.keySource = nil
            }
        case .oauth(let service, let file, _):
            if SettingsStore.shared.oauthGranted.contains(def.id) {
                // 每次请求现读：token 会过期、由 Claude Code 刷新
                ch.quota = def.makeQuotaSource(QuotaSourceConfig(key: nil, host: def.defaultHost, userAgent: nil,
                                                                 tokenProvider: { OAuthCredentials.read(service: service, file: file)?.token }))
                ch.keySource = L10n.t("Claude Code 登录凭据（现读）", en: "Claude Code credentials (read on demand)")
            } else if let k = KeyStore.shared.stored(for: def.id) {
                ch.quota = def.makeQuotaSource(QuotaSourceConfig(key: k, host: def.defaultHost, userAgent: nil))
                ch.keySource = L10n.t("手动粘贴（会过期）", en: "pasted manually (expires)")
            } else {
                ch.quota = nil
                ch.keySource = nil
            }
        }
    }

    func start() {
        logs.applySources(SettingsStore.shared.localSources)
        logs.scan(backfill: true) { [weak self] in           // 回填近 48h 文件：后台解析，只统计今日事件，不做动画
            guard let self else { return }
            self.isBackfilling = false
            self.backfillDone = true
            for ch in self.channels.values { self.onRefreshed?(ch) }
        }
        for ch in channels.values { poll(ch, force: true) }
        started = true
        timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        timer?.invalidate(); timer = nil
    }

    private func tick() {
        let now = Date()
        if now.timeIntervalSince(lastScan) >= 2 {
            lastScan = now
            logs.scan(backfill: false)
            checkResets()
        }
        for ch in channels.values {
            guard ch.isConfigured, !ch.inFlight else { continue }
            let since = now.timeIntervalSince(ch.lastPoll)
            if ch.isOpenAI {
                if since >= min(ch.pollInterval, 30) { refreshCodex(ch) }
            } else if since >= ch.pollInterval || ((ch.pendingEventPoll || ch.wantPollSoon) && since >= 30) {
                poll(ch, force: false)
            }
        }
    }

    /// 轮询额度接口（本地事件后的追加请求限频 30 s）
    func poll(_ ch: Channel, force: Bool) {
        guard let q = ch.quota, !ch.inFlight else { return }
        if !force && Date().timeIntervalSince(ch.lastPoll) < 30 { return }
        ch.lastPoll = Date()
        ch.pendingEventPoll = false
        ch.wantPollSoon = false
        ch.inFlight = true
        q.fetch { [weak self, weak ch] result in
            guard let self, let ch else { return }
            ch.inFlight = false
            switch result {
            case .success(let snap):
                ch.lastError = nil; ch.lastOKAt = Date()
                self.apply(snap, to: ch)
            case .failure(let err):
                ch.lastError = (err as? QuotaError)?.errorDescription ?? (err as NSError).localizedDescription
            }
            self.onRefreshed?(ch)
        }
    }

    /// 接口定锚：液位向权威值校正；窗口已过重置时刻 → 按回满处理（PRD 4.2），等下一份快照（HUD 显示 重置 —）
    func apply(_ snap: AccountSnapshot, to ch: Channel) {
        if let previous = ch.plan {
            if snap.fetchedAt < previous.fetchedAt { return }
            // Codex rollout 里同一份快照会被反复读到：已经回填过就不要再动
            if snap.fetchedAt == previous.fetchedAt && previous.primary == nil { return }
        }
        ch.plan = snap
        guard let p = snap.primary else { return }
        let now = Date()
        if let r = p.resetsAt, r <= now {
            refill(ch)
        } else if let sim = ch.sim {
            // 本地刚有排放、而接口还没跟上时，不要把液位顶回去（避免抖动）
            let localAgo = now.timeIntervalSince(ch.lastLocalEvent)
            if !ch.isOpenAI && p.level > sim.targetLevel + 0.02 && localAgo < 90 { return }
            sim.anchor(level: p.level, resetAt: p.resetsAt)
        }
    }

    private func refill(_ ch: Channel) {
        let alreadyWaiting = ch.plan?.primary == nil
        ch.plan?.primary = nil              // 5h 窗视为已回满，等下一份快照
        if !alreadyWaiting {                // 只在第一次回填时播动效
            ch.sim?.anchor(level: 1, resetAt: nil, refill: true)
            ch.lastRefillAt = Date()
        }
        ch.wantPollSoon = true              // 30 s 限频后再拉一次，不等满一个周期
    }

    /// 到达重置时刻：联网的立即拉接口（Codex 走 refreshCodex 周期）
    private func checkResets() {
        let now = Date()
        for ch in channels.values {
            guard let p = ch.primary, let r = p.resetsAt, r <= now else { continue }
            if ch.isOpenAI { refreshCodex(ch) } else { poll(ch, force: true) }
        }
    }

    private func refreshCodex(_ ch: Channel) {
        guard !ch.inFlight else { return }
        ch.lastPoll = Date()
        ch.inFlight = true
        ch.quota?.fetch { [weak self, weak ch] result in
            guard let self, let ch else { return }
            ch.inFlight = false
            switch result {
            case .success(let snap): ch.lastError = nil; ch.lastOKAt = Date(); self.apply(snap, to: ch)
            case .failure(let err): ch.lastError = (err as? QuotaError)?.errorDescription ?? L10n.t("未找到 rollout 额度", en: "No rate_limits found in rollouts")
            }
            self.onRefreshed?(ch)
        }
    }

    // MARK: 日志事件 → 路由 → 排放
    private func handle(_ e: UsageEvent) {
        guard let pid = ProviderCatalog.route(e) else {
            onDropped?(e, nil)
            return
        }
        guard let ch = channels[pid] else {
            if isBackfilling { pendingBackfill[pid, default: []].append(e) }   // 容器还没创建：先缓冲
            else { onDropped?(e, pid) }
            return
        }
        apply(e, to: ch)
    }

    private func apply(_ e: UsageEvent, to ch: Channel) {
        guard Calendar.current.isDateInToday(e.time) else { return }
        ch.todayTokens += e.tokens
        guard let sim = ch.sim, !isBackfilling else { return }
        ch.lastLocalEvent = Date()
        if !ch.isOpenAI {
            sim.consume(tokens: e.tokens, capacity: ch.capacityEstimate)
            ch.pendingEventPoll = true
        }
        if DataHub.logEvents { print("[event] \(e.kindName) \(e.model) \(e.tokens) tok → \(ch.providerID)") }
    }

    // MARK: 设置页状态行
    func statusLine(_ ch: Channel) -> String {
        if let err = ch.lastError { return "⚠ " + L10n.t("离线 · ", en: "Offline · ") + err }
        if let p = ch.primary {
            var s = "● " + L10n.t("已连接 · 5h 已用 \(Int(p.usedPercent.rounded()))%", en: "5h \(Int(p.usedPercent.rounded()))% used")
            if let r = p.resetsAt { s += " · " + L10n.t("\(fmtCountdown(max(0, r.timeIntervalSinceNow)))后重置", en: "resets in \(fmtCountdown(max(0, r.timeIntervalSinceNow)))") }
            if let w = ch.plan?.weekly { s += " · " + L10n.t("周已用 \(Int(w.usedPercent.rounded()))%", en: "week \(Int(w.usedPercent.rounded()))% used") }
            return s
        }
        if ch.isLive { return "○ " + L10n.t("窗口已重置 · 满格，等待下一次 \(ch.def.vendorName) 响应", en: "Window reset · full, waiting for \(ch.def.vendorName) to respond") }
        if ch.def.key.isOAuth && !ch.isConfigured { return "○ " + L10n.t("模拟模式 · 需要授权读取 Claude Code 登录凭据", en: "Demo mode · needs access to Claude Code credentials") }
        if ch.needsKey && !ch.isConfigured { return "○ " + L10n.t("模拟模式 · 需要 API Key", en: "Demo mode · API key needed") }
        if ch.lastOKAt == nil { return "○ " + L10n.t("等待首次刷新…", en: "Waiting for first refresh…") }
        return "○ " + L10n.t("等待刷新", en: "Waiting")
    }
}
