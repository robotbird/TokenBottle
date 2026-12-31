# TokenBottle 设置与首次启动引导 需求规格（Spec）

| 项目 | 内容 |
|---|---|
| 文档版本 | **v0.4.1（已实现，待评审）** —— v0.4 精简为**单一 MVP**：只做有 5 小时滚动窗口的订阅型账户；v0.4.1 按决定修订 D4：智谱 Key 不从 Claude Code / Codex 配置读取，用户手填 |
| 日期 | 2026-12-30 |
| 上游文档 | `docs/PRD.md` v0.2 —— §3.3 容量口径、§4.6 设置、§8 安全、§9 数据模型、§13.2 待确认 #1 #2、附录 A 色板 |
| 范围 | 三家厂商目录 · 首次启动引导（Onboarding）· 设置窗口 · 配置持久化 · 设置入口 |
| 代码基线 | `app/Sources/*.swift`（`505c0ae` + 工作区），AppKit + Metal，CLT + swiftc 构建，无 Xcode |
| 一句话 | 不管你用的是智谱 Coding Plan、ChatGPT 订阅（Codex）还是 Kimi Code，装好 TokenBottle 后 **30 秒内**它自己认出来你在用哪家、缺什么，只让你补一把 Key，然后桌上就出现属于你的那几支瓶子。 |

## 阅读指引

- §1：为什么做（问题）
- §2：**厂商目录模型**——三家 5 小时账户 × 日志来源、用量路由（本版核心）
- §3–4：做什么（引导流程 / 设置窗口）——产品重点
- §5–6：怎么做（配置模型 / 代码改动点）——研发重点
- §7–12：配套项、范围、验收、风险、**待确认决策**、节奏
- 附录：可直接使用的文案、默认值总表、检测报告、供应商定义结构、**本次核实的事实**

---

## 0. 摘要（TL;DR）

**问题**：TokenBottle 是 `LSUIElement` 常驻工具——没有 Dock 图标、没有主窗口、**没有任何设置界面**；而且容器是**硬编码**的两支：试管 = GLM Coding Plan，酒瓶 = Codex。用 Kimi Code 的人装上后看到的是两支和自己无关的瓶子（其中一支写着"模拟"），不知道数据从哪来、Key 怎么配、怎么再打开设置。

**MVP 范围（只做一件事，做好）**：

| 厂商 · 账户 | 5 小时窗口 | 接口 | 状态 |
|---|---|---|---|
| **智谱 Coding Plan** | ✓（+ 周） | `/api/monitor/usage/quota/limit` | **已实现** |
| **OpenAI ChatGPT 订阅（Codex）** | ✓（+ 周） | rollout `rate_limits` / `codex app-server`，零联网 | **已实现** |
| **Kimi Code** | ✓（+ 周） | `GET api.kimi.com/coding/v1/usages` | **本期新增** |

三家都是"5 小时滚动窗口 + 周窗口"的订阅制，**只有一种液位语义**（窗口型：液位 = 1 − 已用%），一套 HUD，一套引导，一套设置。

**明确不在本期**（v0.3 已调研、接口已核实，随时可按同一架构加回）：

| 不做 | 原因 |
|---|---|
| DeepSeek API 余额 | 按量付费，**没有 5 小时窗口** |
| 智谱按量付费余额 | 同上 |
| OpenAI API 月度预算 | 按量付费 + 需只读 Admin Key，没有窗口 |
| Kimi 开放平台按量余额 | 按量付费，没有窗口 |
| Anthropic Claude 订阅 | 接口未公开，且需读取登录凭据 |
| Gemini CLI | 无额度接口 |
| OpenRouter | 聚合商，非厂商 |

**方案**：

1. **厂商目录（Vendor Catalog）**：把"一家怎么检测、额度从哪来、要不要 Key"做成**数据**而不是代码。本期三条；余额型 / 预算型账户留 P1，加回时 = 目录加一条 + 一个 `QuotaSource`。
2. **容器 = 一家厂商的一种账户**。用几家，桌上就有几支瓶子。
3. **引导第 2 步 = 「你在用哪些？」**：三家各一行，自动检测本机日志与 CLI 配置，**预勾选**；需要 Key 的行内粘贴、验证、保存。
4. **设置窗口**（通用 / 容器 / 数据源）：容器列表可增删、换形状；每家一张状态卡。

**需要先拍板的决策**（详见 §11，共 10 条，比 v0.3 少 5 条）：D3 Key 存储、D4 自动读取其他工具配置里的 Key、**D9 Kimi 接口若要求 CLI UA 怎么办**、**D10 Kimi CLI 日志适配器是否进 MVP**。

---

## 1. 背景与问题

### 1.1 现状（代码事实）

| 方面 | 现状 | 出处 |
|---|---|---|
| 入口形态 | `LSUIElement=true`，`.accessory`：无 Dock 图标、无主窗口、无菜单栏 | `Info.plist`、`AppDelegate.swift` `Entry.main` |
| 设置界面 | **无** | — |
| 容器 | **硬编码两个**：`tube` = GLM Coding Plan，`bottle` = Codex；始终显示 | `AppDelegate.applicationDidFinishLaunching`、`DataHub.glm / codex` |
| 用量路由 | 只认 `glm-*` → GLM，Codex 日志里的 `gpt*/o*/codex*` → Codex；其余事件**丢弃** | `DataHub.handle(_:)` |
| 额度来源 | 两种写死：GLM 监控接口、Codex rollout `rate_limits` | `GLMCodingPlanQuota`、`CodexRolloutQuota` |
| 持久化 | 仅 `UserDefaults["sizeTier"]` | `Renderer.swift` `BottleSize` |
| GLM Key 解析 | 环境变量 → `~/.config/tokenbottle/glm_key` → `~/.claude/settings.json`（base_url 指向 bigmodel / z.ai 时）→ `~/.codex/config*.toml` | `Data.swift` `GLMKey.resolve()` |
| 用户可达的操作 | 右键菜单：更换瓶子 / 大小 / 退出；其余快捷键需 `TB_DEBUG_KEYS=1` | `Renderer.swift` `LiquidPanel.contextMenu()` |
| 窗口位置 | 不记忆；固定在主屏左侧并排 | `AppDelegate.layout()` |
| 无 Key 时 | 试管显示"模拟"，**没有任何如何配置的提示** | `AppDelegate.updateInfo` |

### 1.2 首次用户会遇到的 5 个问题

1. **不知道这是什么**：两个透明容器出现在屏幕左侧，没有欢迎、没有说明。
2. **瓶子不是我的**：用 Kimi Code 的人看到的是 GLM 试管和 Codex 酒瓶，一支都对不上。
3. **不知道数据从哪来 / 为什么是"模拟"**：Key 没找到时只有一个小字"模拟"，不知道去哪拿 Key、怎么给。
4. **找不到 app**：没有 Dock 图标；只能右键容器，而容器可能被盖住或拖到屏幕外。
5. **改了不记**：除了尺寸，位置、显示哪些容器、站点等一律不保存，重启归零。

### 1.3 目标

| 目标 | 指标 |
|---|---|
| **零配置可用** | 已在本机用过 Claude Code 接智谱、Codex、Kimi CLI 的用户，启动后**不做任何操作**即看到真实液位 |
| **快速配置** | 从启动到点「完成」≤ 30 秒、≤ 3 步；自动检测全绿的用户 **2 次点击**完成；需要补 Key 的用户 **3 次点击 + 1 次粘贴** |
| **单一语义** | 本期所有容器都是"5 小时窗口 + 周窗口"，液位、HUD、回填逻辑只有一套 |
| 可找回 | 任何时刻 2 次点击内打开设置（右键 → 设置…） |
| 可持久 | 所有用户可见的设置都记住；重启后容器数量、形状、位置一致 |
| 不泄漏 | Key 不出现在日志、HUD、设置窗口明文 |

### 1.4 非目标（本期不做）

- 余额型账户（DeepSeek、智谱按量、Kimi 开放平台）、预算型账户（OpenAI API）、Anthropic 订阅、Gemini CLI、OpenRouter——见 §0 表。
- PRD §4.6 中的**提醒**（随 FR-5.2）、**小组件**（M2）、**价目表**（随 FR-5.1）、**hooks**（随 FR-4.3）、**主题 / 酒类 / 颜色编辑**（M3）。
- ~~多语言~~（已实现：通用 → 语言，跟随系统 / 简体中文 / English，运行时切换）、Keychain 迁移、开机启动的最终方案。

---

## 2. 厂商目录模型（本版核心）

### 2.1 两个维度：账户 × 日志来源

用户说"我是 Kimi 用户"，指的是**他的订阅在 Kimi Code 账户里**；而他可能通过 Kimi CLI、Claude Code（`ANTHROPIC_BASE_URL=api.kimi.com/coding/`）或 pi-agent 去花这个额度。两件事必须分开：

| 维度 | 是什么 | 决定什么 | 本期 |
|---|---|---|---|
| **账户（厂商 × 账户类型）** | 订阅在哪、额度怎么算 | **一支容器显示什么**、颜色、要不要 Key、去哪查 | 智谱 Coding Plan、OpenAI ChatGPT、Kimi Code |
| **日志来源（CLI 适配器）** | 用量事件从哪个文件来 | 只决定**排放动效**和今日统计，**与容器无关、全局自动开启、不对用户暴露** | Claude Code、Codex、pi-agent、Kimi CLI（D10） |

```mermaid
flowchart LR
    subgraph logs["日志来源（全局自动检测，与容器无关）"]
        L1["Claude Code"]
        L2["Codex"]
        L3["pi-agent"]
        L4["Kimi CLI"]
    end
    L1 & L2 & L3 & L4 --> R["用量路由<br/>model 名 + provider / base_url 提示"]
    R --> C1["智谱 Coding Plan"]
    R --> C2["OpenAI ChatGPT"]
    R --> C3["Kimi Code"]
    Q["厂商额度接口 / 本地快照"] -.每 2 分钟定锚.-> C1 & C2 & C3
```

> 同一份 Claude Code 日志里可能同时有 `glm-4.7` 和 `kimi-k2` 的记录——路由后分别流向两支瓶子。这就是为什么要按目录路由而不是按工具绑定。

### 2.2 厂商目录（三条）

| 厂商 | 账户类型 | id | 接口 | Key | 自动检测依据 | 默认外观 | 状态 |
|---|---|---|---|---|---|---|---|
| **智谱** BigModel / Z.ai | Coding Plan（订阅） | `zhipu-coding-plan` | `GET {host}/api/monitor/usage/quota/limit`，`authorization: <key>`；`limits[]` 以 `type+unit+number` 识别：5h `TOKENS_LIMIT/3/5`、周 `TOKENS_LIMIT/6/1`、MCP 月 `TIME_LIMIT/5/1`。站点：国内 `open.bigmodel.cn`（默认）/ 海外 `api.z.ai` | Coding Plan API Key，**用户手填**（引导 / 设置）或环境变量 `ZAI_API_KEY` / `BIGMODEL_API_KEY` / `ZHIPU_API_KEY`；**不从 Claude Code / Codex 配置读取**（2026-12-31 决定） | ① 任一日志 48 h 内有 `glm-*` 用量；② `ANTHROPIC_BASE_URL` 含 bigmodel / z.ai（只看域名，不读 token）；③ Codex zai 配置；④ pi-agent provider `zai-coding*` | 青蓝 `#1E9BD7` · 啤酒 · 试管 · `glm.png` | **已实现**（`ZhipuCodingPlanQuota`） |
| **OpenAI** | ChatGPT 订阅（Codex） | `openai-chatgpt` | rollout `token_count.rate_limits`（primary 5h / secondary 周），文件变化即更新，**零联网**；或 `codex app-server account/rateLimits/read` | 无 | ① `~/.codex/sessions` 48 h 内有含 `rate_limits` 的 rollout；② codex 二进制 | 翠绿 `#10A37F` · 威士忌 · 酒瓶 · `gpt.png` | **已实现**（`CodexRolloutQuota`） |
| **Kimi** / Moonshot | Kimi Code（订阅） | `kimi-code` | `GET https://api.kimi.com/coding/v1/usages`，`Authorization: Bearer <key>`。5h 窗在 `limits[].detail`（`window.duration == 300`）、周窗在 `usage`；**两种响应结构**都要解析（旧 `{usage, limits[]}` / 新 `{usages:{limit_5h, limit_7d, …}}`）；**数值为字符串**；`resetTime` ISO 8601；`user.membership.level` 作套餐名 | Kimi Code API Key。**可自动读取**：`~/.kimi/config.toml`（provider `api_key`）→ `~/.kimi-code/credentials/kimi-code.json`（`access_token`） | ① 任一日志 48 h 内有 `kimi-*` / `moonshot-*` 用量；② `~/.kimi` 或 `~/.kimi-code` 存在；③ `ANTHROPIC_BASE_URL` 含 `api.kimi.com` / `api.moonshot.` | 亮紫 `#7A5AF8` · 试剂 B · 试管 · `kimi.png`（建议，可改） | **本期新增** |

**接口性质说明**（与 PRD §12 风险一致）：智谱监控接口与 Kimi `/usages` 都是厂商第一方但**未写入公开文档**的接口；Codex 走本地文件。三者都按"适配器隔离、失败保留上次快照并标注"处理。据第三方核实，Kimi CLI 自己的状态栏使用同一 `/usages` 接口。

> **目录是数据不是代码**：上表每一列都对应 `ProviderDef` 的一个字段（附录 D）。本期之后加回 DeepSeek 余额、OpenAI API 预算等，只是目录加一条 + 一个 `QuotaSource`，不改引导、设置、容器模型。

### 2.3 液位语义（本期只有一种）

| 项 | 规则 |
|---|---|
| 主液位 | **5 小时窗口**：液位 = 1 − 已用%（接口 / 本地快照定锚） |
| 副信息 | 周窗口剩余%（HUD 第二行） |
| 本地事件 | 按估计容量折算成液位增量，驱动两次轮询之间的排放动效（PRD 3.4，现有逻辑） |
| 回填 | 到达 5h 窗 `resets_at` → 立即拉一次快照 + 回填动效（现有逻辑） |
| HUD | `剩余 77% · 重置 2h14m` / `周剩余 92% · 今日 1.2M` |
| 轮询 | 2 分钟（可设 1 / 2 / 3 / 5 分钟）；本地事件后 30 s 内追加一次（限频）；手动刷新 |

### 2.4 用量路由（事件 → 账户）

路由表来自目录的 `modelPatterns` + 各 CLI 的 provider 提示；**先按模型名，再按提示**；全部不匹配 → 丢弃，诊断日志计数。

| 日志来源 | 判定 | → 账户 |
|---|---|---|
| Claude Code | `message.model` 匹配 `glm-*` | 智谱 Coding Plan |
| Claude Code | `model` 匹配 `kimi-*` / `moonshot-*` | Kimi Code |
| Codex | `model_provider == openai` 或默认，`model` `gpt-*` / `o*` / `codex*` | OpenAI ChatGPT |
| Codex | `model_provider` 指向 zai，`model` `glm-*` | 智谱 Coding Plan |
| pi-agent | `provider` 字段：`zai-coding*` → 智谱；`kimi` / `moonshot` → Kimi；`openai` → OpenAI | 按目录 `providerHints` |
| Kimi CLI（D10） | 全部 | Kimi Code |
| 其余（`deepseek-*`、`claude-*` 等） | — | 丢弃 |

路由目标账户**没有容器**时：事件计入诊断（`TB_LOG_EVENTS` 可见"→ 无容器"），不创建容器、不报错。

### 2.5 典型首次用户

| 画像 | 本机状态（检测后） | 引导第 2 步看到 | 需要做的事 |
|---|---|---|---|
| **智谱 Coding Plan（Claude Code 接 bigmodel）+ Codex**（本机即此类：BASE_URL → bigmodel，Codex 6 个 rollout，pi-agent 19 个会话） | 智谱 ✓ 零配置（Key 自动读自 Claude Code 配置）；OpenAI ✓ 零配置；Kimi ○ 未检测到 | 两行绿、已预勾选 | 点「完成」。**2 次点击** |
| **Kimi Code 订阅，用 Kimi CLI** | Kimi ✓ 零配置（Key 自动读自 `~/.kimi/config.toml`） | 一行绿 | 直接完成 |
| **Kimi Code 订阅，但 Key 不在配置文件里**（例如只在环境变量里、或用了别的 CLI） | Kimi ● 已在用 · 需要 Key | 一行黄 | 粘贴 Key → 验证并保存 → 完成。**3 次点击 + 1 次粘贴** |
| **什么都没装** | 全部 ○ | 顶部提示「未检测到…装好再用一次即可」 | 跳过（桌面出现智谱 + OpenAI 两支默认容器作入口，HUD 标「模拟 · 右键设置」） |

### 2.6 关键用户故事

| # | 作为… | 我想要… | 这样… |
|---|---|---|---|
| US-01 | 任何首次用户 | 看到 app 自动认出了我在用的厂商 | 我知道它已经在工作了 |
| US-02 | Kimi Code 用户 | 桌上是一支 Kimi 瓶子 | 瓶子是我的 |
| US-03 | 没有 Key 的用户 | 在引导里直接粘贴 Key 并验证 | 粘完就能看到真实额度 |
| US-04 | 粘错 Key 的用户 | 立刻看到「Key 无效」 | 不会保存一个坏 Key |
| US-05 | 同时用三家的人 | 三支瓶子并排，各走各的额度 | 一眼看出哪家花得凶 |
| US-06 | 用了一阵的用户 | 右键容器打开设置，添加 / 移除一家、换形状、改站点 | 不用改配置文件 |
| US-07 | 把容器拖到副屏的用户 | 重启后还在副屏原地 | 位置一致 |
| US-08 | 想从头再来的用户 | 重置设置并重新看一遍引导 | 不用去 `~/Library/Preferences` 删文件 |
| US-09 | 想退出的用户 | 有明确的「退出」入口 | 因为没有 Dock 图标 |

---

## 3. 首次启动引导（Onboarding）

### 3.1 触发与结束规则

| 规则 | 内容 |
|---|---|
| **触发** | `SettingsStore.onboardingCompleted == false`：全新安装，或用户在设置里点了「重置设置…」 |
| **窗口** | 无标题栏 Liquid Glass 面板（与设置一致），右上角 × 或 Esc = 跳过；可激活以输入 Key；内容用 SwiftUI（`NSHostingView`）；打开时 `NSApp.activate()`，640 × 480 |
| **悬浮容器** | 引导期间按**检测结果**创建并显示在默认位置（主屏左侧），作为实时预览：勾选 / 取消勾选一家，桌面立即出现 / 消失一支瓶子（D1） |
| **结束** | 「完成」/「跳过」/ 关闭窗口（红色按钮或 ⌘W）三种方式**都算完成**，写入 `onboardingCompleted = true`。「跳过」= 保留检测结果与预勾选 |
| **引导中 ⌘Q** | 不写 `onboardingCompleted`，下次启动再弹 |
| **再次打开** | 设置 → 通用 → 「重新引导…」；预填当前值 |

### 3.2 三步流程

```mermaid
flowchart LR
    S1["① 欢迎<br/>这是什么 · 隐私承诺"] --> S2["② 你在用哪些？<br/>三家各一行 · 预勾选 · 行内补 Key"]
    S2 --> S3["③ 完成<br/>大小 · 使用提示"]
    S1 -. 跳过 .-> Done
    S2 -. 跳过 .-> Done
    S3 --> Done["完成<br/>保存 containers · onboardingCompleted = true"]
```

#### 第 ① 步：欢迎

- 品牌：图标 + 「TokenBottle」+ 一句话「把 token 消耗装进试管与酒瓶，液位就是剩余额度。」
- 三条要点（图标 + 一行文字）：
  - **看得见** —— 液位 = 5 小时窗口剩余额度，颜色 = 厂商，气泡 = 消耗强度
  - **自动识别** —— 自动检测本机的 Claude Code / Codex / pi-agent / Kimi CLI，认出你在用的智谱、OpenAI、Kimi 订阅
  - **零打扰** —— 不上传数据、不读对话正文、不抢焦点；只有查询额度时会联网，且只发给对应厂商
- 按钮：「开始设置 ›」 / 「跳过，直接使用」

#### 第 ② 步：你在用哪些？（核心）

**厂商清单**：进入本步时后台开始检测（3 s 预算），每行先显示「检测中…」再出结果。**三家各一行**：

```
[☑] [logo] 智谱 Coding Plan   ● 已在用 · 近 48h 1.2M tokens · ⚠ 需要 API Key                                  [粘贴 Key ▾]
[☑] [logo] OpenAI ChatGPT      ● 已在用 · 近 48h 6 个会话 · 无需配置
[ ] [logo] Kimi Code           ● 已在用 · 近 48h 210K tokens · Key 已自动读取（~/.kimi/config.toml）    [更换]
    更多厂商（DeepSeek · OpenAI API · Anthropic · Gemini）—— 计划中
```

**行状态与预勾选规则**（详见 §3.3）：

| 行状态 | 含义 | 预勾选 | 行内操作 |
|---|---|---|---|
| ● 已在用 · 零配置 | 48 h 内有用量，且无需 Key 或 Key 已自动读取 | ☑ | 「更换」（Key 类，可换 Key） |
| ● 已在用 · 需要 Key | 48 h 内有用量，Key 不可自动读取 | ☑（容器先以**模拟模式**显示，HUD 标「需要 Key」） | 「粘贴 Key ▾」 |
| ○ 已安装 · 无近期用量 | 装了 CLI / 有目录，但 48 h 无该厂商用量 | ☐ | 「粘贴 Key ▾」（允许提前配置） |
| ○ 未检测到本地用量 | 什么都没检测到（用户可能用别的工具接这家） | ☐，**仍可选**（通用产品：不门禁） | 「粘贴 Key ▾」 |

**行内 Key 输入区**（点「粘贴 Key ▾」或「更换」展开）：

- 说明一句：「在 {厂商控制台} 复制 API Key，粘贴到下面。」（链接来自目录 `keyHelpURL`）
- 站点：仅智谱显示（国内站 / 海外站）
- `SecureField` + 「显示 / 隐藏」切换
- **「验证并保存」**：用输入框 Key + 站点构造**临时** `QuotaSource` → 调额度接口 → 三态：
  - 成功 → 保存到 `KeyStore` → 显示「✓ 套餐 Lite · 5 小时额度已用 23% · 2h14m 后重置」→ 容器立即从模拟模式切到真实额度
  - `401 / 403` → 「✗ Key 无效或无权限」，**不保存**
  - 网络 / 超时 → 「✗ 无法连接 {host}」，不保存，显示次级链接「仍然保存」
- 小字：「Key 仅保存在本机 `~/.config/tokenbottle/keys/{厂商}`（权限 600），只用于请求 {域名}，不会写入日志。」

**自动读取告知**（仅当某家 Key 来自其自家 CLI 配置时显示，本期只有 Kimi）：「ℹ️ Kimi Key 由 `~/.kimi/config.toml` 自动读取。 ☑ 允许从厂商自家 CLI 配置自动读取 Key」（D4）

**什么都没检测到**：顶部提示条「未检测到 Claude Code / Codex / pi-agent / Kimi CLI。安装并使用任意一个后，TokenBottle 会自动识别。你可以先跳过。」

- 按钮：「‹ 上一步」 / 「下一步 ›」 / 「跳过」
- 「下一步」可用条件：至少勾选一家

#### 第 ③ 步：完成

- **大小**：分段控件 ○ 小 ● 中 ○ 大，**立即生效**
- 摘要一行：「将在桌面显示 N 支容器：智谱 Coding Plan、OpenAI ChatGPT」
- **使用提示卡**（4 条，短句）：
  - 拖拽容器可移动，位置会记住
  - 右键容器：更换瓶子 / 大小 / 设置…
  - 鼠标悬停查看剩余与重置倒计时
  - TokenBottle 没有 Dock 图标；退出请右键 → 退出，或 ⌘Q
- 按钮：「‹ 上一步」 / 「完成」

「完成」时：保存 `containers` → 关闭引导 → 每支容器播放一次**回填动效**作为"你好"（复用 `LiquidSimulation.refill()` 的视觉，不改 `targetLevel`）。

### 3.3 检测规则与预勾选（`SourceDetector`）

检测结果分两层：**日志来源层**（全局）和**厂商层**（按目录）。

**日志来源层**：

| 来源 | 目录 | 判定 | 输出 |
|---|---|---|---|
| Claude Code | `~/.claude/projects/**/*.jsonl` | 目录存在 + 48 h 内修改的 `*.jsonl` 数 | 文件数；`settings.json` 的 `ANTHROPIC_BASE_URL` **域名**（不读 token 值） |
| Codex | `~/.codex/sessions/**/rollout-*.jsonl` | 同上 + codex 二进制 | 文件数；最近 rollout **是否含 `rate_limits`** |
| pi-agent | `~/.pi/agent/sessions/**/*.jsonl` | 目录存在 + 文件数 | 文件数 |
| Kimi CLI（D10） | `~/.kimi/**/*.jsonl`、`~/.kimi-code/**/*.jsonl` | 目录存在 + 文件数 | 文件数 |

**厂商层**（输入是上层的文件数 + 48 h 内**按模型名统计的用量**）：

| 厂商 | 「已在用」判定（任一） | 「零配置」判定 |
|---|---|---|
| 智谱 | 48 h 内有 `glm-*` 用量；或 BASE_URL 含 bigmodel / z.ai；或 Codex zai 配置；或 pi provider `zai-coding*` | Key 可解析（环境变量 / 设置 / 自动读取） |
| OpenAI | 48 h 内有 Codex `gpt*/o*/codex*` 用量；或 codex 二进制存在 | 总是（本地快照） |
| Kimi | 48 h 内有 `kimi-*` / `moonshot-*` 用量；或 `~/.kimi` / `~/.kimi-code` 存在；或 BASE_URL 含 `api.kimi.com` / `api.moonshot.` | Key 可解析 |

- "48 h 内按模型名统计用量"：复用 `LogWatcher` 的枚举 + 关键字预过滤，**只数模型名，不解析 usage**，总预算 3 s；超时的项标「未验证」。
- 结果缓存 10 s；「重新检测」强制刷新。
- 全部在后台队列；**不读取、不输出任何 Key 的值**（只判断"能否解析到"）。

### 3.4 跳过与默认值

| 设置 | 跳过时的值 |
|---|---|
| 容器 | **检测结果为「已在用」的厂商**各一支（需要 Key 的以模拟模式显示）；**一个都没有** → 智谱 Coding Plan + OpenAI ChatGPT 两支默认容器（模拟模式，作入口） |
| 形状 | 目录默认（智谱 试管、OpenAI 酒瓶、Kimi 试管） |
| 大小 | 中 |
| 智谱站点 | 国内站 |
| 轮询间隔 | 2 分钟 |
| 自动读取其他工具配置的 Key | 开（D4） |

### 3.5 边界情况

| 情况 | 行为 |
|---|---|
| 检测超时 | 该行标「未验证」，可继续 |
| 粘贴 Key 时离线 | 「无法连接」+「仍然保存」（保存后首次轮询成功即生效） |
| Kimi `/usages` 返回 403 | 提示「Kimi 拒绝了请求」；D9：显式提供「以 Kimi CLI 身份重试」 |
| 用户取消全部勾选 | 「下一步」禁用 |
| 多显示器 | 引导窗口居中于鼠标所在屏幕；容器在主屏默认位置 |
| 「减弱动态效果」 | 引导无动画；「完成」回填按 PRD 6.3 退化为线性过渡 |
| 引导窗口被容器 `.floating` 层级盖住 | 引导窗口也用 `.floating` 并在容器之后 `orderFront`（§10 R2） |
| 目录里的 logo PNG 缺失（如 `kimi.png`） | 着色器已支持 `nil` 纹理 → 不画 logo |

---

## 4. 设置窗口

### 4.1 入口

| 入口 | 优先级 | 说明 |
|---|---|---|
| 右键容器 → 「设置…」（`⌘,`） | **P0** | 本期主入口 |
| 右键容器 → 「重新引导…」 | **P0** | 打开 §3 的引导 |
| 菜单栏图标 → 「设置…」 | P1 | §7 |
| URL scheme `tokenbottle://settings` | P2 | 随 FR-4.4 |

设置窗口：**无标题栏 Liquid Glass 面板**（`glassEffect`，圆角 22），顶部居中分段 Tab + 右上角 ×，Esc 关闭；SwiftUI 内容，560 × 560，**单例**，`level = .floating`，可拖动。排版参考 Mole：分组小标题 → 每行「粗标题 + 一行说明 + 右侧控件」，不放长说明。关闭 = 隐藏；设置已实时保存，无需「确定」。

### 4.2 结构：三个 Tab

```
┌─ TokenBottle 设置 ─────────────────────────────────┐
│ [ 通用 ]  [ 容器 ]  [ 数据源 ]                        │
├──────────────────────────────────────────────────────┤
│                                                      │
│               （当前 Tab 内容）                        │
│                                                      │
│ v0.2 · 本地构建                                       │
└──────────────────────────────────────────────────────┘
```

### 4.3 Tab：通用

| 项 | 控件 | 默认 | 生效 | 优先级 |
|---|---|---|---|---|
| 登录时自动启动 | Toggle | 关 | 立即（`SMAppService`） | P1（需验证） |
| 自动读取其他工具配置中的 Key | Toggle | 开（D4） | 立即重新解析所有 Key | P0 |
| 重新引导… | 按钮 | — | 二次确认后打开引导 | P0 |
| 重置设置… | 按钮 | — | 见下 | P0 |
| 关于 | 静态 | — | 版本 · 构建方式 · 数据路径 · 图标版权说明 | P0 |

**重置设置…**：确认「将清除所有设置、容器与窗口位置。已保存的 Key 不会删除，可在「数据源」中逐个删除。重置后将重新显示引导。」→ [取消] [重置]。重置后：清空 `UserDefaults` 本 app 域 → 立即打开引导，无需重启。

### 4.4 Tab：容器（动态列表）

```
容器                                  [+ 添加 ▾]
─────────────────────────────────────────────────
≡  [试] 智谱 Coding Plan       形状 [试管 ▾]   ☑ 显示
≡  [酒] OpenAI ChatGPT         形状 [酒瓶 ▾]   ☑ 显示      [移除]
─────────────────────────────────────────────────
大小   ○ 小  ● 中  ○ 大          （全部容器同步，底边不动）
鼠标悬停显示详情浮层  ☑          漂浮 logo  ☑
录屏 / 屏幕共享时隐藏  ☐          窗口层级  [置顶 ▾]（P1）
鼠标穿透（⌥ 临时恢复）☐（P1）
[ 重置窗口位置 ]
```

| 项 | 行为 | 优先级 |
|---|---|---|
| 容器行 | 一行 = `ContainerConfig` 一条；**至少保留一支** | **P0** |
| 形状 | 试管 / 酒瓶，立即（`renderer.shape`） | P0 |
| 显示 | 立即 `orderOut` / `orderFrontRegardless`；隐藏 = 停渲染、**轮询继续**（D5） | **P0** |
| 移除 | 二次确认「移除后不再跟踪 {厂商}；Key 保留」→ 删 `ContainerConfig`；容器 `orderOut` 并释放 | P0 |
| **+ 添加 ▾** | 列出**尚无容器**的厂商（本期三家）；选择 → 创建容器，若需 Key 则展开 §4.5 对应卡 | **P0** |
| 大小 | 沿用 `AppDelegate.setSize`，所有容器同步 | **P0**（已有） |
| 悬停浮层 / 漂浮 logo / 录屏隐藏 | 立即（原 `I` / `O` / `P` 调试键收编） | P0 |
| 窗口层级 / 鼠标穿透 | 立即 | P1 |
| 重置窗口位置 | 全部容器回主屏左侧并排 | P0 |

**布局规则**：N 支容器默认自主屏左侧 48 pt 起、垂直居中、横向并排、间距 24 pt；顺序 = `containers.order`。用户拖动后按 `panelPositions[id]` 恢复；找不到对应屏幕 → 回默认位。

### 4.5 Tab：数据源

**账户卡片**（每个已有容器的厂商一张，按容器顺序）：

| 项 | 智谱 Coding Plan | OpenAI ChatGPT | Kimi Code |
|---|---|---|---|
| 状态行 | ● 已连接 · 上次成功 14:32 · 5h 已用 23% · 周 8% · 2h14m 后重置 ／ ○ 模拟模式 ／ ⚠ 离线（最近错误） | 同左 | 同左 |
| API Key | `SecureField` 掩码末 4 位；「来源：设置中保存 / 环境变量」；「验证并保存」「删除 Key」 | 无此项 | 同智谱；来源还可为 `~/.kimi/config.toml`（自家 CLI 配置，可关） |
| 站点 | 国内站 / 海外站；切换后重建 `QuotaSource` 并立即刷新 | — | — |
| 轮询间隔 | 1 / 2 / 3 / 5 分钟 | 同 | 同 |
| 立即刷新 | 按钮 | 按钮 | 按钮 |

**日志来源**（全局，与容器无关；**对用户不可见**——通用产品里用户未必用这几个 CLI，后台静默扫描，目录不存在即空操作；没有日志时液位只随额度接口更新，不显示「今日」）：

| 来源 | Toggle | 目录（可编辑，P1） | 近 48h 文件数 |
|---|---|---|---|
| Claude Code | 开 | `~/.claude/projects` | N |
| Codex | 开 | `~/.codex/sessions` | N |
| pi-agent | 开 | `~/.pi/agent/sessions` | N |
| Kimi CLI（D10） | 开 | `~/.kimi`、`~/.kimi-code` | N |

- 关闭某来源：`LogWatcher` 跳过该根目录；**已统计的今日用量保留**；重新打开后从上次 offset 继续。
- 底部「重新检测」→ 重跑 `SourceDetector`。

### 4.6 实时生效 vs 需重启

**设计约束：没有任何设置需要重启 app。** 全部通过 `SettingsStore` 变更广播 → `AppDelegate` / `DataHub` / `LiquidPanel` 即时应用；增删容器即时创建 / 释放 `LiquidPanel`。

### 4.7 与 PRD §4.6 的映射

| PRD 分组 · 项 | 本 spec |
|---|---|
| 外观 · 主题 / 酒类 / 颜色 / 刻度 / 背景 | M3 主题系统（颜色 / 酒类本期来自目录默认值） |
| 外观 · 容器类型 / 缩放 | 容器 Tab **P0** |
| 容器 · 容器列表（绑定 / 容量 / 模式） | 容器 Tab 列表 **P0**；容量口径固定 5h + 周；自定义规则 M3 |
| 数据源 · 各来源开关 | **P0** |
| 数据源 · 目录覆盖 | P1 |
| 数据源 · Key / 站点 / 轮询 → 推广为每家厂商 | **P0** |
| 数据源 · hooks / 价目表 | 随 FR-4.3 / FR-5.1 |
| 悬浮窗 · 层级 / 穿透 / 全屏 / 跨 Space | P1 |
| 悬浮窗 · 录屏时隐藏 / 位置 | **P0** |
| 小组件 / 提醒 | M2 / 随 FR-5.2 |
| 通用 · 开机启动 | P1（需验证） |
| 通用 · 语言 / 导入导出 | P2 |
| 通用 · 重置 | **P0** |

---

## 5. 配置模型与持久化

### 5.1 `SettingsStore`

```swift
// Sources/Settings/SettingsStore.swift
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    // 引导
    @Published var onboardingCompleted: Bool        // false
    @Published var firstLaunchAt: Date?

    // 容器（对齐 PRD §9 ContainerConfig）
    @Published var containers: [ContainerConfig]

    // 显示（全局）
    @Published var sizeTier: Int                    // 1 中（复用现有 key "sizeTier"）
    @Published var hudOnHover: Bool                 // true
    @Published var logoVisible: Bool                // true
    @Published var hideFromScreenCapture: Bool      // false
    @Published var windowLevel: String              // "floating"（P1）
    @Published var mouseThrough: Bool               // false（P1）

    // 账户（按 ProviderDef.id 存）
    @Published var siteByProvider: [String: String]       // "zhipu-coding-plan": "cn"
    @Published var pollByProvider: [String: Int]          // 秒；缺省 120
    @Published var autoReadKeyFromOtherTools: Bool        // true（D4）

    // 日志来源
    @Published var localSources: Set<String>         // ["claudeCode","codex","piAgent","kimi"]
    @Published var sourceDirs: [String: String]      // 覆盖目录（P1）

    // 通用
    @Published var launchAtLogin: Bool               // false（P1）

    // 界面状态
    @Published var panelPositions: [String: CodablePoint]   // containerID → 原点 + 屏幕 frame
}

struct ContainerConfig: Codable, Identifiable, Equatable {
    let id: UUID
    var providerID: String        // "zhipu-coding-plan" / "openai-chatgpt" / "kimi-code"
    var shape: Int32              // 0 试管 / 1 酒瓶
    var visible: Bool
    var order: Int
    // 额度类型、颜色、酒类、Key 需求、轮询默认值…全部从目录 ProviderDef 读取，不冗余存储
}
```

- 每个属性 `didSet` → 写 `UserDefaults` → `NotificationCenter.post(name: .settingsDidChange, userInfo: ["key": …])`。
- SwiftUI 侧 `@ObservedObject`；AppKit 侧订阅通知。
- `CodablePoint` 记录窗口原点 + 所在屏幕 `frame`；恢复时按 `frame` 匹配屏幕，找不到则回默认布局。

### 5.2 `KeyStore`（多 Key）

```swift
final class KeyStore {
    static let shared = KeyStore()
    func get(_ providerID: String) -> (key: String, source: String)?   // 解析链见 §5.4
    func set(_ key: String, for providerID: String) throws              // 写 ~/.config/tokenbottle/keys/<id>，0600
    func delete(_ providerID: String)
    var storedIDs: [String]
}
```

- 文件名：智谱 → **沿用** `~/.config/tokenbottle/glm_key`；Kimi → `~/.config/tokenbottle/keys/kimi-code`；OpenAI 无 Key。
- 目录不存在则创建（`0700`）；写入用临时文件 + `rename`，避免半写。

### 5.3 存储位置

| 数据 | 位置 | 说明 |
|---|---|---|
| 全部偏好 | `UserDefaults.standard`（域 `local.tokenbottle`） | 重建 app 不影响 |
| 智谱 / Kimi Key | `~/.config/tokenbottle/…`，**0600** | 智谱沿用 `glm_key` |
| 窗口位置 | 同偏好 | — |

### 5.4 Key 解析链（按厂商）

```
1. 环境变量（目录 envVars）
     智谱：ZAI_API_KEY / BIGMODEL_API_KEY / ZHIPU_API_KEY      Kimi：KIMI_API_KEY / MOONSHOT_API_KEY
2. KeyStore：~/.config/tokenbottle/…                             —— 用户在设置里保存的
3. 自动读取（仅当 autoReadKeyFromOtherTools == true）：目录 keyHints 逐条尝试
     智谱：  无（仅环境变量与手填；不从 Claude Code / Codex 配置读取）
     Kimi：~/.kimi/config.toml（provider api_key）→ ~/.kimi-code/credentials/kimi-code.json（access_token）
4. 都没有 → 模拟模式
```

- 设置里保存的 Key **优先于**自动读取。
- 界面始终显示「来源：…」。
- 删除 Key = 删第 2 层；自动读取链仍可兜底（并明确告知）。

### 5.5 迁移与兼容

- `sizeTier`：复用现有 key。
- `~/.config/tokenbottle/glm_key`：复用为智谱 Key 文件。
- **容器迁移**：首次以新版本启动时若 `containers` 为空 → 按检测 / 引导生成；检测为空 → `zhipu-coding-plan`(试管) + `openai-chatgpt`(酒瓶)。
- **老用户也会看到一次引导**（D7）。
- 无迁移脚本。

---

## 6. 与现有代码的改动点（研发视角）

### 6.1 架构变化：从两个写死的 Channel 到目录驱动

```swift
// 每家一个 QuotaSource；统一产出 AccountSnapshot
protocol QuotaSource {
    var providerID: String { get }
    var pollInterval: TimeInterval { get }
    func fetch() async throws -> AccountSnapshot
    static func verify(key: String, site: Site) async -> VerifyResult   // 引导 / 设置里的「验证并保存」
}

struct AccountSnapshot {            // 泛化现有 PlanSnapshot
    var windows: [QuotaWindow: QuotaSnapshot]   // .fiveHour / .weekly
    var planName: String?
    var fetchedAt: Date
}
```

| 实现 | 厂商 · 账户 | 要点 | 级别 |
|---|---|---|---|
| `ZhipuCodingPlanQuota`（已有，改造） | 智谱 Coding Plan | 迁出 `Data.swift`；conform 协议 | MVP |
| `CodexRolloutQuota`（已有，改造） | OpenAI ChatGPT | 同上 | MVP |
| `KimiCodingQuota` | Kimi Code | 两种响应结构；字符串数值；D9 UA；`membership.level` → 套餐名映射（`LEVEL_INTERMEDIATE` → Moderato 等） | MVP |

### 6.2 文件级改动

| 文件 | 改动 | 级别 |
|---|---|---|
| `Sources/Providers/ProviderCatalog.swift` | **新增**：目录（附录 D 结构 + §2.2 数据）、`route(event) -> providerID` | MVP |
| `Sources/Providers/*.swift` | **新增**：三个 `QuotaSource`；前两个从 `Data.swift` 迁出 | MVP |
| `Sources/Settings/SettingsStore.swift` | **新增**：§5.1 | MVP |
| `Sources/Settings/KeyStore.swift` | **新增**：§5.2 | MVP |
| `Sources/Settings/SourceDetector.swift` | **新增**：§3.3 两层检测 | MVP |
| `Sources/Settings/SettingsWindow.swift` | **新增**：三 Tab SwiftUI 视图 | MVP |
| `Sources/Settings/OnboardingWindow.swift` | **新增**：三步向导；第 2 步厂商清单 | MVP |
| `AppDelegate.swift` | `panels: [LiquidPanel]` 按 `containers` 动态创建 / 释放；`channel(for:)` 改为按 `providerID` 查 `DataHub`；启动恢复位置；订阅 `.settingsDidChange` | MVP |
| `Renderer.swift` `LiquidPanel` | 持有 `containerID` / `providerID`；右键菜单加「设置…」「重新引导…」「移除此容器」；`windowDidMove` 防抖保存位置 | MVP |
| `Data.swift` `DataHub` | `channels: [String: Channel]` 按目录动态；`handle` 走 `ProviderCatalog.route`；每个 Channel 挂 `QuotaSource`；轮询间隔可变 | MVP |
| `Data.swift` `LogWatcher` | `roots` 可配置；Kimi CLI 适配器（D10，待样本验证） | MVP / D10 |
| `Data.swift` `GLMKey` | 泛化为 `KeyStore` + 目录 `keyHints` | MVP |
| `Assets/` | 新增 `kimi.png`（用户提供；缺失则不画） | MVP |
| `build.sh` | 链接 `-framework SwiftUI` | MVP |
| `Info.plist` | `CFBundleShortVersionString` 0.1 → 0.2 | MVP |
| `app/README.md` | 「数据源」表改为按目录描述；「快捷键」表标注 `I`/`O`/`P` 已移入设置；补「设置入口」一节 | MVP |

### 6.3 Key 验证实现

- 用输入框 Key + 站点构造**临时** `QuotaSource`（不读全局 `KeyStore`），调 `fetch`。
- 结果映射：成功 → 「套餐 {plan} · 5 小时额度已用 {pct}% · {倒计时}后重置」；`401/403` → 「Key 无效或无权限」；其他 HTTP → 「服务返回 HTTP xxx」；`URLError` → 「无法连接」。
- 临时对象用完即弃；Key 不进日志（沿用 `dropFirst` 脱敏）。

### 6.4 已完成的技术验证

| 验证项 | 结果 |
|---|---|
| CLT + swiftc（Swift 6.3.3，SDK 26.5，无 Xcode）编译 / 链接 `import SwiftUI` + `NSHostingView` + `Form{SecureField,Picker,Toggle}` + `.glassEffect(.regular, in:)` + `SMAppService` | **通过**（2026-12-30，产物 72 KB） |
| 本机检测样本：`~/.claude` BASE_URL → bigmodel；`~/.codex` 6 个 rollout、无 `model_provider` 覆盖；`~/.pi/agent` 19 个会话；无 `~/.kimi` | 与 §2.5 第一行画像一致：智谱零配置 + OpenAI 零配置 |
| Kimi `/usages` 字段 | 已查证（附录 E）；**联调待做**，需一把 Kimi Code 测试 Key |
| SwiftUI 窗口在 `.accessory` app 中激活、与 `.floating` 容器层级 | 待 S0 验证 |

---

## 7. 菜单栏图标（配套项，P1）

**为什么需要**：`LSUIElement` app 的稳定入口。多容器后更容易出现"容器被盖住 / 拖到屏幕外"。

**最小范围**（与 PRD FR-2.2 的区别：不做动态液位、不做弹出面板，留给 M2）：

- `NSStatusItem`，图标：`NSSymbolConfiguration` 的 `cylinder.split.1x2` 或品牌图缩略。
- 菜单：每支容器一行「显示 {厂商}」☑ / 「设置…」/ 「添加容器 ▾」/ 「立即刷新全部」/ 「退出 TokenBottle」。
- 有了它，「至少保留一支可见」的限制可放开。

建议：**MVP 之后**做，半天工作量。

---

## 8. 范围

| 范围 | 内容 |
|---|---|
| **MVP（本期）** | 目录三条 + 容器模型 + 用量路由（架构泛化）；引导三步（第 2 步三家各一行）；设置三 Tab（容器列表 + 三张账户卡 + 日志来源）；`SettingsStore` / `KeyStore`；Key 解析链泛化；`KimiCodingQuota`；右键入口；位置记忆；`build.sh` / README / 版本号 |
| **MVP 内可选（D10）** | Kimi CLI 日志适配器（~0.5 天）：有则 Kimi 容器有排放动效与今日统计；无则仅靠接口定锚（每 2 分钟），容器照常工作 |
| **MVP 后 P1** | 菜单栏图标（§7）· 窗口层级 / 鼠标穿透 · 目录覆盖完整编辑 · 开机启动（验证后）· Keychain（验证后） |
| **P2** | 余额型账户（DeepSeek / 智谱按量 / Kimi 开放平台）· 预算型（OpenAI API）· Anthropic OAuth · Gemini · OpenRouter · 「其他」容器 · 路由表编辑 · URL scheme · 语言 · 导入导出 · 提醒 Tab · 容器拖拽排序 |

> **为什么 MVP 就要做架构泛化**：如果仍按两个写死的容器做引导和设置，之后每加一家都要改引导、设置、HUD、DataHub 四处；泛化后每家只是一个 `ProviderDef` + 一个 `QuotaSource`。多出的约 1.5 天换来之后每家 0.5–1 天。

---

## 9. 验收标准

1. **全新环境**（无 plist、无 Key、无 `~/.claude` `~/.codex` `~/.pi` `~/.kimi`）：首次启动 → 弹出引导，第 2 步三行全部 ○ + 顶部提示条；「跳过」→ 桌面出现智谱 + OpenAI 两支默认容器（HUD「模拟 · 右键设置」）；再次启动不再弹。
2. **本机环境**（智谱 via Claude Code + Codex）：第 2 步智谱、OpenAI 两行 ● 已在用、已预勾选；智谱行显示「⚠ 需要 API Key」+「粘贴 Key」，**不读 Claude Code 配置**；粘贴 Key → 「✓ 套餐 …」→ 容器 ≤ 3 s 显示真实液位。从启动到完成：OpenAI 零配置；智谱 **3 次点击 + 1 次粘贴**。
3. 第 2 步取消全部勾选 → 「下一步」禁用。
4. 第 3 步切「大」→ 所有容器立即放大（底边不动）；重启后仍为「大」。
5. 引导中 ⌘Q → 下次启动再弹引导；关闭窗口（⌘W）→ 视为跳过。
6. **Kimi**：`~/.kimi/config.toml` 有 Key → Kimi 行「零配置」，容器 ≤ 3 s 显示真实 5h 液位；粘贴错误 Kimi Key → ≤ 5 s「✗ Key 无效或无权限」，未写入文件；粘贴正确 → 显示套餐名与百分比，`~/.config/tokenbottle/keys/kimi-code` 权限 `600`。
7. 勾选三家 → 桌面三支容器并排、颜色各异；移除中间一支 → 其余位置不跳、重启后一致。
8. Claude Code 日志里同时有 `glm-*` 与 `kimi-*` 用量 → 两行都 ●；用量分别流向两支容器（`TB_LOG_EVENTS` 可见）；`deepseek-*` 用量 → 丢弃并计数，不崩溃。
9. 粘贴错误智谱 Key「验证并保存」→ ≤ 5 s「✗ Key 无效或无权限」，**未写入**文件；粘贴正确 → 容器 ≤ 3 s 内切到真实额度。
10. 关闭「自动读取其他工具配置中的 Key」→ 无设置层 Key 的厂商变「需要 Key」；重新打开 → 恢复。
11. `grep -r "<任一 Key 明文>" ~/Library/Logs app/build stdout` 无结果；所有 Key 字段默认掩码。
12. 右键 → 「设置…」→ 窗口在容器**上方**；「+ 添加」只列尚无容器的厂商；添加后桌面立即多一支；最后一支容器的「显示」与「移除」禁用。
13. 把两支容器分别拖到副屏与主屏右上，重启 → 位置一致；拔掉副屏再开 → 那支回主屏默认位。
14. 「重置设置…」→ 确认 → 引导立即出现；Key 文件仍在；容器由引导重建。
15. 系统开启「减弱动态效果」时，引导与「完成」回放均无持续动画。

---

## 10. 风险

| # | 风险 | 影响 | 缓解 |
|---|---|---|---|
| R1 | SwiftUI 在 CLT 运行时（非 Xcode）下的实际表现 | 已验证可编译链接，运行时未知 | S0 第一天做 hello window；退路：`NSGridView` 纯 AppKit |
| R2 | `.accessory` app 的窗口激活与 `.floating` 容器层级 | 设置窗口被容器盖住 | 窗口 `.floating` + `activate` + `makeKeyAndOrderFront`；退路：引导期间容器降 `.normal` |
| R3 | **读取其他工具配置里的 Key**的隐私边界 | 与 PRD §8「不读取其他工具的 API Key」冲突 | D4：默认开 + 显式告知 + 可关；同步修订 PRD §8 / §13.2 |
| R4 | Kimi `/usages` 为第一方但未写入文档；两种响应结构；字符串数值；可能校验 UA | 解析失败 / 403 | 双结构解析 + 容错转换；D9 显式重试；**联调失败则 Kimi 行标「计划中」发布，架构不变** |
| R5 | 智谱监控接口变更（既有风险） | 智谱容器退回模拟 | 适配器隔离；按 `type+unit+number` 识别；保留上次快照并标注 |
| R6 | ad-hoc 签名导致 `SMAppService` 不稳定 | 登录项失效 | 开机启动标 P1 并在 S0 验证 |
| R7 | 用户把所有容器都藏了 / 移除了 | 找不到 app | MVP 禁止全部隐藏 / 移除；P1 菜单栏图标 |
| R8 | 多容器性能（每支一个 `NSPanel` + Metal 层） | 能耗 | 沿用 PRD 6.4：遮挡即停、空闲 30 fps；S0 用 3 支容器测 CPU |

---

## 11. 待确认决策

| # | 问题 | 建议 | 理由 |
|---|---|---|---|
| **D1** | 引导期间悬浮容器是否显示？ | **显示**（按检测 / 勾选实时增减） | 勾一家出一支，比任何文案都直观 |
| **D2** | 直接关闭引导窗口 = 跳过，还是下次再弹？ | **= 跳过** | 开发者习惯"关掉就别再烦我" |
| **D3** | Key 本期存哪里？ | **文件 `~/.config/tokenbottle/…`（0600）**；Keychain 放 P1 | 现有机制、无签名依赖；PRD 原文「仅存 Keychain」需修订 |
| **D4** | 是否从其他工具配置**自动读取** Key？ | **已定（2026-12-31）：智谱 Key 不从 Claude Code / Codex 配置读取，用户手填或环境变量；Kimi 可从自家 CLI 配置读取，显式告知来源并提供开关** | 读取别的工具的凭据文件边界敏感；Kimi 读的是其自家 CLI 配置，性质不同 |
| **D5** | 隐藏容器时是否停止额度轮询？ | **继续轮询，只停渲染** | 成本可忽略 |
| **D6** | 菜单栏图标是否提前到 MVP？ | **MVP 之后** | 右键入口够用且有「至少保留一支」兜底 |
| **D7** | 老用户升级后也看一次引导？ | **是** | 此前没有任何设置界面 |
| **D8** | 智谱默认站点 | **国内站 `open.bigmodel.cn`** | 本机 pi-agent provider 为 `zai-coding-cn`（PRD §13.2 #2） |
| **D9** | Kimi `/usages` 若返回 403（疑似校验 UA） | 先诚实 UA `TokenBottle/0.2`；403 时提示并提供「以 Kimi CLI 身份重试」按钮，记住选择 | 不默认伪装；把选择权交给用户 |
| **D10** | Kimi CLI 日志适配器是否进 MVP？ | **不进**（~0.5 天，MVP 后补） | 容器靠接口定锚已完整可用；Claude Code / pi-agent 走 Kimi 的用量已被现有适配器捕获 |
| **D11** | Claude 订阅：是否允许读取 Claude Code 的 OAuth 登录凭据？ | **已定并实现**：默认关，显式「授权并验证」；每次请求现读、不落盘；只发给 api.anthropic.com；可撤销；Keychain 与 `~/.claude/.credentials.json` 取未过期且最晚者；备用可手动粘贴 accessToken（会过期） | 不读就无法显示订阅额度；边界靠流程约束。接口 `GET /api/oauth/usage` 为 undocumented，字段已查证、经 fixture 验证，真实联调待有订阅的环境 |

> D3 / D4 确认后需同步修订 `docs/PRD.md` §8「安全」与 §13.2 #1 #2，并把附录 A 的"模型 → 颜色"改为"厂商 → 颜色"。

---

## 12. 节奏建议（单一 MVP）

| 阶段 | 内容 | 预估 |
|---|---|---|
| **S0 技术验证** | SwiftUI hello window 在 `.accessory` app 中运行；激活 / 层级；`UserDefaults` 持久；**3 支容器并排的 CPU**；`SMAppService` 在 ad-hoc 签名下是否可用 | 0.5 天 |
| **S1 架构泛化** | `ProviderCatalog` + `ContainerConfig` + `QuotaSource` 协议；`DataHub` 动态 Channel 与路由；`LiquidPanel` 动态创建；`KeyStore` 多 Key | 1.5 天 |
| **S2 Kimi** | `KimiCodingQuota`（双结构、字符串数值、UA）+ 联调 + `kimi.png` | 1 天 |
| **S3 设置** | `SettingsStore`；右键入口；容器 Tab；位置记忆；数据源 Tab（三张卡 + 日志来源）；通用 Tab | 1 天 |
| **S4 引导** | `SourceDetector` 两层检测；三步向导；第 2 步厂商清单；Key 验证并保存；完成回填 | 1.5 天 |
| **S5 收尾** | README / build.sh / 版本号；按 §9 验收 | 0.5 天 |

合计约 **6 天**。（D10 若选进 MVP：+0.5 天。）联调需一把 Kimi Code 测试 Key；智谱已有。

---

## 附录 A：引导文案（zh-Hans，可直接使用）

**① 欢迎**

> **TokenBottle**
> 把 token 消耗装进试管与酒瓶，液位就是剩余额度。
>
> ◉ **看得见**　液位 = 5 小时窗口剩余额度，颜色 = 厂商，气泡 = 消耗强度
> ◉ **自动识别**　自动检测本机的 Claude Code / Codex / pi-agent / Kimi CLI，认出你在用的智谱、OpenAI、Kimi 订阅
> ◉ **零打扰**　不上传数据、不读对话正文、不抢焦点；只有查询额度时会联网，且只发给对应厂商
>
> [ 开始设置 › ]　　[ 跳过，直接使用 ]

**② 你在用哪些？**

> **你在用哪些？**
> 已自动检测本机。勾选的就是桌上会出现的瓶子；需要 Key 的在这里粘贴。
>
> （厂商清单，§3.2）
> ℹ️ 未检测到 Claude Code / Codex / pi-agent / Kimi CLI。安装并使用任意一个后，TokenBottle 会自动识别。你可以先跳过。　← 全部未发现时
>
> ▾ {厂商} API Key
> 在 {控制台链接} 复制 API Key，粘贴到下面。
> 站点：◉ 国内站（open.bigmodel.cn）　○ 海外站（z.ai）　← 仅智谱
> [ •••••••••••••• ] [👁]　[ 验证并保存 ]
> ✓ 套餐 Lite · 5 小时额度已用 23% · 2 小时 14 分后重置
> 小字：Key 仅保存在本机 ~/.config/tokenbottle/…（权限 600），只用于请求 {域名}，不会写入日志。
>
> ℹ️ Kimi Key 由 ~/.kimi/config.toml 自动读取。 ☑ 允许从厂商自家 CLI 配置自动读取 Key　← 仅当有自动读取（本期只有 Kimi）
>
> [ ‹ 上一步 ]　　[ 下一步 › ]　　[ 跳过 ]

**③ 完成**

> **完成**
> 将在桌面显示 2 支容器：智谱 Coding Plan、OpenAI ChatGPT
> 大小：○ 小　● 中　○ 大　（立即生效，看一眼桌面左侧）
>
> 使用提示
> · 拖拽容器可移动，位置会记住
> · 右键容器：更换瓶子 / 大小 / 设置…
> · 鼠标悬停查看剩余与重置倒计时
> · TokenBottle 没有 Dock 图标；退出请右键 → 退出，或 ⌘Q
>
> [ ‹ 上一步 ]　　[ 完成 ]

**行内状态文案**

| 状态 | 文案 |
|---|---|
| 零配置（无 Key） | ● 已在用 · 近 48h {用量} · 无需配置 |
| 零配置（Key 已自动读取） | ● 已在用 · 近 48h {用量} · Key 已自动读取（{来源}）[更换] |
| 需要 Key | ● 已在用 · 近 48h {用量} · ⚠ 需要 API Key [粘贴 Key ▾] |
| 已安装无用量 | ○ 已安装（{目录}），近 48 小时无用量 [粘贴 Key ▾] |
| 未检测到 | ○ 未检测到本地用量，可直接添加 |

**验证结果文案**

| 情况 | 文案 |
|---|---|
| 成功 | ✓ 验证成功 · 套餐 {plan} · 5 小时额度已用 {pct}% · {倒计时}后重置 |
| 401 / 403 | ✗ Key 无效或无权限，请检查后重新粘贴 |
| Kimi 403（疑似 UA） | ✗ Kimi 拒绝了请求。 [以 Kimi CLI 身份重试] |
| 其他 HTTP | ✗ 服务返回 HTTP {code}，请稍后重试 |
| 网络 / 超时 | ✗ 无法连接 {host}。仍然保存（链接） |

**重置确认**

> 将清除所有设置、容器与窗口位置。已保存的 Key 不会删除，可在「数据源」中逐个删除。重置后将重新显示引导。
> [ 取消 ]　[ 重置 ]

**移除容器确认**

> 移除后不再跟踪 {厂商}；已保存的 Key 保留，随时可从「添加」重新加回。
> [ 取消 ]　[ 移除 ]

**删除 Key 确认**

> 删除后 {厂商} 将回到模拟模式，或回退到自动读取的 Key（若已开启）。
> [ 取消 ]　[ 删除 ]

## 附录 B：默认值总表

| Key | 类型 | 默认 | 备注 |
|---|---|---|---|
| `onboardingCompleted` | Bool | `false` | |
| `containers` | [ContainerConfig] | 空 → 启动时按检测 / 引导生成；检测为空 → `zhipu-coding-plan`(试管) + `openai-chatgpt`(酒瓶) | |
| `sizeTier` | Int | `1`（中） | 复用现有 |
| `hudOnHover` | Bool | `true` | |
| `logoVisible` | Bool | `true` | |
| `hideFromScreenCapture` | Bool | `false` | |
| `windowLevel` | String | `"floating"` | P1 |
| `mouseThrough` | Bool | `false` | P1 |
| `siteByProvider` | [String: String] | `zhipu-coding-plan: "cn"` | D8 |
| `pollByProvider` | [String: Int] | 缺省 120 | |
| `autoReadKeyFromOtherTools` | Bool | `true` | D4 |
| `localSources` | Set<String> | `["claudeCode","codex","piAgent","kimi"]` | |
| `sourceDirs` | [String: String] | 空 = 默认路径 | P1 |
| `launchAtLogin` | Bool | `false` | P1 |
| `panelPositions` | [String: Point] | 空 = 默认布局 | 状态 |

## 附录 C：检测报告字段（`DetectionReport`）

```swift
struct LogSourceStatus {
    enum State { case found, notFound, disabled, unchecked }
    let id: String            // "claudeCode" | "codex" | "piAgent" | "kimi"
    let state: State
    let recentFiles: Int
    let baseURLHost: String?  // 仅 Claude Code：settings.json 的 BASE_URL 域名（不含路径 / token）
    let usageByModelPrefix: [String: Int]   // 48h 内按模型前缀统计的 token
}

struct VendorStatus {
    enum State { case inUseReady, inUseNeedsKey, installedIdle, notFound, disabled, comingSoon }
    let providerID: String        // "zhipu-coding-plan" | "openai-chatgpt" | "kimi-code"
    let state: State
    let recentTokens: Int
    let keySource: String?        // 来源标签，不含 Key
    let containerIDs: [UUID]      // 已有容器
}

struct DetectionReport {
    let logSources: [LogSourceStatus]
    let vendors: [VendorStatus]   // 按目录顺序
    let took: TimeInterval
    var anyLogFound: Bool
}
```

## 附录 D：供应商定义结构（`ProviderDef`）

```swift
struct ProviderDef {
    let id: String                         // "zhipu-coding-plan"
    let vendorName: String                 // "智谱"
    let accountTypeName: String            // "Coding Plan"
    let kind: QuotaKind                    // 本期只有 .windowAPI / .localSnapshot；余额 / 预算型留 P1
    let brandColor: SIMD4<Float>
    let liquidProfile: LiquidProfile
    let logoAsset: String?                 // "glm.png" / "gpt.png" / "kimi.png"
    let modelPatterns: [String]            // ["^glm-"]
    let providerHints: [String]            // pi-agent / Codex 的 provider 名
    let baseURLHints: [String]             // Claude Code BASE_URL 包含
    let sites: [Site]                      // Site(id: "cn", name: "国内站", host: "https://open.bigmodel.cn")
    let defaultSite: String
    let keyRequirement: KeyRequirement     // .none / .apiKey(env:, hints:)
    let keyHelpURL: String
    let quotaSource: QuotaSourceFactory
    let defaultPollInterval: TimeInterval  // 120
    let defaultShape: Int32
}
```

## 附录 E：本次核实的事实（2026-12-30）

| 厂商 · 账户 | 结论 | 接口性质 | 来源 |
|---|---|---|---|
| 智谱 · Coding Plan | `GET {host}/api/monitor/usage/quota/limit`，`authorization: <key>`；`limits[]` 以 `type+unit+number` 识别；`percentage` 为已用百分比；`nextResetTime` 毫秒 | 监控接口，非公开文档（PRD §12 已列风险） | PRD M0 结果；zai-org 仓库 |
| OpenAI · ChatGPT | rollout `token_count.rate_limits`（primary 5h / secondary 周，`used_percent` / `resets_at` / `plan_type`）；或 `codex app-server account/rateLimits/read` | 本地文件 / CLI | PRD M0 结果；`Data.swift` |
| Kimi · Kimi Code | `GET https://api.kimi.com/coding/v1/usages`，`Authorization: Bearer <key>`；响应 `{user.membership.level, usage{limit,used,remaining,resetTime}, limits[]{window{duration,timeUnit}, detail{…}}, authentication.scope}`；数值为**字符串**；另有新结构 `{usages:{limit_5h, limit_7d, limit_month_*}}`；`scope == FEATURE_CODING` 标识订阅 Key；部分实现使用 `User-Agent: KimiCLI/1.6` | 第一方但未写入文档；据第三方核实 Kimi CLI 状态栏使用同一接口 | MoonshotAI/kimi-code #4046；traycerai/traycer #979；brightman-ai/kit `kimi_quota.go`；usagenometer `kimi.rs` |
| Kimi CLI 配置 | `~/.kimi/config.toml`（provider `api_key`）；`~/.kimi-code/credentials/kimi-code.json`（OAuth `access_token`）；`KIMI_API_KEY` 环境变量 | 官方文档 / 第三方核实 | moonshotai.github.io/kimi-cli configuration；traycer #979 |
| OpenAI · API（本期不做） | **没有余额接口**；仅 Admin Key 的 `/v1/organization/costs`（花费） | 官方 Admin API | developers.openai.com Costs；help.openai.com 10478918 |
| DeepSeek · API（本期不做） | `GET https://api.deepseek.com/user/balance` | 官方文档 | api-docs.deepseek.com Get User Balance |
| 智谱 · 按量付费（本期不做） | `GET www.bigmodel.cn/api/biz/account/query-customer-account-report` | 控制台接口 | linux.do/t/1049783；CodexBar #3109 |
| Kimi · 开放平台（本期不做） | `GET api.moonshot.cn/v1/users/me/balance` | 官方文档 | platform.kimi.com/docs/api/balance |
| Anthropic（本期不做） | `GET api.anthropic.com/api/oauth/usage`，需 OAuth accessToken | 未公开 | caleb.software；Claude-Code-Usage-Monitor #202 |
| 本机环境 | `~/.claude/settings.json` BASE_URL → `open.bigmodel.cn`，env 含 `ANTHROPIC_AUTH_TOKEN`；`~/.codex` 48 h 内 6 个 rollout，无 `model_provider` 覆盖；`~/.pi/agent` 48 h 内 19 个会话；无 `~/.kimi` | — | 本机 `ls` / `find`（未读取任何 Key 值） |
