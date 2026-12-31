import SwiftUI
import AppKit
import Combine

// MARK: - 给 SwiftUI 的响应式状态：检测结果 + 1 Hz 心跳（驱动状态行刷新）
final class UIState: ObservableObject {
    @Published var report: DetectionReport?
    @Published var detecting = false
    @Published var tick = 0

    func detect() {
        guard !detecting else { return }
        detecting = true
        SourceDetector.detect { [weak self] r in
            self?.report = r
            self?.detecting = false
        }
    }
}

// MARK: - 共用小组件
enum SettingsUI {
    static func logo(_ asset: String?) -> NSImage? {
        guard let asset, let url = ShaderSupport.find(asset + ".png", in: "Assets") else { return nil }
        return NSImage(contentsOf: url)
    }

    static func logoView(_ def: ProviderDef, size: CGFloat = 24) -> some View {
        Group {
            if let img = logo(def.logoAsset) { Image(nsImage: img).resizable().scaledToFit() }
            else { RoundedRectangle(cornerRadius: size * 0.22).fill(def.swiftUIColor) }
        }
        .frame(width: size, height: size)
    }
}

extension ProviderDef {
    var swiftUIColor: Color { Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z)) }
}

// MARK: - Mole 风格排版：分组小标题 → 行（粗标题 + 一行说明 + 右侧控件）
private let rowTitle = Font.system(size: 15, weight: .semibold)
private let rowDesc = Font.system(size: 13)

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundColor(.secondary)
                .padding(.top, 18).padding(.bottom, 4)
            content()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var desc: String? = nil
    var icon: AnyView? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            if let icon { icon }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(rowTitle)
                if let desc { Text(desc).font(rowDesc).foregroundColor(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 12)
            control().layoutPriority(1)   // 控件列保持理想宽度，让说明文字截断而不是挤扁按钮
        }
        .frame(minHeight: 44)
    }
}

// MARK: - 「验证并保存」逻辑（引导行内 / 设置行共用）
final class KeyEntryModel: ObservableObject {
    @Published var keyText = ""
    @Published var showKey = false
    @Published var outcome: VerifyOutcome?
    @Published var verifying = false

    var canVerify: Bool { !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !verifying }

    func verifyAndSave(def: ProviderDef, settings: SettingsStore) {
        let key = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        verifying = true
        outcome = nil
        KeyVerifier.verify(def: def, key: key, site: settings.site(for: def.id), userAgent: settings.userAgent(for: def)) { [weak self] out in
            self?.verifying = false
            self?.outcome = out
            if case .ok = out { self?.save(key, for: def) }
        }
    }

    func saveOffline(def: ProviderDef) {
        save(keyText.trimmingCharacters(in: .whitespacesAndNewlines), for: def)
        outcome = nil
    }

    /// OAuth 类账户：显式授权 → 用 Claude Code 登录凭据（现读）验证一次
    func authorize(def: ProviderDef, settings: SettingsStore) {
        verifying = true
        outcome = nil
        KeyVerifier.authorize(def: def, settings: settings) { [weak self] out in
            self?.verifying = false
            self?.outcome = out
        }
    }

    private func save(_ key: String, for def: ProviderDef) {
        do { try KeyStore.shared.set(key, for: def.id) }
        catch { outcome = .invalidResponse(L10n.t("保存失败：", en: "Save failed: ") + error.localizedDescription) }
    }

    /// 验证结果旁的可操作链接（Kimi 403 → 以 CLI 身份重试；网络不通 → 仍然保存）
    @ViewBuilder func outcomeActions(for def: ProviderDef, settings: SettingsStore) -> some View {
        if let outcome {
            if case .http(403) = outcome, def.id == ProviderCatalog.kimi.id {
                Button(L10n.t("以 Kimi CLI 身份重试", en: "Retry as Kimi CLI")) { [weak self] in
                    settings.uaOverrideByProvider[def.id] = KimiCodingQuota.kimiCLIUserAgent
                    self?.verifyAndSave(def: def, settings: settings)
                }.buttonStyle(.link).font(.caption)
            }
            if case .network = outcome {
                Button(L10n.t("仍然保存", en: "Save anyway")) { [weak self] in self?.saveOffline(def: def) }.buttonStyle(.link).font(.caption)
            }
        }
    }
}

// MARK: - 引导里的 Key 输入（竖排，展开在厂商行下方）
struct KeyEntryView: View {
    let def: ProviderDef
    @ObservedObject var settings: SettingsStore
    @ObservedObject var ui: UIState
    @StateObject private var model = KeyEntryModel()
    @State private var manual = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if def.key.isOAuth {
                oauthSection
                DisclosureGroup(L10n.t("手动粘贴 accessToken（会过期，不推荐）", en: "Paste accessToken manually (expires; not recommended)"), isExpanded: $manual) {
                    standardEntry.padding(.top, 6)
                }.font(.system(size: 12))
            } else {
                standardEntry
            }
            if let o = model.outcome {
                HStack(spacing: 12) {
                    Text(o.summary).font(.callout).foregroundColor(o.isOK ? .green : .orange)
                    model.outcomeActions(for: def, settings: settings)
                }
            }
        }
        .onChange(of: model.keyText) { model.outcome = nil }
    }

    private var oauthSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("读取 Claude Code 的登录凭据（accessToken），只用于向 api.anthropic.com 查询用量，不保存。",
                        en: "Reads Claude Code's OAuth accessToken, used only to query api.anthropic.com; never saved."))
                .font(.callout).foregroundColor(.secondary)
            HStack(spacing: 8) {
                Button(settings.oauthGranted.contains(def.id) ? L10n.t("重新验证", en: "Verify again") : L10n.t("授权并验证", en: "Authorize & verify")) {
                    model.authorize(def: def, settings: settings)
                }.buttonStyle(.link)
                if model.verifying { ProgressView().scaleEffect(0.6) }
            }
        }
    }

    private var standardEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("在 \(def.vendorName) 控制台复制 API Key，粘贴到下面。", en: "Copy your API key from the \(def.vendorName) console and paste it here.")).font(.callout)
            if !def.sites.isEmpty {
                Picker(L10n.t("站点", en: "Site"), selection: Binding(get: { settings.site(for: def.id) ?? def.defaultSite },
                                                                      set: { settings.siteByProvider[def.id] = $0 })) {
                    ForEach(def.sites) { Text("\($0.name)（\($0.hostLabel)）").tag($0.id) }
                }
                .pickerStyle(.radioGroup).horizontalRadioGroupLayout()
            }
            HStack(spacing: 8) {
                keyField.frame(width: 260)
                Button(model.showKey ? L10n.t("隐藏", en: "Hide") : L10n.t("显示", en: "Show")) { model.showKey.toggle() }.buttonStyle(.link)
                Button(L10n.t("验证并保存", en: "Verify & save")) { model.verifyAndSave(def: def, settings: settings) }.disabled(!model.canVerify)
                if model.verifying { ProgressView().scaleEffect(0.6) }
            }
        }
    }

    @ViewBuilder private var keyField: some View {
        if model.showKey { TextField(placeholder, text: $model.keyText) } else { SecureField(placeholder, text: $model.keyText) }
    }
    private var placeholder: String {
        if let k = KeyStore.shared.stored(for: def.id) { return KeyStore.mask(k) }
        return "API Key"
    }
}

extension VerifyOutcome {
    var isOK: Bool { if case .ok = self { return true }; return false }
}

// MARK: - 设置窗口内容：顶栏（分段 Tab + 关闭）+ 三个 Tab
struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var ui: UIState
    let hub: DataHub
    var actions: Actions
    var onClose: () -> Void
    @State private var tab: Int

    struct Actions {
        var removeContainer: (UUID) -> Void
        var resetPositions: () -> Void
        var reopenOnboarding: () -> Void
        var resetAll: () -> Void
    }

    init(settings: SettingsStore, ui: UIState, hub: DataHub, actions: Actions, onClose: @escaping () -> Void, initialTab: Int = 0) {
        self.settings = settings
        self.ui = ui
        self.hub = hub
        self.actions = actions
        self.onClose = onClose
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Spacer()
                Picker("", selection: $tab) {
                    Text(L10n.t("通用", en: "General")).tag(0)
                    Text(L10n.t("容器", en: "Containers")).tag(1)
                    Text(L10n.t("账户", en: "Accounts")).tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                closeButton
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch tab {
                    case 1: ContainersTab(settings: settings, hub: hub, actions: actions)
                    case 2: SourcesTab(settings: settings, ui: ui, hub: hub)
                    default: GeneralTab(settings: settings, actions: actions)
                    }
                }
                .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 560, height: 560)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .onExitCommand { onClose() }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
    }
}

// MARK: Tab 通用
struct GeneralTab: View {
    @ObservedObject var settings: SettingsStore
    var actions: SettingsView.Actions
    @State private var reonboardConfirm = false
    @State private var resetConfirm = false

    var body: some View {
        SettingsSection(title: L10n.t("通用", en: "General")) {
            SettingsRow(title: L10n.t("语言", en: "Language"), desc: L10n.t("切换后立即生效", en: "Applies immediately")) {
                Picker("", selection: $settings.language) {
                    Text(L10n.t("跟随系统", en: "System")).tag("auto")
                    Text("简体中文").tag("zh-Hans")
                    Text("English").tag("en")
                }.labelsHidden().fixedSize()
            }
            SettingsRow(title: L10n.t("自动读取 Kimi CLI 的 Key", en: "Read Kimi CLI's key automatically"),
                        desc: L10n.t("从 ~/.kimi/config.toml 读取；智谱 Key 需手动填写", en: "From ~/.kimi/config.toml; Zhipu key must be entered manually")) {
                Toggle("", isOn: $settings.autoReadKeyFromOtherTools).labelsHidden().toggleStyle(.switch)
            }
        }
        SettingsSection(title: L10n.t("引导与重置", en: "Onboarding & Reset")) {
            SettingsRow(title: L10n.t("重新引导", en: "Rerun onboarding"), desc: L10n.t("重新走一遍首次启动的设置", en: "Go through the first-run setup again")) {
                Button(L10n.t("打开", en: "Open")) { reonboardConfirm = true }
            }
            SettingsRow(title: L10n.t("重置设置", en: "Reset settings"), desc: L10n.t("清除设置、容器与窗口位置，不删除 Key", en: "Clear settings, containers and positions; keys are kept")) {
                Button(L10n.t("重置…", en: "Reset…"), role: .destructive) { resetConfirm = true }
            }
        }
        .alert(L10n.t("重新引导？", en: "Rerun onboarding?"), isPresented: $reonboardConfirm) {
            Button(L10n.t("取消", en: "Cancel"), role: .cancel) {}
            Button(L10n.t("重新引导", en: "Rerun onboarding")) { actions.reopenOnboarding() }
        } message: { Text(L10n.t("现有设置保留。", en: "Your settings are kept.")) }
        .alert(L10n.t("重置所有设置？", en: "Reset all settings?"), isPresented: $resetConfirm) {
            Button(L10n.t("取消", en: "Cancel"), role: .cancel) {}
            Button(L10n.t("重置", en: "Reset"), role: .destructive) { actions.resetAll() }
        } message: { Text(L10n.t("重置后将重新显示引导。", en: "Onboarding will show again after reset.")) }
    }
}

// MARK: Tab 容器
struct ContainersTab: View {
    @ObservedObject var settings: SettingsStore
    let hub: DataHub
    var actions: SettingsView.Actions
    @State private var removeTarget: ContainerConfig?

    private var available: [ProviderDef] { ProviderCatalog.all.filter { d in !settings.containers.contains { $0.providerID == d.id } } }

    var body: some View {
        SettingsSection(title: L10n.t("容器", en: "Containers")) {
            ForEach(settings.sortedContainers) { c in row(c) }
            SettingsRow(title: L10n.t("添加容器", en: "Add container"),
                        desc: available.isEmpty ? L10n.t("全部已添加", en: "All added") : available.map { L10n.t($0.displayNameZH, en: $0.displayNameEN) }.joined(separator: " · "),
                        icon: AnyView(Image(systemName: "plus.circle").font(.system(size: 15)).foregroundColor(.secondary).frame(width: 22))) {
                Menu(L10n.t("+ 添加", en: "+ Add")) {
                    ForEach(available) { def in Button(def.displayName) { _ = settings.addContainer(for: def.id) } }
                }.disabled(available.isEmpty).fixedSize()
            }
        }
        SettingsSection(title: L10n.t("显示", en: "Display")) {
            SettingsRow(title: L10n.t("大小", en: "Size")) {
                Picker("", selection: $settings.sizeTier) {
                    Text(L10n.t("小", en: "Small")).tag(0); Text(L10n.t("中", en: "Medium")).tag(1); Text(L10n.t("大", en: "Large")).tag(2)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingsRow(title: L10n.t("悬停显示详情", en: "Details on hover")) {
                Toggle("", isOn: $settings.hudOnHover).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: L10n.t("漂浮 logo", en: "Floating logo")) {
                Toggle("", isOn: $settings.logoVisible).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: L10n.t("录屏与屏幕共享时隐藏", en: "Hide during screen recording & sharing")) {
                Toggle("", isOn: $settings.hideFromScreenCapture).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: L10n.t("窗口位置", en: "Window positions"), desc: L10n.t("所有容器回到主屏左侧并排", en: "Put all containers back in a row on the left")) {
                Button(L10n.t("重置", en: "Reset")) { actions.resetPositions() }
            }
        }
        .alert(L10n.t("移除容器？", en: "Remove container?"), isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } })) {
            Button(L10n.t("取消", en: "Cancel"), role: .cancel) { removeTarget = nil }
            Button(L10n.t("移除", en: "Remove"), role: .destructive) { if let c = removeTarget { actions.removeContainer(c.id) }; removeTarget = nil }
        } message: { Text(L10n.t("移除后不再跟踪 \(removeTarget?.def?.displayName ?? "")；Key 保留。", en: "\(removeTarget?.def?.displayName ?? "") will no longer be tracked; its key is kept.")) }
    }

    private func row(_ c: ContainerConfig) -> some View {
        let only = settings.containers.count == 1
        let ch = hub.channel(c.providerID)
        return SettingsRow(title: c.def?.displayName ?? c.providerID,
                           desc: LogSource.anyInstalled ? L10n.t("今日 \(fmtTokens(Float(ch?.todayTokens ?? 0))) tokens", en: "\(fmtTokens(Float(ch?.todayTokens ?? 0))) tokens today") : nil,
                           icon: c.def.map { AnyView(SettingsUI.logoView($0, size: 22)) }) {
            HStack(spacing: 12) {
                Picker("", selection: Binding(get: { Int(c.shape) }, set: { v in settings.updateContainer(c.id) { $0.shape = Int32(v) } })) {
                    Text(L10n.t("试管", en: "Tube")).tag(0); Text(L10n.t("酒瓶", en: "Bottle")).tag(1)
                }.labelsHidden().fixedSize()
                Toggle("", isOn: Binding(get: { c.visible }, set: { v in settings.updateContainer(c.id) { $0.visible = v } }))
                    .labelsHidden().toggleStyle(.switch).disabled(only)
                Button { removeTarget = c } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).disabled(only).help(L10n.t("移除", en: "Remove"))
            }
        }
    }
}

// MARK: Tab 账户
struct SourcesTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var ui: UIState
    let hub: DataHub
    @State private var deleteTarget: ProviderDef?

    var body: some View {
        Group {
            ForEach(settings.sortedContainers) { c in
                if let def = c.def { VendorSection(def: def, settings: settings, ui: ui, hub: hub, onDelete: { deleteTarget = def }) }
            }
            if settings.containers.isEmpty {
                Text(L10n.t("还没有账户。到「容器」Tab 添加一家厂商。", en: "No accounts yet. Add a vendor in the Containers tab."))
                    .font(rowDesc).foregroundColor(.secondary).padding(.horizontal, 24)
            }
        }
        .alert(L10n.t("删除 Key？", en: "Delete key?"), isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button(L10n.t("取消", en: "Cancel"), role: .cancel) { deleteTarget = nil }
            Button(L10n.t("删除", en: "Delete"), role: .destructive) { if let d = deleteTarget { KeyStore.shared.delete(for: d.id) }; deleteTarget = nil }
        } message: { Text(L10n.t("删除后该厂商回到模拟模式。", en: "This vendor falls back to demo mode.")) }
    }
}

struct VendorSection: View {
    let def: ProviderDef
    @ObservedObject var settings: SettingsStore
    @ObservedObject var ui: UIState
    let hub: DataHub
    var onDelete: () -> Void
    @State private var reverify = false
    @State private var reverifyOutcome: VerifyOutcome?
    @State private var reverifying = false

    private var ch: DataHub.Channel? { hub.channel(def.id) }

    private var credentialLine: String {
        if settings.oauthGranted.contains(def.id) {
            return ch?.keySource.map { L10n.t("已授权 · ", en: "Authorized · ") + $0 } ?? L10n.t("已授权", en: "Authorized")
        }
        if KeyStore.shared.stored(for: def.id) != nil { return L10n.t("手动粘贴（会过期）", en: "Pasted manually (expires)") }
        return L10n.t("需要授权读取 Claude Code 登录凭据", en: "Needs authorization to read Claude Code credentials")
    }

    var body: some View {
        SettingsSection(title: def.displayName) {
            SettingsRow(title: L10n.t("额度", en: "Quota"), desc: ch.map { hub.statusLine($0) + (LogSource.anyInstalled ? L10n.t(" · 今日 \(fmtTokens(Float($0.todayTokens)))", en: " · \(fmtTokens(Float($0.todayTokens))) today") : "") } ?? "—") {
                Button(L10n.t("刷新", en: "Refresh")) { hub.reconfigure(def.id) }
            }
            if def.key.isOAuth {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsRow(title: L10n.t("登录凭据", en: "Login credentials"), desc: credentialLine) {
                        HStack(spacing: 8) {
                            if settings.oauthGranted.contains(def.id) {
                                Button(L10n.t("重新验证", en: "Verify again")) { reverify = true }
                                Button(L10n.t("撤销", en: "Revoke"), role: .destructive) { settings.oauthGranted.remove(def.id) }
                            } else {
                                Button(L10n.t("授权并验证", en: "Authorize & verify")) { reverify = true }
                            }
                            if reverifying { ProgressView().scaleEffect(0.6) }
                        }
                    }
                    if let o = reverifyOutcome {
                        Text(o.summary).font(rowDesc).foregroundColor(o.isOK ? .green : .orange).padding(.horizontal, 24)
                    }
                }
                if !settings.oauthGranted.contains(def.id) {
                    KeyRow(def: def, settings: settings, ui: ui, hub: hub, onDelete: onDelete, title: L10n.t("手动 accessToken", en: "Manual accessToken"), placeholder: L10n.t("粘贴 accessToken", en: "Paste accessToken"))
                }
            } else if def.needsKey {
                KeyRow(def: def, settings: settings, ui: ui, hub: hub, onDelete: onDelete)
                if !def.sites.isEmpty {
                    SettingsRow(title: L10n.t("站点", en: "Site")) {
                        Picker("", selection: Binding(get: { settings.site(for: def.id) ?? def.defaultSite }, set: { settings.siteByProvider[def.id] = $0 })) {
                            ForEach(def.sites) { Text($0.name).tag($0.id) }
                        }.labelsHidden().fixedSize()
                    }
                }
                if def.id != ProviderCatalog.openai.id {
                    SettingsRow(title: L10n.t("轮询间隔", en: "Polling")) {
                        Picker("", selection: Binding(get: { settings.pollInterval(for: def) }, set: { settings.pollByProvider[def.id] = $0 })) {
                            Text(L10n.t("每 1 分钟", en: "Every 1 min")).tag(60); Text(L10n.t("每 2 分钟", en: "Every 2 min")).tag(120)
                            Text(L10n.t("每 3 分钟", en: "Every 3 min")).tag(180); Text(L10n.t("每 5 分钟", en: "Every 5 min")).tag(300)
                        }.labelsHidden().fixedSize()
                    }
                }
            }
        }
        .onChange(of: reverify) { _, on in
            guard on else { return }
            reverify = false
            reverifying = true
            KeyVerifier.authorize(def: def, settings: settings) { out in reverifyOutcome = out; reverifying = false }
        }
    }
}

/// 设置里的 Key 行：标题 + 来源，右侧输入框 + 验证 + 删除
struct KeyRow: View {
    let def: ProviderDef
    @ObservedObject var settings: SettingsStore
    @ObservedObject var ui: UIState
    let hub: DataHub
    var onDelete: () -> Void
    var title: String = "API Key"
    var placeholder: String = L10n.t("粘贴 API Key", en: "Paste API key")
    @StateObject private var model = KeyEntryModel()

    private var sourceLine: String {
        if let k = KeyStore.shared.stored(for: def.id) { return L10n.t("已保存 ", en: "Saved ") + KeyStore.mask(k, dots: 6) }
        if let s = hub.channel(def.id)?.keySource {
            if s.hasPrefix(L10n.t("Claude Code 登录凭据", en: "Claude Code credentials")) { return L10n.t("来自 Claude Code 登录凭据（现读）", en: "From Claude Code credentials (read on demand)") }
            return L10n.t("来自 ", en: "From ") + s
        }
        return L10n.t("尚未填写", en: "Not set")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsRow(title: title, desc: sourceLine) {
                HStack(spacing: 8) {
                    Group { if model.showKey { TextField(placeholder, text: $model.keyText) } else { SecureField(placeholder, text: $model.keyText) } }
                        .textFieldStyle(.roundedBorder).frame(width: 180)
                        .onSubmit { if model.canVerify { model.verifyAndSave(def: def, settings: settings) } }
                    Button { model.showKey.toggle() } label: { Image(systemName: model.showKey ? "eye.slash" : "eye") }.buttonStyle(.borderless).help(L10n.t("显示 / 隐藏", en: "Show / hide"))
                    Button(L10n.t("验证并保存", en: "Verify & save")) { model.verifyAndSave(def: def, settings: settings) }.disabled(!model.canVerify)
                    if KeyStore.shared.stored(for: def.id) != nil {
                        Button(role: .destructive) { onDelete() } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help(L10n.t("删除 Key", en: "Delete key"))
                    }
                }
            }
            if let o = model.outcome {
                HStack(spacing: 12) {
                    Text(o.summary).font(rowDesc).foregroundColor(o.isOK ? .green : .orange)
                    model.outcomeActions(for: def, settings: settings)
                }
            }
        }
        .onChange(of: model.keyText) { model.outcome = nil }
    }
}

// MARK: - 设置面板：无标题栏 Liquid Glass、可拖动、Esc / × 关闭
final class SettingsWindow: NSWindow, NSWindowDelegate {
    private var hosted = false
    private var rootView: SettingsView?

    init(settings: SettingsStore, ui: UIState, hub: DataHub, actions: SettingsView.Actions) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
                   styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        title = "TokenBottle"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        delegate = self
        rootView = SettingsView(settings: settings, ui: ui, hub: hub, actions: actions, onClose: { [weak self] in self?.close() },
                                initialTab: Int(ProcessInfo.processInfo.environment["TB_SETTINGS_TAB"] ?? "") ?? 0)
        center()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        if !hosted, let rootView {
            contentView = NSHostingView(rootView: rootView)
            hosted = true
        }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }
}
