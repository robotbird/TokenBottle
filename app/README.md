# TokenBottle — 试管 / 酒瓶液体（AppKit + Metal 悬浮窗，SwiftUI 设置与引导）

用 **Command Line Tools + swiftc** 直接构建，Metal 着色器在 **运行时编译**，不依赖 Xcode。
早期为验证 PRD §7.3 的几项风险而建，现已转入正式开发；v0.2 起有**首次启动引导**与**设置窗口**（见 `docs/SPEC-settings-onboarding.md`）。

## 构建 / 运行

```bash
cd app
./build.sh          # → build/TokenBottle.app（约 3.4 MB，数秒）
./build.sh --run    # 构建并启动
./build.sh --bench  # 离屏性能基准
```

脚本默认使用 `MacOSX26.5.sdk`（与本机 6.3.3 编译器配套；SDKs 目录里残留的 `MacOSX27.0.sdk` 会导致版本错配）。
需要别的 SDK 时：`SDK=<路径> ./build.sh`。源码按 `find Sources -name '*.swift'` 递归收集，链接 `SwiftUI`。

### 命令行模式（无窗口，便于脚本 / CI）

```bash
B=build/TokenBottle.app/Contents/MacOS/TokenBottle
$B --detect [--verbose]                 # 跑一次环境检测（两层），打印 JSON；--verbose 附带 Key 来源与路由
$B --verify <providerID>                # 用解析链里的 Key 跑一次「验证」（不写文件），如 --verify zhipu-coding-plan
$B --keystore-test                      # Key 文件写入 / 权限 / 删除 往返（假 Key，结束即删）
$B --snapshot both 0.72 /tmp/snap       # 渲染深 / 浅两张 PNG
$B --bench 400                          # 稳态 GPU 成本
TB_LOG_STATS=1 $B                       # GUI 运行，每秒向 stdout 打印 fps / GPU / CPU / 额度
TB_LOG_STATS=1 TB_DEMO=1 $B             # 同上，并自动播放随机用量事件
TB_LOG_EVENTS=1 $B                      # 打印扫描耗时、用量事件路由、检测结果
TB_DEBUG_KEYS=1 $B                      # 开启单字母调试键（见下表）
TB_SHADER_DIR=/path/to/dir $B           # 从指定目录读 Liquid.metal
```

## 拷到另一台 Mac

不要直接发 `.app`（聊天工具打包会丢可执行位 → 「应用程序无法打开」；AirDrop 会加隔离属性 → Gatekeeper 拦截 ad-hoc 签名）。用：

```bash
./build.sh --zip      # → build/TokenBottle-macOS.zip（ditto 打包，保留权限；内附 install.sh）
```

把 zip AirDrop 过去，解压后在终端执行 `bash TokenBottle/install.sh`：检查 macOS ≥ 26 → 拷到 /Applications → `chmod +x` → `xattr -cr` → 重新 ad-hoc 签名 → 启动；任一步失败会明文打印原因。
如果手上已经有一份拷坏了的，直接修：`chmod +x /Applications/TokenBottle.app/Contents/MacOS/TokenBottle && xattr -cr /Applications/TokenBottle.app && open /Applications/TokenBottle.app`。

## 首次启动（引导）

第一次启动会弹出**三步引导**（可随时跳过 / 关闭 = 跳过）：

1. **欢迎**：这是什么、隐私承诺。
2. **你在用哪些？**：自动检测本机 Claude Code / Codex / pi-agent 的日志与配置，**三家厂商各一行**（智谱 Coding Plan · ChatGPT/Codex · Kimi Code），已在用的自动勾上、Key 能自动读到的直接显示真实额度；需要 Key 的行内粘贴 → **验证并保存**（无效不保存，离线可「仍然保存」）。勾一家桌面立即出现一支瓶子。
3. **完成**：大小、使用提示。

检测在后台 ~300 ms 内完成；什么都没检测到也能跳过（桌面会出现两支默认容器作入口）。
引导只会出现一次；之后在 **右键容器 → 设置… → 通用 → 重新引导** 可再看。

## 设置

****右键任意容器 → 设置…**（或 `⌘,`）。无标题栏 Liquid Glass 面板，顶部居中分段 Tab（通用 / 容器 / 账户）+ 右上角 ×（Esc 关闭），排版参考 Mole：分组小标题 → 每行「粗标题 + 一行说明 + 右侧控件」。所有改动**实时生效、无需重启**：

| Tab | 内容 |
|---|---|
| 通用 | **语言**（跟随系统 / 简体中文 / English，切换立即生效）· 自动读取 Kimi CLI 的 Key · 重新引导 · 重置设置 |
| 容器 | 容器列表：形状（试管 / 酒瓶）、显示 / 隐藏、移除；`+ 添加`（目录里尚无容器的厂商）；大小；悬停浮层 / 漂浮 logo / 录屏时隐藏；重置窗口位置。至少保留一支 |
| 账户 | 每家厂商一个分组：额度（状态 / 5h 已用 / 倒计时 / 周额度 / 今日 token · 刷新）、API Key（掩码 · 验证并保存 · 删除）、站点、轮询间隔。用量日志（Claude Code / pi-agent / Codex 的会话日志）在后台静默扫描，不对用户暴露；没有日志时液位只随额度接口更新，也不显示「今日」 |

- 偏好存 `~/Library/Preferences/local.tokenbottle.plist`；Key 存 `~/.config/tokenbottle/…`（**0600**）；容器位置按屏幕记忆。
- 「重置设置」清偏好与容器、**不删 Key**，然后立即重新引导。

## 厂商目录（本期：都有 5 小时滚动窗口 + 周窗口的订阅）

| 厂商 · 账户 | 额度来源 | Key | 用量路由 |
|---|---|---|---|
| **智谱 Coding Plan** | `GET {host}/api/monitor/usage/quota/limit`，每 2 分钟（可设 1–5）+ 本地事件后（限频 30 s）+ 到重置时刻；站点国内 `open.bigmodel.cn` / 海外 `api.z.ai` | Coding Plan API Key，**用户手填**（引导或设置）或环境变量 `ZAI_API_KEY` / `BIGMODEL_API_KEY` / `ZHIPU_API_KEY`；**不从 Claude Code / Codex 配置读取** | Claude Code / pi-agent / Codex 里 `glm-*`；pi provider `zai-coding*`；Codex zai 配置 |
| **OpenAI ChatGPT（Codex）** | rollout 里 `token_count.rate_limits` 快照（primary 5h / secondary 周），文件变化即更新；**零联网** | 无 | Codex `model_provider = openai` 的 `gpt*` / `o1*` / `o3*` / `codex*`；pi provider `openai` |
| **Kimi Code** | `GET https://api.kimi.com/coding/v1/usages`（第一方接口，未写入公开文档；两种响应结构都解析）；轮询同智谱 | Kimi Code API Key；**自动读取**：`~/.kimi/config.toml` → `~/.kimi-code/credentials/kimi-code.json` | `kimi-*` / `moonshot-*`；pi provider `kimi` / `moonshot`；BASE_URL `api.kimi.com` |
| **Claude 订阅**（Claude Code Pro / Max） | `GET https://api.anthropic.com/api/oauth/usage`，头 `anthropic-beta: oauth-2025-04-20`；5h / 7d `utilization` 百分比（undocumented） | 无 API Key。**显式授权**后读取 Claude Code 的 OAuth 登录凭据（macOS Keychain `Claude Code-credentials` → `~/.claude/.credentials.json`，取未过期且最晚的那个），**每次请求现读、不保存**；可撤销；备用：手动粘贴 accessToken（会过期） | Claude Code 日志里 `claude-*`；pi provider `anthropic` / `claude` |

- **Key 解析链**（每家）：环境变量 → 设置中保存的文件 → 自动读取（仅当开启；只有 Kimi 读自家 CLI 配置）→ 无则模拟模式。界面始终显示「来源」。
- 其余用量（`deepseek-*`、`claude-*` 等）丢弃并计数（`TB_LOG_EVENTS` 可见）。余额型账户（DeepSeek / 智谱按量 / OpenAI API）留 P1，接口已核实，见 spec 附录 E。
- 到重置时刻：联网的立即拉接口；Codex 的 rollout 快照只在有响应时更新，**先按回满处理**，HUD 显示「重置 —」。
- `TB_LOG_EVENTS=1` 打印扫描耗时与用量事件（不含 Key）；`⌘G` / `⌘,` 立即刷新全部 / 打开设置。

## 漂浮 logo

试管里漂 **Z.ai 的 "Z" 标**，酒瓶里漂 **OpenAI 图标**（来自本机 ChatGPT.app 的应用图标）。logo 跟**厂商**走，不再按形状推断：放到 `app/Assets/<name>.png`（`glm` / `gpt` / `kimi`，正方形、带透明通道最佳），重新 `./build.sh`；缺失则不画。Kimi 的 logo 尚未提供，目前用品牌色占位。

实现：图标作为预乘 RGBA 纹理送入着色器，只在玻璃内腔绘制；水下部分做缓慢折射扭动、随深度被液体染色变暗、叠加焦散微光。运动由欠阻尼弹簧驱动，随液面倾斜而倾斜，拖拽窗口时反向倾斜；液位 < 6% 时隐去。按 `O` 开关（或设置）。

> 图标分别归 OpenAI、Z.ai 所有，这里只用于本机个人桌面工具，不要随应用分发。

## 快捷键（先点一下窗口使其获得按键焦点；不会激活 App、不抢前台。鼠标悬停时顶部会浮现提示）

| 键 | 作用 | 键 | 作用 |
|---|---|---|---|
| `⌘,` | 打开设置 | `⌘G` | 立即刷新全部额度 |
| `⌘1` / `⌘2` / `⌘3` | 容器尺寸 小 / 中 / 大（右键菜单「大小」同） | `⌘D` | 开发统计开关（fps / GPU / CPU，默认隐藏） |
| `⌘R` | 从磁盘重新编译着色器（改 .metal 不用重新 build） | `⌘Q` | 退出 |
| 拖拽 | 移动窗口（位置会记住）；拖拽加速度驱动液面晃动 | 右键 | 更换瓶子 / 大小 / 设置… / 重新引导… / 移除此容器 / 退出 |

需 `TB_DEBUG_KEYS=1` 才响应的单字母键：`空格` 模拟用量 · `B` 大量消耗 · `R` 回填 · `D` 自动演示 · `1`/`2`/`3` 显隐第 1 / 2 支 / 全部显示 · `F` 帧率档 · `[` `]` 晃动增益 · `C` 循环换色 · `G` `L` `T` `S` 玻璃 / 液体 / 刻度 / 阴影 · `I` `O` `P` 悬停浮层 / logo / 录屏隐藏（现在走设置，会记住）。

## 验证了什么（本机 Apple M5 / macOS 27.2.1 / 60 Hz）

| 项目 | 结果 |
|---|---|
| 着色器成本（离屏，气泡 / 波幅拉满） | 试管 **p50 0.087 ms**，酒瓶 **0.099 ms**；两容器合计 ≈ 0.2 ms / 帧（预算：单容器 ≤ 0.3 ms） |
| 屏上帧率（`TB_LOG_STATS`） | 空闲 **30 fps**，活跃 **50–60 fps**；CPU 每帧 0.03–0.25 ms |
| 环境检测（`--detect`） | 本机 **279 ms**：pi-agent 20 / Codex 6 个近 48 h 文件；智谱 ● 已在用·需要 Key（不再读 Claude Code 配置）、OpenAI ✓ 零配置、Kimi ○ |
| 首次引导 | 自动检测 → 预勾选两家 → 容器实时出现 → 完成后回填「你好」；第二次启动不再弹，容器 / 位置恢复 |
| 「验证并保存」（`--verify`） | `✓ 套餐 pro · 5 小时额度已用 21% · 2h58m后重置`；Key 文件 **0600**、目录 **0700**（`--keystore-test`） |
| Kimi 接口解析 | 新旧两种响应结构、字符串数值、ISO / 毫秒 resetTime 均通过 fixture；**真实 Key 联调待做** |
| SwiftUI 在 CLT 下 | `swiftc -sdk MacOSX26.5 -framework SwiftUI` 编译链接通过；`NSHostingView` 在 `.accessory` app 中激活、`.floating` 层级正常 |

## 调参入口

- 液面 / 气泡 / 涡流 / 玻璃：`Sources/Shaders/Liquid.metal`（改完按 `⌘R` 即时生效）
- 弹簧与晃动：`Sources/Core.swift` → `LiquidSimulation`（`levelOmega/Zeta`、`tiltOmega/Zeta`、`sloshGain`）
- 帧率分档：`Renderer.draw` 中 `cap = activityHigh ? maxFPS : 30`
- 厂商 / 颜色 / 路由 / Key 提示：`Sources/Providers/ProviderCatalog.swift`（加一家 = 加一条 + 一个 `QuotaSource`）

## 已知限制（当前版本）

- 没有"酒泪 / 挂壁"与回填注入动效（PRD P1）。
- 智谱的 5h / 周额度接口不返回容量 token 数，本地排放按估计容量折算（`capacityEstimate`），由接口定锚校正。
- Kimi：真实 Key 联调未做；Claude 订阅：无订阅环境，接口解析与凭据读取只经 fixture 验证，真实联调待做；若接口校验 User-Agent 返回 403，引导 / 设置里提供「以 Kimi CLI 身份重试」。Kimi CLI 自身的日志适配器不在本期（通过 Claude Code / pi-agent 用 Kimi 的用量已被捕获）。
- 开机启动、菜单栏图标、余额型账户（DeepSeek 等）未做，见 spec §8。

## 文件结构

```
app/
  build.sh                     构建脚本（swiftc + 打包 .app，递归收集 Sources，链接 SwiftUI）
  Info.plist
  Assets/                      漂浮 logo 纹理（glm.png / gpt.png / kimi.png?）
  Sources/
    AppDelegate.swift          入口、CLI 模式、容器编排、引导 / 设置入口、HUD
    Core.swift                 Uniforms、着色器加载、LiquidSimulation 物理
    Renderer.swift             MTKView 渲染器、LiquidPanel（容器面板 + 右键菜单 + 位置回调）
    Offscreen.swift            --snapshot / --bench 离屏渲染
    Data.swift                 日志来源（LogSource）、LogWatcher、DataHub（目录驱动 + 路由 + 定锚）
    Providers/
      QuotaSource.swift        协议、AccountSnapshot、QuotaError、KeyVerifier
      ProviderCatalog.swift    厂商目录（三条）、KeyHint、用量路由
      ZhipuCodingPlanQuota.swift / CodexRolloutQuota.swift / KimiCodingQuota.swift
    Settings/
      SettingsStore.swift      所有偏好的单一事实来源（@Published + 变更广播）
      KeyStore.swift           多 Key 0600 文件 + 解析链
      SourceDetector.swift     两层环境检测（日志来源 / 厂商）
      OnboardingWindow.swift   三步引导（SwiftUI）
      SettingsWindow.swift     设置三 Tab（SwiftUI）+ UIState
    Shaders/Liquid.metal       容器 SDF、液面、气泡、玻璃、刻度、软木塞
```
