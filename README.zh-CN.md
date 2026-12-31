<a id="readme-top"></a>

<div align="center">

<img src="brand/TokenBottle.png" alt="TokenBottle logo" width="120" height="120">

# TokenBottle

**把 AI 编码额度装进试管与酒瓶 —— 液位就是剩余，气泡就是消耗。macOS 原生、Metal 渲染、不抢焦点。**

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B_Tahoe-000000.svg?logo=apple&logoColor=white)](#-环境要求)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138.svg?logo=swift&logoColor=white)](https://swift.org)
[![Metal](https://img.shields.io/badge/Metal-着色器运行时编译-F05138.svg)](app/Sources/Shaders/Liquid.metal)
[![Build](https://img.shields.io/badge/build-swiftc%20·%20CLT%20·%20无需%20Xcode-339933.svg)](app/build.sh)
[![Version](https://img.shields.io/badge/version-0.1.0-blue.svg)](app/Info.plist)

[快速开始](#-快速开始) · [特性](#-特性) · [支持的账户](#-支持的账户) · [架构](#-架构) · [设计文档](docs/PRD.md)

[English](README.md) | **简体中文**

</div>

https://github.com/user-attachments/assets/9f6643bc-60a4-4b0e-8b5f-ea3676645152

<p align="center"><sub>拖动瓶子，液面随之晃动。消耗额度时，气泡升起，液位下降。</sub></p>

## ✨ 特性

- 🧪 **试管与酒瓶** —— Metal 着色器逐像素绘制：硼硅玻璃质感、弯月面、气泡、涡流、刻度、软木塞、漂浮的厂商 logo；深浅桌面都清晰可读
- 📉 **液位 = 剩余额度** —— 5 小时滚动窗口为主液位，周窗口与重置倒计时在悬停 HUD 第二行；额度重置时自动回填
- 🫧 **消耗有手感** —— 本地用量事件实时驱动排放动效，幅度越大涡流与气泡越强；拖拽悬浮窗时液面随加速度晃动
- 🔌 **四家订阅账户** —— 智谱 Coding Plan · ChatGPT/Codex · Kimi Code · Claude 订阅；用几家，桌上就有几支瓶子
- 🗂 **自动识别你在用哪家** —— 后台扫描本机 Claude Code / Codex / pi-agent 的日志与配置，约 300 ms 出结果并预勾选
- 🪄 **三步引导，30 秒上手** —— 只让你补缺的那一把 Key；「验证并保存」无效不存；勾一家桌面立即出现一支瓶子
- ⚙️ **Liquid Glass 设置面板** —— 通用 / 容器 / 账户三个页签，所有改动实时生效、无需重启
- 🕶 **零打扰** —— `LSUIElement` 无 Dock 图标，`.nonactivating` 悬浮窗点击不切前台、不中断终端输入；位置按屏幕记忆
- 🔒 **隐私优先** —— 不读对话正文、不上传数据；Key 以 `0600` 存在本机；只在查询额度时向对应厂商域名发请求
- 🌐 **中英双语** —— 跟随系统或手动切换，运行时即时生效
- ⚡ **轻量** —— 单容器着色器 p50 < 0.1 ms，空闲 30 fps / 活跃 60 fps，CPU 每帧 < 0.3 ms

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

<details open>
<summary><b>📖 目录</b></summary>

- [✨ 特性](#-特性)
- [🖼️ 界面](#-界面)
- [📦 环境要求](#-环境要求)
- [🚀 快速开始](#-快速开始)
- [🧪 支持的账户](#-支持的账户)
- [📖 用法](#-用法)
- [🧱 架构](#-架构)
- [🛠 开发与调试](#-开发与调试)
- [📊 性能](#-性能)
- [🗂 目录结构](#-目录结构)
- [🧭 路线图](#-路线图)
- [🤝 贡献](#-贡献)

</details>

## 🖼️ 界面

<div align="center">
  <img src="screenshot/containers-dark.png" width="820" alt="TokenBottle — 试管与酒瓶：空闲、低液位、拖拽晃动" />
  <p><sub>着色器离屏渲染的真实输出：智谱 Coding Plan 试管 · ChatGPT/Codex 酒瓶 · 低液位 · 拖拽中的液面倾斜</sub></p>
</div>

<div align="center">
  <img src="screenshot/containers-light.png" width="760" alt="TokenBottle — 浅色桌面" />
  <br /><br />
  <img src="screenshot/tube-and-bottle.png" width="420" alt="TokenBottle — 试管与酒瓶" />
</div>

| 悬停 HUD | 右键菜单 | 设置面板 |
|---|---|---|
| 剩余 % · 重置倒计时<br/>周剩余 % · 今日 token | 更换瓶子 · 大小 · 设置…<br/>重新引导… · 移除此容器 · 退出 | 通用 / 容器 / 账户<br/>Liquid Glass，无标题栏 |

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 📦 环境要求

- [macOS](https://www.apple.com/macos/) **26 Tahoe 或更高**（Liquid Glass 基线）
- **Apple Silicon**（构建目标 `arm64-apple-macos26.0`）
- **Command Line Tools**（Swift 6.3 `swiftc`）—— **不需要 Xcode**，Metal 着色器在运行时编译
- 构建脚本默认使用 `MacOSX26.5.sdk`；需要其他 SDK 时：`SDK=<路径> ./build.sh`

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🚀 快速开始

```bash
cd app
./build.sh            # → build/TokenBottle.app（约 3.4 MB，数秒）
./build.sh --run      # 构建并启动
```

首次启动会弹出**三步引导**：

1. **欢迎** —— 这是什么、隐私承诺。
2. **你在用哪些？** —— 自动检测本机 Claude Code / Codex / pi-agent，四家厂商各一行并预勾选；需要 Key 的行内粘贴 → **验证并保存**（无效不保存；离线可「仍然保存」）。勾一家，桌面立即出现一支瓶子。
3. **完成** —— 选大小，看看桌面左侧。

什么都没检测到也可以跳过（桌面会出现两支默认容器作入口）。引导只出现一次；之后在 **右键容器 → 设置… → 通用 → 重新引导** 可再看。

### 拷到另一台 Mac

不要直接发 `.app`（聊天工具会丢可执行位，AirDrop 会加隔离属性触发 Gatekeeper）。用：

```bash
./build.sh --zip                           # → build/TokenBottle-macOS.zip（ditto 打包，内附 install.sh）
# 目标机上：解压后
bash TokenBottle/install.sh                # 检查 macOS ≥ 26 → 拷到 /Applications → 修权限 → 去隔离 → 重签名 → 启动
```

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🧪 支持的账户

本期只做**有 5 小时滚动窗口 + 周窗口的订阅制账户**，所以液位只有一种语义：`液位 = 1 − 已用 %`。

| 账户 | 额度来源 | Key | 默认外观 | 用量路由 |
|---|---|---|---|---|
| **智谱 Coding Plan** | `GET {host}/api/monitor/usage/quota/limit`，每 2 分钟 + 本地事件后 + 到重置时刻；站点国内 `open.bigmodel.cn` / 海外 `api.z.ai` | 用户手填，或环境变量 `ZAI_API_KEY` / `BIGMODEL_API_KEY` / `ZHIPU_API_KEY`；**不从其他工具的配置读取** | 试管 · 青蓝 · Z 标 | `glm-*`；pi provider `zai-coding*`；Codex zai 配置 |
| **ChatGPT · Codex** | rollout 里的 `token_count.rate_limits` 快照（5h / 周），文件变化即更新，**零联网** | 无需 | 酒瓶 · 翠绿 · OpenAI 图标 | Codex `gpt*` / `o1*` / `o3*` / `codex*`；pi provider `openai` |
| **Kimi Code** | `GET api.kimi.com/coding/v1/usages`，轮询同智谱；两种响应结构都解析 | **自动读取** `~/.kimi/config.toml` → `~/.kimi-code/credentials/kimi-code.json`（可关），或手填 / `KIMI_API_KEY` | 试管 · 亮紫 | `kimi-*` / `moonshot-*`；pi provider `kimi` / `moonshot` |
| **Claude 订阅**（Pro / Max） | `GET api.anthropic.com/api/oauth/usage`，5h / 7d `utilization` 百分比 | **显式授权**后读取 Claude Code 的 OAuth 登录凭据（Keychain → `~/.claude/.credentials.json`），每次请求现读、不保存、可撤销 | 酒瓶 · 珊瑚 | Claude Code 日志 `claude-*`；pi provider `anthropic` / `claude` |

- **Key 解析链**（每家）：环境变量 → 设置中保存的文件 → 自动读取（仅 Kimi，且可关）→ 无则**模拟模式**。界面始终显示「来源」。
- 智谱监控接口、Kimi `/usages`、Anthropic `/oauth/usage` 均为厂商第一方但**未写入公开文档**的接口：按 `type + unit + number` 识别而非位置，失败指数退避并保留上次快照。
- 余额型账户（DeepSeek、智谱按量、OpenAI API）没有 5 小时窗口，留待 P1；接口已核实，加一家 = 目录加一条 + 一个 `QuotaSource`。

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 📖 用法

### 悬浮容器

- **拖拽**移动，位置按屏幕记忆；拖拽加速度驱动液面晃动
- **悬停**显示 HUD：剩余 % · 重置倒计时 · 周剩余 · 今日 token
- **右键**：更换瓶子（试管 / 酒瓶）· 大小 · 设置… · 重新引导… · 移除此容器 · 退出
- 液位 < 20% 底部泛红预警；到重置时刻自动回填；录屏 / 屏幕共享时可自动隐藏

### 快捷键

先点一下窗口使其获得按键焦点（不会激活 App、不抢前台）：

| 键 | 作用 | 键 | 作用 |
|---|---|---|---|
| `⌘,` | 打开设置 | `⌘G` | 立即刷新全部额度 |
| `⌘1` / `⌘2` / `⌘3` | 容器尺寸 小 / 中 / 大 | `⌘D` | 开发统计（fps / GPU / CPU） |
| `⌘R` | 从磁盘重新编译着色器（改 `.metal` 不用重新 build） | `⌘Q` | 退出 |

### 设置

**右键容器 → 设置…**（或 `⌘,`）。无标题栏 Liquid Glass 面板，所有改动**实时生效**：

| 页签 | 内容 |
|---|---|
| 通用 | 语言（跟随系统 / 简体中文 / English）· 自动读取 Kimi CLI 的 Key · 重新引导 · 重置设置（清偏好与容器，**不删 Key**） |
| 容器 | 容器列表：形状 · 显示 / 隐藏 · 移除；`+ 添加` 目录里尚无容器的厂商；大小；悬停浮层 / 漂浮 logo / 录屏时隐藏；重置窗口位置。至少保留一支 |
| 账户 | 每家厂商一个分组：额度状态 / 5h 已用 / 倒计时 / 周额度 / 今日 token · 刷新；API Key（掩码 · 验证并保存 · 删除）；站点；轮询间隔（1–5 分钟） |

- 偏好存 `~/Library/Preferences/local.tokenbottle.plist`；Key 存 `~/.config/tokenbottle/…`（文件 `0600`、目录 `0700`）。
- 日志来源（Claude Code / Codex / pi-agent）在后台静默扫描，不对用户暴露；没有日志时液位只随额度接口更新。

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🧱 架构

**接口定锚 + 日志驱动**：额度接口每 2 分钟给出权威液位，两次轮询之间由本地用量事件按估计容量折算成液位增量、实时播放排放动效；偏差过大时用弹簧把液位拉回，视觉上是轻微回填而非跳变。

```mermaid
flowchart LR
    subgraph logs["本地日志 · 后台静默扫描"]
        L1["Claude Code<br/>~/.claude/projects"]
        L2["Codex<br/>~/.codex/sessions"]
        L3["pi-agent<br/>~/.pi/agent/sessions"]
    end
    subgraph quota["额度来源 · 定锚"]
        Q1["智谱 / Kimi / Anthropic<br/>厂商接口"]
        Q2["Codex rollout<br/>rate_limits 快照"]
    end
    L1 & L2 & L3 --> W["LogWatcher<br/>增量读取 · requestId 去重"]
    W -->|UsageEvent · 模型名 + provider 路由| H["DataHub<br/>ProviderCatalog 目录驱动"]
    Q1 & Q2 -->|AccountSnapshot| H
    H --> S["LiquidSimulation<br/>弹簧 · 晃动 · 排放 / 回填"]
    S --> R["Metal 着色器<br/>LiquidPanel 非激活悬浮窗"]
```

```mermaid
sequenceDiagram
    participant L as 本地日志
    participant S as 液体状态机
    participant Q as 厂商额度接口
    L->>S: UsageEvent → 液位 −ΔL（排放动效）
    L->>S: 更多事件叠加…
    loop 每 2 分钟 / 到重置时刻 / 本地事件后 30 s
        Q->>S: 权威液位 L*（偏差大时弹簧校正）
    end
```

- **目录是数据不是代码**：每家厂商是一个 `ProviderDef`（颜色、路由、Key 需求、站点、默认形状）+ 一个 `QuotaSource`。加一家不改引导、设置、容器模型。
- **账户 × 日志来源是两个维度**：同一份 Claude Code 日志里的 `glm-*` 与 `kimi-*` 会分别流向两支瓶子。
- 纯 SwiftUI 设置 / 引导通过 `NSHostingView` 挂在 `.accessory` App 里；Metal 层负责全部高帧率动效。

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🛠 开发与调试

```bash
cd app
./build.sh --bench                             # 离屏着色器基准
B=build/TokenBottle.app/Contents/MacOS/TokenBottle
$B --detect [--verbose]                        # 跑一次环境检测，打印 JSON；--verbose 附 Key 来源与路由
$B --verify zhipu-coding-plan                  # 用解析链里的 Key 验证一次（不写文件）
$B --keystore-test                             # Key 文件写入 / 权限 / 删除往返
$B --snapshot both 0.72 /tmp/snap              # 渲染深 / 浅两张 PNG（本页截图即由此生成）
```

| 环境变量 | 作用 |
|---|---|
| `TB_LOG_STATS=1` | GUI 运行时每秒打印 fps / GPU / CPU / 额度 |
| `TB_LOG_EVENTS=1` | 打印扫描耗时、用量事件路由、检测结果（不含 Key） |
| `TB_DEMO=1` | 自动播放随机用量事件 |
| `TB_DEBUG_KEYS=1` | 开启单字母调试键：`空格` 模拟用量 · `B` 大量消耗 · `R` 回填 · `[` `]` 晃动增益 · `C` 换色 … |
| `TB_SHADER_DIR=/path` | 从指定目录读 `Liquid.metal` |

**调参入口**：液面 / 气泡 / 玻璃 → `Sources/Shaders/Liquid.metal`（改完 `⌘R` 即时生效）；弹簧与晃动 → `Core.swift` 的 `LiquidSimulation`；厂商 / 颜色 / 路由 → `Providers/ProviderCatalog.swift`。

更多细节见 [app/README.md](app/README.md)、[产品需求文档](docs/PRD.md) 与 [设置 / 引导规格](docs/SPEC-settings-onboarding.md)。

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 📊 性能

在 Apple M5 / macOS 27.2 / 60 Hz 实测：

| 项目 | 结果 |
|---|---|
| 着色器成本（离屏，气泡 / 波幅拉满） | 试管 **p50 0.087 ms**，酒瓶 **0.099 ms**；两容器合计 ≈ 0.2 ms / 帧（预算：单容器 ≤ 0.3 ms） |
| 屏上帧率 | 空闲 **30 fps**，活跃 **50–60 fps**；CPU 每帧 0.03–0.25 ms |
| 环境检测（`--detect`） | **279 ms**：pi-agent 20 / Codex 6 个近 48 h 文件 |
| 体积 | `TokenBottle.app` 约 3.4 MB；zip 约 2.5 MB |

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🗂 目录结构

```
TokenBottle/
  app/
    build.sh                     swiftc + 打包 .app（递归收集 Sources，链接 SwiftUI）
    install.sh                   目标机一键安装（权限 / 隔离 / 重签名）
    Info.plist                   LSUIElement · macOS 26+
    Assets/                      漂浮 logo 纹理（glm.png / gpt.png）
    Sources/
      AppDelegate.swift          入口、CLI 模式、容器编排、引导 / 设置入口、HUD
      Core.swift                 Uniforms、着色器加载、LiquidSimulation 物理
      Renderer.swift             MTKView 渲染器、LiquidPanel（悬浮窗 + 右键菜单 + 位置记忆）
      Offscreen.swift            --snapshot / --bench 离屏渲染
      Data.swift                 LogSource、LogWatcher、DataHub（目录驱动 + 路由 + 定锚）
      Providers/
        QuotaSource.swift        协议、AccountSnapshot、QuotaError
        ProviderCatalog.swift    厂商目录（四条）、KeyHint、用量路由
        ZhipuCodingPlanQuota.swift · CodexRolloutQuota.swift · KimiCodingQuota.swift · AnthropicOAuthQuota.swift
      Settings/
        SettingsStore.swift      所有偏好的单一事实来源（@Published + 变更广播）
        KeyStore.swift           多 Key 0600 文件 + 解析链
        SourceDetector.swift     两层环境检测（日志来源 / 厂商）
        OnboardingWindow.swift   三步引导（SwiftUI）
        SettingsWindow.swift     设置三页签（SwiftUI）
      Shaders/Liquid.metal       容器 SDF、液面、气泡、玻璃、刻度、软木塞
  brand/                         图标、Logo、横幅
  docs/                          PRD · 设置与引导规格
  screenshot/                    本页截图（--snapshot 离屏渲染）
```

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🧭 路线图

- [ ] 回填注入动效与「酒泪 / 挂壁」
- [ ] 菜单栏图标（`NSStatusItem`）、开机启动
- [ ] 余额型账户（DeepSeek、智谱按量、OpenAI API 月度预算）
- [ ] Kimi 与 Claude 订阅的真实 Key / 订阅环境联调（解析已通过 fixture 验证）
- [ ] Keychain 存储、更多日志来源适配器（Gemini CLI、OpenCode …）
- [ ] WidgetKit 小组件、仪表盘与 Swift Charts 统计、Claude Code hooks 触发、URL scheme

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>

## 🤝 贡献

欢迎提交 Issue 与 Pull Request！

- 提交信息使用**英文**并遵循 [Conventional Commits](https://www.conventionalcommits.org/)，例如 `feat(providers): ...`、`fix(renderer): ...`
- 改动前先读 [docs/PRD.md](docs/PRD.md) 的决策记录与 [app/README.md](app/README.md) 的调参入口
- 新增厂商 = `ProviderCatalog` 加一条 `ProviderDef` + 一个 `QuotaSource`，不改引导 / 设置 / 容器模型

<p align="right">(<a href="#readme-top">回到顶部 ⬆️</a>)</p>
