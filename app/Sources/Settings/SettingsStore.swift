import Combine
import AppKit

// MARK: - 容器 = 一家厂商的一种账户（对齐 PRD §9 ContainerConfig；其余字段从目录读取，不冗余存储）
struct ContainerConfig: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var providerID: String
    var shape: Int32              // 0 试管 / 1 酒瓶
    var visible: Bool
    var order: Int

    var def: ProviderDef? { ProviderCatalog.def(providerID) }
}

/// 窗口位置 + 所在屏幕的 frame（恢复时按 frame 找屏；找不到回默认位）
struct CodablePoint: Codable, Equatable {
    var x: CGFloat, y: CGFloat
    var sx: CGFloat, sy: CGFloat, sw: CGFloat, sh: CGFloat
}

/// 界面状态（非设置）的 key
enum SettingsKey {
    static let onboardingCompleted = "onboardingCompleted"
    static let firstLaunchAt = "firstLaunchAt"
    static let containers = "containers"
    static let sizeTier = "sizeTier"
    static let hudOnHover = "hudOnHover"
    static let logoVisible = "logoVisible"
    static let hideFromScreenCapture = "hideFromScreenCapture"
    static let windowLevel = "windowLevel"
    static let mouseThrough = "mouseThrough"
    static let siteByProvider = "siteByProvider"
    static let pollByProvider = "pollByProvider"
    static let uaOverrideByProvider = "uaOverrideByProvider"
    static let oauthGranted = "oauthGranted"
    static let language = "language"
    static let autoReadKeyFromOtherTools = "autoReadKeyFromOtherTools"
    static let localSources = "localSources"
    static let sourceDirs = "sourceDirs"
    static let launchAtLogin = "launchAtLogin"
    static let panelPositions = "panelPositions"
    static let all = [onboardingCompleted, firstLaunchAt, containers, sizeTier, hudOnHover, logoVisible, hideFromScreenCapture,
                      windowLevel, mouseThrough, siteByProvider, pollByProvider, uaOverrideByProvider, oauthGranted, language, autoReadKeyFromOtherTools,
                      localSources, sourceDirs, launchAtLogin, panelPositions]
}

// MARK: - 所有偏好的单一事实来源：SwiftUI 直接绑定；AppKit 侧订阅 SettingsStore.changed
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    static let changed = Notification.Name("SettingsDidChange")   // userInfo: ["key": String]

    private let d = UserDefaults.standard
    private var loading = true

    // 引导
    @Published var onboardingCompleted: Bool { didSet { persist(SettingsKey.onboardingCompleted, onboardingCompleted) } }
    @Published var firstLaunchAt: Date? { didSet { persist(SettingsKey.firstLaunchAt, firstLaunchAt) } }

    // 容器
    @Published var containers: [ContainerConfig] { didSet { persist(SettingsKey.containers, containers) } }

    // 显示（全局）
    @Published var sizeTier: Int { didSet { persist(SettingsKey.sizeTier, sizeTier) } }
    @Published var hudOnHover: Bool { didSet { persist(SettingsKey.hudOnHover, hudOnHover) } }
    @Published var logoVisible: Bool { didSet { persist(SettingsKey.logoVisible, logoVisible) } }
    @Published var hideFromScreenCapture: Bool { didSet { persist(SettingsKey.hideFromScreenCapture, hideFromScreenCapture) } }
    @Published var windowLevel: String { didSet { persist(SettingsKey.windowLevel, windowLevel) } }
    @Published var mouseThrough: Bool { didSet { persist(SettingsKey.mouseThrough, mouseThrough) } }

    // 账户（按 ProviderDef.id）
    @Published var siteByProvider: [String: String] { didSet { persist(SettingsKey.siteByProvider, siteByProvider) } }
    @Published var pollByProvider: [String: Int] { didSet { persist(SettingsKey.pollByProvider, pollByProvider) } }
    @Published var uaOverrideByProvider: [String: String] { didSet { persist(SettingsKey.uaOverrideByProvider, uaOverrideByProvider) } }
    /// 已显式授权读取 OAuth 登录凭据的厂商（如 Claude 订阅）；默认空
    @Published var oauthGranted: Set<String> { didSet { persist(SettingsKey.oauthGranted, oauthGranted) } }
    /// 界面语言："auto"（跟随系统，默认）/ "zh-Hans" / "en"
    @Published var language: String { didSet { persist(SettingsKey.language, language) } }
    @Published var autoReadKeyFromOtherTools: Bool { didSet { persist(SettingsKey.autoReadKeyFromOtherTools, autoReadKeyFromOtherTools) } }

    // 日志来源
    @Published var localSources: Set<String> { didSet { persist(SettingsKey.localSources, localSources) } }
    @Published var sourceDirs: [String: String] { didSet { persist(SettingsKey.sourceDirs, sourceDirs) } }

    // 通用
    @Published var launchAtLogin: Bool { didSet { persist(SettingsKey.launchAtLogin, launchAtLogin) } }

    // 界面状态
    @Published var panelPositions: [String: CodablePoint] { didSet { persist(SettingsKey.panelPositions, panelPositions) } }

    private init() {
        onboardingCompleted = d.bool(forKey: SettingsKey.onboardingCompleted)
        firstLaunchAt = d.object(forKey: SettingsKey.firstLaunchAt).map { Date(timeIntervalSince1970: ($0 as? NSNumber)?.doubleValue ?? 0) }
        containers = (d.data(forKey: SettingsKey.containers)).flatMap { try? JSONDecoder().decode([ContainerConfig].self, from: $0) } ?? []
        sizeTier = d.object(forKey: SettingsKey.sizeTier) == nil ? 1 : d.integer(forKey: SettingsKey.sizeTier)
        hudOnHover = d.object(forKey: SettingsKey.hudOnHover) == nil ? true : d.bool(forKey: SettingsKey.hudOnHover)
        logoVisible = d.object(forKey: SettingsKey.logoVisible) == nil ? true : d.bool(forKey: SettingsKey.logoVisible)
        hideFromScreenCapture = d.bool(forKey: SettingsKey.hideFromScreenCapture)
        windowLevel = d.string(forKey: SettingsKey.windowLevel) ?? "floating"
        mouseThrough = d.bool(forKey: SettingsKey.mouseThrough)
        siteByProvider = d.dictionary(forKey: SettingsKey.siteByProvider) as? [String: String] ?? [:]
        pollByProvider = d.dictionary(forKey: SettingsKey.pollByProvider) as? [String: Int] ?? [:]
        uaOverrideByProvider = d.dictionary(forKey: SettingsKey.uaOverrideByProvider) as? [String: String] ?? [:]
        oauthGranted = Set(d.stringArray(forKey: SettingsKey.oauthGranted) ?? [])
        language = d.string(forKey: SettingsKey.language) ?? "auto"
        autoReadKeyFromOtherTools = d.object(forKey: SettingsKey.autoReadKeyFromOtherTools) == nil ? true : d.bool(forKey: SettingsKey.autoReadKeyFromOtherTools)
        localSources = Set(d.stringArray(forKey: SettingsKey.localSources) ?? LogSource.allCases.map(\.id))
        sourceDirs = d.dictionary(forKey: SettingsKey.sourceDirs) as? [String: String] ?? [:]
        launchAtLogin = d.bool(forKey: SettingsKey.launchAtLogin)
        panelPositions = (d.data(forKey: SettingsKey.panelPositions)).flatMap { try? JSONDecoder().decode([String: CodablePoint].self, from: $0) } ?? [:]
        if firstLaunchAt == nil { firstLaunchAt = Date() }
        loading = false
    }

    private func persist(_ key: String, _ value: Any?) {
        guard !loading else { return }
        switch value {
        case let v as Bool: d.set(v, forKey: key)
        case let v as Int: d.set(v, forKey: key)
        case let v as String: d.set(v, forKey: key)
        case let v as Date: d.set(v.timeIntervalSince1970, forKey: key)
        case let v as Set<String>: d.set(Array(v).sorted(), forKey: key)
        case let v as [String: String]: d.set(v, forKey: key)
        case let v as [String: Int]: d.set(v, forKey: key)
        case let v as [ContainerConfig]:
            if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: key) }
        case let v as [String: CodablePoint]:
            if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: key) }
        default: break
        }
        NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["key": key])
    }

    // MARK: 便捷方法
    func container(_ id: UUID) -> ContainerConfig? { containers.first { $0.id == id } }
    func containers(for providerID: String) -> [ContainerConfig] { containers.filter { $0.providerID == providerID } }
    var sortedContainers: [ContainerConfig] { containers.sorted { $0.order < $1.order } }

    func addContainer(for providerID: String) -> ContainerConfig {
        let def = ProviderCatalog.def(providerID)!
        let c = ContainerConfig(id: UUID(), providerID: providerID, shape: def.defaultShape, visible: true,
                                order: (containers.map(\.order).max() ?? -1) + 1)
        containers.append(c)
        return c
    }

    func removeContainer(_ id: UUID) { containers.removeAll { $0.id == id } }

    func updateContainer(_ id: UUID, _ body: (inout ContainerConfig) -> Void) {
        guard let i = containers.firstIndex(where: { $0.id == id }) else { return }
        body(&containers[i])
    }

    /// 跳过 / 重置时的默认容器：智谱 + OpenAI
    func ensureDefaultContainers() {
        guard containers.isEmpty else { return }
        for pid in ProviderCatalog.defaultContainerProviderIDs { _ = addContainer(for: pid) }
    }

    func site(for providerID: String) -> String? { siteByProvider[providerID] }
    func pollInterval(for def: ProviderDef) -> Int { pollByProvider[def.id] ?? def.pollIntervalDefault }
    func userAgent(for def: ProviderDef) -> String? { uaOverrideByProvider[def.id] }

    func setPanelPosition(_ id: UUID, _ p: CodablePoint) { panelPositions[id.uuidString] = p }
    func panelPosition(_ id: UUID) -> CodablePoint? { panelPositions[id.uuidString] }

    /// 重置：清空本 app 域（Key 不删），下次启动重新引导。会逐项广播变更。
    func resetAll() {
        for key in SettingsKey.all { d.removeObject(forKey: key) }
        onboardingCompleted = false
        firstLaunchAt = Date()
        containers = []
        sizeTier = 1
        hudOnHover = true
        logoVisible = true
        hideFromScreenCapture = false
        windowLevel = "floating"
        mouseThrough = false
        siteByProvider = [:]
        pollByProvider = [:]
        uaOverrideByProvider = [:]
        oauthGranted = []
        language = "auto"
        autoReadKeyFromOtherTools = true
        localSources = Set(LogSource.allCases.map(\.id))
        sourceDirs = [:]
        launchAtLogin = false
        panelPositions = [:]
    }

    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }
}
