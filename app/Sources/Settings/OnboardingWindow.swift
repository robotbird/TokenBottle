import SwiftUI
import AppKit

// MARK: - 首次启动引导：三步向导（spec §3.2）。容器随勾选实时增减（D1）。关闭 = 跳过（D2）。
struct OnboardingView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var ui: UIState
    let hub: DataHub
    var onFinish: (Bool) -> Void        // true = 跳过

    @State private var step: Int
    @State private var keyEntry: String? = nil

    init(settings: SettingsStore, ui: UIState, hub: DataHub, onFinish: @escaping (Bool) -> Void, startStep: Int = 1) {
        self.settings = settings
        self.ui = ui
        self.hub = hub
        self.onFinish = onFinish
        _step = State(initialValue: startStep)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); closeButton }.padding(.horizontal, 20).padding(.top, 16)
            Group {
                switch step {
                case 1: welcome
                case 2: vendors
                default: doneStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 36)
            HStack { buttons }
                .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 20)
        }
        .frame(width: 640, height: 480)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .onExitCommand { onFinish(true) }
    }

    private var closeButton: some View {
        Button { onFinish(true) } label: {
            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help(L10n.t("跳过", en: "Skip"))
    }

    // MARK: ① 欢迎
    var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88).padding(.top, 4)
            Text("TokenBottle").font(.largeTitle.bold())
            Text(L10n.t("把 token 消耗装进试管与酒瓶，液位就是剩余额度。", en: "Your token usage in a tube or a bottle — the liquid level is what's left."))
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                bullet(L10n.t("看得见", en: "Visible"), L10n.t("液位 = 5 小时窗口剩余额度，颜色 = 厂商", en: "Level = remaining 5-hour quota; color = vendor"))
                bullet(L10n.t("自动识别", en: "Auto-detected"), L10n.t("认出本机在用的订阅；没装编码代理也能手动添加", en: "Recognizes subscriptions on this Mac; works without a coding agent too"))
                bullet(L10n.t("零打扰", en: "Unobtrusive"), L10n.t("不读对话正文、不抢焦点；只在查询额度时联网", en: "Never reads conversations or steals focus; only connects to check quota"))
            }
            .padding(.horizontal, 32)
            Spacer()
        }
    }

    private func bullet(_ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Color.accentColor).frame(width: 8, height: 8).padding(.top, 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(text).font(.system(size: 13)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: ② 你在用哪些？
    var vendors: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("你在用哪些？", en: "Which do you use?")).font(.title2.bold())
            Text(L10n.t("勾选的就是桌上会出现的瓶子；需要 Key 的在这里粘贴。", en: "Checked items become bottles on your desktop; paste keys here if needed."))
                .font(.system(size: 13)).foregroundColor(.secondary)
            if ui.report?.showNothingFoundHint == true {
                Text(L10n.t("未检测到本地用量日志，可直接添加厂商并填写 Key。", en: "No local usage logs found — you can still add a vendor and enter its key."))
                    .font(.system(size: 13)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(Color.primary.opacity(0.06)).cornerRadius(8)
            }
            if ui.detecting && ui.report == nil {
                HStack(spacing: 6) { ProgressView().scaleEffect(0.6); Text(L10n.t("检测中…", en: "Detecting…")) }.foregroundColor(.secondary).font(.system(size: 13))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ProviderCatalog.all) { def in vendorRow(def) }
                    Text(L10n.t("更多厂商（DeepSeek · OpenAI API · Gemini）—— 计划中", en: "More vendors (DeepSeek · OpenAI API · Gemini) — coming soon"))
                        .font(.system(size: 12)).foregroundColor(.secondary).padding(.leading, 40)
                }
            }
            if ui.report?.hasAutoReadKey == true { autoReadNotice }
        }
    }

    func vendorRow(_ def: ProviderDef) -> some View {
        let st = ui.report?.vendor(def.id)
        let hasContainer = settings.containers.contains { $0.providerID == def.id }
        let hasKey = (hub.channel(def.id)?.isConfigured ?? false) || st?.state == .inUseReady
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Toggle("", isOn: Binding(get: { hasContainer }, set: { setContainer(def, $0) }))
                    .labelsHidden()                 // 所有厂商始终可选；检测只用来预勾选与提示
                SettingsUI.logoView(def)
                VStack(alignment: .leading, spacing: 2) {
                    Text(def.displayName).font(.system(size: 15, weight: .semibold))
                    Text(st?.statusText ?? L10n.t("检测中…", en: "Detecting…")).font(.system(size: 13)).foregroundColor(.secondary)
                }
                Spacer()
                if def.needsKey {
                    let label = keyEntry == def.id ? L10n.t("收起", en: "Hide")
                        : (hasKey ? L10n.t("更换", en: "Change") : (def.key.isOAuth ? L10n.t("授权", en: "Authorize") : L10n.t("粘贴 Key", en: "Paste key")))
                    Button(label) { keyEntry = keyEntry == def.id ? nil : def.id }.buttonStyle(.link)
                }
            }
            if keyEntry == def.id {
                KeyEntryView(def: def, settings: settings, ui: ui)
                    .padding(.leading, 40)
                    .padding(8)
                    .background(Color.primary.opacity(0.06)).cornerRadius(8)
            }
        }
    }

    private var autoReadNotice: some View {
        HStack(spacing: 8) {
            Text(L10n.t("有 Key 由厂商自家 CLI 的配置自动读取。", en: "A key was read from the vendor's own CLI config."))
            Toggle(L10n.t("允许自动读取", en: "Allow"), isOn: $settings.autoReadKeyFromOtherTools)
            Spacer()
        }
        .font(.system(size: 12)).foregroundColor(.secondary)
    }

    private func setContainer(_ def: ProviderDef, _ on: Bool) {
        if on {
            if !settings.containers.contains(where: { $0.providerID == def.id }) { _ = settings.addContainer(for: def.id) }
        } else {
            settings.containers.removeAll { $0.providerID == def.id }
        }
    }

    // MARK: ③ 完成
    var doneStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.t("完成", en: "Done")).font(.title2.bold())
            Text(containerSummary).font(.system(size: 13)).foregroundColor(.secondary)
            HStack(spacing: 12) {
                Text(L10n.t("大小", en: "Size")).font(.system(size: 15, weight: .semibold))
                Picker("", selection: $settings.sizeTier) {
                    Text(L10n.t("小", en: "Small")).tag(0); Text(L10n.t("中", en: "Medium")).tag(1); Text(L10n.t("大", en: "Large")).tag(2)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("· 拖拽容器可移动，位置会记住", en: "· Drag a container to move it; positions are remembered"))
                Text(L10n.t("· 右键容器：更换瓶子 / 大小 / 设置…", en: "· Right-click a container: shape / size / settings…"))
                Text(L10n.t("· 鼠标悬停查看剩余与重置倒计时", en: "· Hover to see remaining quota and reset countdown"))
                Text(L10n.t("· 没有 Dock 图标；退出请右键 → 退出，或 ⌘Q", en: "· No Dock icon; quit via right-click → Quit or ⌘Q"))
            }
            .font(.system(size: 13)).foregroundColor(.secondary)
            Spacer()
        }
    }

    private var containerSummary: String {
        let names = settings.sortedContainers.compactMap { $0.def?.displayName }
        let n = names.count
        if names.isEmpty { return L10n.t("（未选择，跳过后显示默认容器）", en: "(none selected; default containers will be shown if you skip)") }
        return L10n.t("将在桌面显示 \(n) 支容器：\(names.joined(separator: "、"))",
                      en: "\(n) container\(n == 1 ? "" : "s") on your desktop: \(names.joined(separator: ", "))")
    }

    // MARK: 底部按钮
    @ViewBuilder var buttons: some View {
        HStack {
            switch step {
            case 1:
                Button(L10n.t("跳过", en: "Skip")) { onFinish(true) }
                Spacer()
                Button(L10n.t("开始设置 ›", en: "Get started ›")) { step = 2 }.buttonStyle(.borderedProminent)
            case 2:
                Button(L10n.t("‹ 上一步", en: "‹ Back")) { step = 1; keyEntry = nil }
                Spacer()
                Button(L10n.t("跳过", en: "Skip")) { onFinish(true) }
                Button(L10n.t("下一步 ›", en: "Next ›")) { step = 3; keyEntry = nil }
                    .buttonStyle(.borderedProminent)
                    .disabled(settings.containers.isEmpty)
            default:
                Button(L10n.t("‹ 上一步", en: "‹ Back")) { step = 2 }
                Spacer()
                Button(L10n.t("完成", en: "Done")) { onFinish(false) }.buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - 引导窗口：无标题栏 Liquid Glass 面板，可激活（要输入 Key）；× / Esc = 跳过（D2）
final class OnboardingWindow: NSWindow, NSWindowDelegate {
    private var finished = false
    private let settings: SettingsStore
    private let ui: UIState
    private let hub: DataHub
    private let onFinish: (Bool) -> Void

    init(settings: SettingsStore, ui: UIState, hub: DataHub, onFinish: @escaping (Bool) -> Void) {
        self.settings = settings
        self.ui = ui
        self.hub = hub
        self.onFinish = onFinish
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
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
        center()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 每次打开都重建内容视图（@State 回到第 1 步；可用 startStep 覆盖用于测试）
    func show(startStep: Int = 1) {
        finished = false
        contentView = NSHostingView(rootView: OnboardingView(settings: settings, ui: ui, hub: hub, onFinish: { [weak self] skipped in
            self?.finish(skipped)
        }, startStep: startStep))
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    private func finish(_ skipped: Bool) {
        guard !finished else { return }
        finished = true
        onFinish(skipped)
        close()
    }

    func windowWillClose(_ notification: Notification) {
        if !finished { finished = true; onFinish(true) }
    }
}
