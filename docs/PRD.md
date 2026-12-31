# TokenBottle 需求文档（PRD）

| 项目 | 内容 |
|---|---|
| 产品名 | TokenBottle |
| 文档版本 | v0.2 |
| 日期 | 2026-12-30 |
| 状态 | MVP 范围已确认（见第 13 章决策记录） |
| 平台 | macOS 原生，最低 macOS 26 Tahoe（Liquid Glass 基线）；仅本地构建运行，暂不考虑分发 |
| 一句话 | 把 LLM token 的消耗装进试管与酒瓶，让每一次花销都看得见、有手感。 |

## 阅读指引

- 第 1–3 章：为什么做、给谁做、核心概念
- 第 4–6 章：做什么（功能 / 交互 / 动画视觉）——产品与设计重点
- 第 7–9 章：怎么做（技术建议 / 非功能 / 数据模型）——研发重点
- 第 10–13 章：节奏、验收、风险、决策与待确认

---

## 1. 背景与目标

### 1.1 背景

AI 编码代理（Claude Code、Codex CLI、pi-agent、Cursor 等）已经成为日常开发的一部分，但 token 的消耗是"不可见"的：它藏在终端滚动日志里、埋在 `/cost` 命令里，往往要到额度告急或账单出来才被感知。开发者的常见痛点：

- **没有实感**：一次重构用了 30 万还是 3 万 token？无从判断，直到被限流。
- **没有氛围感**：现有工具（`ccusage` 报表、状态栏文本、终端进度条）是"看完即忘"的报表，无法形成持续、轻量的体感。
- **切换成本**：想知道还剩多少，要切到终端敲命令，打断心流。

### 1.2 问题定义

> 如何让开发者在**不打断工作流**的前提下，对 token 的消耗与剩余保持**持续的、直觉的感知**，并愿意把它长期放在桌面上？

### 1.3 产品定位

TokenBottle 是一款 **macOS 原生桌面常驻小工具**：用试管或酒瓶里的液体直观呈现 token 消耗，液体随使用而减少、随额度重置而回填。它是"桌面上的 token 温度计"，而不是又一份报表。

三个关键词：

- **看得见**：液位 = 剩余，颜色 = 模型，气泡与涡流 = 消耗强度。
- **有手感**：原生高帧率动效、可拖拽、会晃动、有触觉反馈。
- **零打扰**：不抢焦点、不上传数据、默认安静。

### 1.4 目标与成功指标

| 目标 | 指标 | 目标值 |
|---|---|---|
| 持续在线 | 周活用户中悬浮窗 / 小组件处于开启状态的比例 | ≥ 70% |
| 数据可信 | 与 `ccusage` 同口径统计的偏差 | ≤ 0.5% |
| 额度准确 | GLM Coding Plan 液位与官方用量页 | 接口直读，100% 一致 |
| 动效品质 | 交互期间帧率 | Apple Silicon 稳定 60 fps；ProMotion 屏在排放动效时 120 fps |
| 轻量 | 空闲 CPU / 常驻内存 | CPU < 2%，内存 < 80 MB |
| 及时 | 日志落盘 → 液位开始变化 | < 1 s |

### 1.5 非目标（Non-goals）

- 不是 API 网关、计费系统或代理中间件（不做请求转发）。
- 不做 token 优化建议引擎（仅提供阈值提醒）。
- 不做云端同步、多设备、团队看板。
- 不做 Windows / Linux 版本，暂不考虑分发与商店上架。
- 不读取对话正文，只解析 `usage` 元数据。

---

## 2. 用户与场景

### 2.1 目标用户

| 画像 | 特征 | 核心诉求 |
|---|---|---|
| 订阅制重度用户（Claude Pro / Max、GLM Coding Plan） | 每天用编码代理数小时，受 5 小时滚动窗口与周额度约束 | 随时知道"这一窗还剩多少"，避免关键任务中途被限流 |
| API 付费开发者 | 自付 API 费用，多模型切换 | 看到当日 / 当月预算的燃烧速度 |
| 桌面美化爱好者 | 喜欢桌宠、小组件、Liquid Glass | 好看、可定制、动效精致 |

### 2.2 典型场景

1. **编码中的余光感知**：用户在终端跑 Claude Code，屏幕角落悬浮的试管液面缓缓下降、冒出几颗气泡。液面低于 20% 时液体开始泛红，菜单栏图标同步变色——用户不必停下手里的事。
2. **额度重置的仪式感**：GLM Coding Plan 的 5 小时窗口到期（接口返回 `nextResetTime`），酒瓶被"重新斟满"：上方注入水流、液面升起、泡沫溢出，配一次触觉反馈。
3. **多模型并行**：用户同时用 Opus 写架构、GLM 跑日常、Haiku 做格式化。试管架上三支试管各是一种颜色，哪支降得快一目了然。
4. **事后复盘**：点开仪表盘，看到当天各模型消耗、费用估算、上下文压力曲线、GLM 周 / MCP 额度。

---

## 3. 核心概念

### 3.1 术语表

| 术语 | 定义 | 备注 |
|---|---|---|
| 容器（Container） | 承载液体的可视化载体：试管（Tube）或酒瓶（Bottle） | 每个容器绑定一个"模型"或"模型组" |
| 液体（Liquid） | 容器内的可视化液体，颜色 / 质感代表模型 | 液位高度 = 剩余比例 |
| 容量（Capacity） | 容器满刻度对应的 token 数（或金额） | 来源：窗口额度 / 预算 / 上下文窗口 / 自定义 |
| 液位（Level） | 当前剩余量 ÷ 容量，取值 0…1 | 液位越低，剩余越少 |
| 用量事件（UsageEvent） | 一次模型调用产生的 token 计数 | 来自本地日志或外部注入 |
| 额度快照（QuotaSnapshot） | 服务端额度接口返回的"已用百分比 + 下次重置时间" | 接口定锚，日志驱动细节 |
| 来源（Source） | 用量事件 / 额度快照的出处 | Claude Code、Codex CLI、pi-agent、GLM Coding Plan 接口等 |
| 窗口（Window） | 额度的重置周期 | 如 5 小时滚动窗口 / 7 天 / 自然月 |
| 排放（Drain） | 液位下降的动效 | 对应 token 消耗 |
| 回填（Refill） | 液位上升的动效 | 对应额度重置或新周期开始 |

### 3.2 液位的两种语义

| 模式 | 液位含义 | 方向 | 适用 |
|---|---|---|---|
| **预算模式**（默认） | 剩余额度 ÷ 容量 | 使用 → 下降；重置 → 回填 | 订阅额度（Claude、GLM Coding Plan）、月度预算 |
| **上下文模式** | 当前会话已用上下文 ÷ 上下文窗口 | 对话增长 → **上升**；`/compact` 或新会话 → 回落 | 关心"何时触发自动压缩"的用户 |

两种模式可同时存在（例如主试管显示预算、旁边一支细管显示上下文压力），每个容器可单独选择。

### 3.3 容量口径

| 口径 | 说明 | 数据来源 |
|---|---|---|
| **滚动窗口（默认）** | 自首次请求起 5 小时为一个窗口（与 `ccusage blocks` 口径一致） | 有额度接口的来源直接读接口；否则本地日志推算 + 用户校准容量 |
| 周 / 月 | 自然周或自然月累计 | 本地日志 |
| 金额预算 | 按价目表把 token 折算为美元 / 人民币 | 价目表（可编辑） |
| 上下文窗口 | 模型上下文上限（如 200k / 1M） | 日志元数据 + 模型表 |

> 说明：GLM Coding Plan 的 5 小时额度可由官方监控接口直读，无需校准。Claude 订阅的精确限额未公开，采用"用户校准"：用户根据 `/status` 显示的百分比一次性校准容量，之后按比例换算。

### 3.4 液位的混合驱动（接口定锚 + 日志驱动）

```mermaid
sequenceDiagram
    participant Log as 本地日志
    participant Core as 聚合器
    participant API as GLM 额度接口
    participant Liquid as 液体状态机
    Log->>Core: UsageEvent（每次模型调用）
    Core->>Liquid: 液位目标 −ΔL（按容量折算）
    loop 每 2 分钟 / 到达重置时间
        API->>Core: QuotaSnapshot（percentage, nextResetTime）
        Core->>Liquid: 权威液位 L*（偏差大时弹簧校正）
    end
```

- **接口定锚**：每次轮询得到权威液位 L*（剩余百分比）与重置时间。
- **日志驱动**：两次轮询之间，本地 UsageEvent 按容量比例折算成液位增量 ΔL，实时播放排放动效。
- **校正**：轮询后若 |L − L*| 超过阈值，用弹簧把液位拉回 L*，视觉上是一次轻微的回填或下沉，而非跳变。
- **重置**：到达 `nextResetTime` 立即触发回填动效并请求一次快照。
- 无额度接口的容器（Claude 订阅、Codex）：纯日志驱动 + 用户校准容量。

---

## 4. 功能需求

编号 FR-x.y；优先级：**P0** MVP 必须 / **P1** 完整版 / **P2** 后续版本。

### 4.1 容器与液体可视化

#### FR-1.1 试管模式（实验室主题）P0

- 一支或多支硼硅玻璃质感的试管，放在试管架上；圆底、管口外翻、刻度线（25% / 50% / 75% / 100%）。
- 液体：半透明有色液体，有液面弯月面、气泡、管壁高光与折射。
- 刻度旁显示当前剩余百分比（可隐藏）。

#### FR-1.2 酒瓶模式（酒吧主题）P0

- 酒瓶轮廓（波尔多瓶 / 威士忌瓶 / 啤酒瓶 / 清酒瓶），软木塞或瓶盖，瓶身标签写模型名。
- 每种模型对应一种"酒"，酒的类型决定液体的物理参数（见 6.2 质感表）：
  - 威士忌：琥珀色、粘稠，液面下降后有"酒泪"缓慢滑落。
  - 啤酒：大量气泡、顶部有泡沫层，回填时泡沫溢出。
  - 红酒：深红、微粘、有挂杯。
  - 试剂 / 清酒：清亮、细小气泡、安静。

#### FR-1.3 颜色与模型映射 P0

- 每个"模型"（按模型名正则匹配，如 `claude-opus-4*`、`glm-*`）绑定一种颜色与一种酒类 / 试剂类型，用户可改。
- 未匹配的模型统一归为"其他"，使用中性色。
- 内置默认色板见附录 A。
- 颜色切换不做淡入淡出，而是"染料扩散"：两种颜色在液体中混合数秒。

#### FR-1.4 多模型布局 P1

| 布局 | 描述 | 适用 |
|---|---|---|
| 单管分层 | 一支试管内多种颜色液体按用量占比分层（下重上轻），层间有界面波动 | 一眼看出"用量结构" |
| 试管架 / 酒架 | N 支容器并排，各自独立液位 | 多模型并行 |
| 调酒杯 | 一个杯子里多种酒的混合比例 = 当期用量占比，回填时像调酒一样倒入 | 仪表盘用，视觉冲击 |
| 自由摆放 | 悬浮窗中可拖拽摆放多个容器，自动吸附对齐 | P2 |

### 4.2 桌面常驻形态

#### FR-2.1 悬浮窗（主形态）P0

- 常驻桌面的小窗口（默认约 120 × 320 pt，可缩放 0.75×–2×），**不抢焦点**：点击不激活 app、不打断终端输入。
- 层级可选：始终置顶 / 普通层级（可被其他窗口盖住）/ 贴桌面（位于桌面图标之下，P2）。
- 可拖拽，按屏幕记忆位置；拖到屏幕边缘自动吸附。
- 跨 Space 保持可见；可选在全屏应用之上显示（默认关）。
- **鼠标穿透**模式（P1）：开启后窗口不响应鼠标，按住 ⌥ 时临时恢复可交互。
- 屏幕共享 / 录屏时自动隐藏或从采集画面中排除，避免演示时穿帮。
- 可隐藏 UI 只留容器；鼠标悬停时显示精确数值。
- **这是全部高帧率动效的载体**——WidgetKit 小组件无法做持续动画，见 FR-2.3。

#### FR-2.2 菜单栏图标 P0

- 使用 `MenuBarExtra`：一枚小试管 / 小酒瓶图标，液位随剩余变化（无持续动画，仅在变化时重绘）。
- 低液位时图标染色（橙 / 红）。
- 点击弹出面板（`.menuBarExtraStyle(.window)`）：迷你容器 + 各模型剩余 + 距下次重置倒计时 + 快捷开关。

#### FR-2.3 桌面小组件（WidgetKit）P1

- 尺寸：小（单容器）、中（三支试管）、大（试管架 / 酒架 + 今日统计）。
- 内容为**时间线条目快照**：app 在用量变化时调用 `WidgetCenter.reloadTimelines` 刷新；倒计时用 `Text(timerInterval:)`，由系统自动走字，不消耗刷新预算。
- 条目切换时的过渡动画由 WidgetKit 承担（支持在条目间做 SwiftUI 动画，**单次最长 2 秒**）：液位用 `@Animatable` 自定义 `Shape` 插值，数字用 `.contentTransition(.numericText())`。技术验证阶段需确认自定义 Shape 液位插值的实际效果，否则退回 `Gauge`。
- 交互按钮（`AppIntent`）：刷新、切换显示的模型、静音提醒。
- 需实现 `containerBackground` 以在桌面与通知中心正确显示。

#### FR-2.4 仪表盘窗口（Dashboard）P1

- 从菜单栏"打开仪表盘"或双击悬浮窗打开，普通窗口层级。
- 内容：试管架 / 酒架全景、Swift Charts 日 / 周 / 月用量与费用、按模型 / 项目 / 会话拆分、最近事件流、GLM 周 / MCP 额度、时间回放（见 5.3）。
- 窗口材质：Liquid Glass（`glassEffect` / `GlassEffectContainer`）。

### 4.3 消耗与动效（核心体验）

#### FR-3.1 事件到液位的映射 P0

- 用量事件按容器聚合，500 ms 内的事件合并为一次液位变化，避免抖动。
- 液位目标 = 1 − 已用量 ÷ 容量；液位用弹簧动画逼近目标（参数见 6.3）。有额度接口的容器按 3.4 混合驱动。
- 变化幅度决定动效强度：

| 幅度 | 动效 |
|---|---|
| 小（< 1%） | 液面轻微下沉 + 2–3 颗气泡 |
| 中（1–5%） | 下沉 + 液面晃动 + 气泡群 + 轻微涡流 |
| 大（> 5%） | 明显涡流、"咕嘟"式大气泡、管壁残留液滴滑落、一次触觉反馈（可选） |

- 质感细节（P2）：缓存读取占比高时液面泛起细密涟漪；输出 token 占比高的会话气泡更大。

#### FR-3.2 液体状态机 P0

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle: 空闲（微波、缓慢气泡）
    Draining: 排放（下沉、涡流、气泡）
    Refilling: 回填（注入、溅起、泡沫）
    Warning: 预警（底部泛红、脉动）
    Empty: 耗尽（干涸痕迹、轻颤）
    Idle --> Draining: 用量事件
    Draining --> Draining: 新事件叠加
    Draining --> Idle: 800 ms 无新事件
    Idle --> Refilling: 窗口重置 / 新周期 / 手动
    Draining --> Refilling: 窗口重置
    Refilling --> Idle: 注入完成且液位 ≥ 20%
    Refilling --> Warning: 注入完成但液位 < 20%
    Idle --> Warning: 液位 < 20%
    Warning --> Draining: 用量事件
    Warning --> Empty: 液位 = 0
    Empty --> Refilling: 窗口重置
    Warning --> Refilling: 窗口重置
```

#### FR-3.3 动效清单

| 动效 | 触发 | 描述 | 优先级 |
|---|---|---|---|
| 微波（idle wave） | 常驻 | 多个正弦波叠加的液面缓慢起伏；气泡随机上浮 | P0 |
| 晃动（slosh） | 拖拽悬浮窗 | 根据拖拽加速度让液面倾斜并阻尼振荡 | P0 |
| 排放（drain） | 用量事件 | 液位下降、涡流、气泡 | P0 |
| 回填（refill） | 重置（`nextResetTime`） | 上方注入水流、溅起、泡沫 | P1 |
| 酒泪 / 挂壁（legs） | 液位下降后 | 管壁残留液滴缓慢下滑 | P1 |
| 染料扩散 | 切换模型颜色 | 两色液体混合 | P1 |
| 预警发热 | 液位 < 20% | 底部泛红光、轻微脉动 | P0 |
| 耗尽干涸 | 液位 = 0 | 底部残留痕迹、容器轻颤 | P1 |
| 折射 / 焦散 | 常驻 | 液体对背景的折射与光斑 | P2 |
| 摇一摇 | 用户抖动悬浮窗 | 彩蛋：液体剧烈晃动并混合 | P2 |
| 倒计时 | 预警 / 耗尽 | 容器旁显示距下次重置的时间 | P0 |

#### FR-3.4 触觉与声音 P2

- 触觉：MacBook 触控板在液位跨过阈值、回填完成时轻震（`sensoryFeedback`），可关。
- 声音：可选的倒水 / 滴答音效，默认关闭。

### 4.4 数据来源

数据来源分两类：**用量来源**（本地日志 → UsageEvent，驱动逐次排放动效）与**额度来源**（服务端接口 → QuotaSnapshot，提供权威液位与重置时间）。MVP 三者：Claude Code、Codex、GLM Coding Plan（额度接口 + `glm-*` 本地用量，含 pi-agent 适配器）。

#### FR-4.1 用量来源适配器 P0

所有来源以"适配器"接入，统一输出 `UsageEvent`。

| 优先级 | 来源 | 默认路径（可用环境变量覆盖） | 解析要点 |
|---|---|---|---|
| P0 | Claude Code | `~/.claude/projects/<编码路径>/<会话>.jsonl`（含 `subagents/*.jsonl`） | 只读 assistant 行的 `message.usage`：`input_tokens` / `output_tokens` / `cache_creation_input_tokens` / `cache_read_input_tokens`；同一 `requestId` 的多行共享同一份 usage，**必须按 requestId 去重**；模型名取 `message.model`；可选用日志自带的 `costUSD`。经 `ANTHROPIC_BASE_URL` 接入 Z.ai 时 `model` 为 `glm-*`，按模型路由归入 GLM 容器 |
| P0 | Codex CLI | `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` | `event_msg.token_count` 中的 `last_token_usage`（增量）或 `total_token_usage`（累计，需差分）；模型取 `turn_context`；日志无费用字段，需按价目表估算；配置 zai provider 时同理路由到 GLM；格式仍在演进（ccusage 标注为实验性） |
| P0 | pi-agent | `~/.pi/agent/sessions/<编码路径>/<ISO 时间>_<uuid>.jsonl` | `type == "message"` 且 `message.role == "assistant"` 的条目含 `provider`（如 `zai-coding-cn`）、`model`（如 `glm-5.4`）、`usage { input, output, cacheRead, cacheWrite, reasoning, totalTokens, cost }`、`responseId`；按 `responseId` 去重；`model_change` 条目用于追溯会话内切换模型（已对本地样本验证） |
| P1 | Gemini CLI | `~/.gemini/tmp` | 对齐 ccusage 的 gemini 适配 |
| P1 | OpenCode | `~/.local/share/opencode` | 同上 |
| P2 | ZCode / Copilot CLI / Qwen / Kimi / Goose / Cline / Amp / Droid 等 | 见附录 B | 按需 |
| P2 | Cursor / Antigravity 等 GUI | SQLite `state.vscdb` 或各自目录 | 格式不稳定，需调研 |

- 监听方式：`FSEvents` 递归监听目录 + `DispatchSource` 监听当前活跃文件；只读取新增部分（记录 offset）；首启做一次全量回填。
- 大文件：单个会话 jsonl 可达数十 MB，解析在后台线程流式进行，逐行 `JSONDecoder`。
- 兼容：日志格式变化时，适配器降级为"忽略该行"并记录诊断，不得崩溃。
- 模型路由：各适配器只输出原始模型名，由统一的"模型路由表"（附录 A）决定归属容器，GLM 用量无论来自 Claude Code、Codex 还是 pi-agent 都汇入同一容器。

#### FR-4.2 额度来源：GLM Coding Plan P0

- 接口：`GET {host}/api/monitor/usage/quota/limit`，请求头 `authorization: <Coding Plan API Key>`。国内站 host `https://open.bigmodel.cn`（或 `https://bigmodel.cn`），海外站 `https://api.z.ai`；两站路径与返回结构一致。默认国内站，可在设置中切换。
- 来源依据：zai-org 官方仓库（ZCode、zai-coding-plugins）的接入文档。属于监控接口而非正式对外 API，需容错，见第 12 章风险。
- 响应 `data.limits[]`，以 `type + unit + number` 识别额度项，只渲染接口实际返回的项，不按数组位置推断：

| 额度 | 识别 | 用途 |
|---|---|---|
| 5 小时 prompt 额度 | `TOKENS_LIMIT`，`unit 3`，`number 5` | **GLM 容器的权威液位**（默认） |
| 周 prompt 额度 | `TOKENS_LIMIT`，`unit 6`，`number 1`（可能不存在） | 仪表盘；可选第二个容器 |
| MCP 工具月度额度 | `TIME_LIMIT`，`unit 5`，`number 1` | 仪表盘小仪表 |

- 字段：`percentage` = 已用百分比（剩余 = 100 − `percentage`）；`nextResetTime` = 下次重置时间（Unix 毫秒，可能缺失则隐藏倒计时）；工具额度用 `remaining` / `usage`；若返回 `usage` / `currentValue`（总额 / 已用量），用作本地折算的容量。
- 轮询策略：容器启用时默认每 2 分钟（可设 1–5 分钟）轮询；app 收到本地 `glm-*` 用量事件后 30 s 内追加一次请求（限频）；失败指数退避并保留上次快照；支持手动刷新。
- 与本地日志的配合：见 3.4 混合驱动。
- 可选扩展接口（P2）：`/api/monitor/usage/model-usage`、`/api/monitor/usage/tool-usage`、`credit-usage/activity`，用于仪表盘按模型统计与活动热力图。
- Key 安全：由用户在设置中粘贴，仅存 Keychain；是否允许从 pi-agent / Claude Code 配置自动读取见第 13 章待确认；日志与诊断输出脱敏；仅向配置的 Z.ai / BigModel 域名发送。

#### FR-4.3 低延迟触发器（Claude Code Hooks）P1

- 可选：引导用户在 `~/.claude/settings.json` 添加 `Stop` / `PostToolUse` hook，调用 `tokenbottle://ping` 唤醒 app 立即解析 transcript 尾部，把延迟压缩到百毫秒级。
- App 提供"一键配置 hooks"与"一键移除"。

#### FR-4.4 开放接口 P1

- URL scheme：`tokenbottle://consume?model=…&input=…&output=…&source=…`，`tokenbottle://refill?container=…`。
- 本地 Unix domain socket / stdin JSON-lines，供脚本集成。
- 用途：自建代理、编辑器插件、CI 统计回传。

#### FR-4.5 手动校准与导入 P1

- 手动增减液位（"倒掉一点" / "加一点"），用于校准无额度接口的容器。
- 导入 ccusage 的 JSON 输出做历史回填。

### 4.5 统计与提醒

#### FR-5.1 统计 P1

- 今日 / 本窗口 / 本周 / 本月：总 token、输入 / 输出 / 缓存创建 / 缓存读取拆分、费用估算、按模型 / 项目拆分。
- 上下文压力：当前会话上下文 token 与上限的比值曲线。
- GLM Coding Plan：5 小时 / 周 / MCP 工具月度余量与重置时间。
- 导出 CSV / JSON。

#### FR-5.2 提醒 P0

| 事件 | 默认行为 | 可配置 |
|---|---|---|
| 液位 < 20% | 菜单栏图标变橙，容器底部泛红 | 阈值 |
| 液位 < 5% | 系统通知一次 | 关闭 |
| 耗尽 | 系统通知 + 容器干涸动效 | 关闭 |
| 回填完成 | 触觉反馈（无通知） | 关闭 |
| 上下文压力 > 80% | 通知："即将触发自动压缩" | 关闭 |
| 额度接口连续失败 | 保留上次快照，HUD 标注"数据可能过期" | 关闭 |

### 4.6 设置

| 分组 | 项 |
|---|---|
| 外观 | 主题（实验室 / 酒吧）、容器类型、酒类、颜色、刻度显示、背景（透明 / Liquid Glass）、缩放 |
| 容器 | 容器列表：绑定模型、容量口径（默认 5 小时滚动窗口）、容量值、窗口起点、模式（预算 / 上下文）、是否接入额度接口 |
| 数据源 | 各来源开关、目录覆盖、GLM Coding Plan（Key、站点、轮询间隔）、hooks 一键配置、价目表编辑 |
| 悬浮窗 | 层级模式、鼠标穿透、全屏时显示、录屏时隐藏、跨 Space、位置重置 |
| 小组件 | 显示哪些容器、刷新策略 |
| 提醒 | 阈值、通知、触觉、声音 |
| 通用 | 开机启动、语言（zh-Hans / en）、数据导入导出、重置 |

> M1 落地范围、**多厂商快速配置**（单一 MVP：智谱 Coding Plan / OpenAI ChatGPT / Kimi Code 三家 5 小时窗口账户）、首次启动引导、设置窗口、配置模型与 Key 解析链见 `docs/SPEC-settings-onboarding.md`（v0.4 待评审，含 D3 / D4 / D9 / D10 等待确认决策）。

---

## 5. 交互规范

### 5.1 悬浮窗

| 操作 | 行为 |
|---|---|
| 单击 | 弹出信息浮层（精确数值、倒计时、按模型拆分） |
| 双击 | 打开仪表盘 |
| 右键 | 上下文菜单：切换容器 / 层级模式 / 鼠标穿透 / 隐藏 / 设置 |
| 拖拽 | 移动；距屏幕边缘 16 pt 内吸附；拖拽速度驱动液体晃动 |
| 滚轮 | 时间回放：查看"某一时刻的液位"（见 5.3），松手 2 s 后回到实时 |
| ⌥ + 拖拽 | 穿透模式下临时恢复可交互 |
| 悬停 | 显示数值与提示 |
| 抖动 | 彩蛋：液体剧烈晃动 |

### 5.2 全局快捷键（默认值，可改）

| 快捷键 | 功能 |
|---|---|
| ⌃⌥B | 显示 / 隐藏悬浮窗 |
| ⌃⌥D | 打开仪表盘 |
| ⌃⌥R | 立即刷新数据源与额度接口 |
| ⌃⌥1…5 | 切换显示第 N 个容器 |

### 5.3 时间回放

- 悬浮窗滚轮或仪表盘时间轴，可查看过去 24 小时任意时刻的液位；回放时容器上方显示时间戳，液体颜色略偏灰以示区分。

---

## 6. 动画与视觉规范（体验核心）

### 6.1 渲染分层

```mermaid
flowchart LR
    A["背景 / 桌面"] --> B["玻璃外壳层<br/>Liquid Glass · 高光 · 折射 · 边缘光"]
    B --> C["液体层<br/>Metal 着色器：波形 · 气泡 · 涡流 · 颜色混合"]
    C --> D["前景层<br/>刻度 · 标签 · 液滴 · 泡沫"]
    D --> E["HUD<br/>百分比 · 倒计时"]
```

- **玻璃外壳**：SwiftUI 矢量绘制（`Path` + 线性 / 径向渐变 + 白色高光条），叠加 `glassEffect` 让瓶身真正透出后方桌面（需验证与 Metal 层的叠加顺序）。
- **液体**：**Metal 着色器**（SwiftUI `colorEffect` / `layerEffect` / `distortionEffect`；`ShaderLibrary` 自动绑定），逐像素绘制：多层正弦波叠加的液面、基于噪声的气泡场、与粘度相关的流动、两色染料扩散。
- **前景**：SwiftUI `Canvas` + `TimelineView(.animation)` 绘制刻度、液滴、泡沫粒子；需要更复杂的粒子时用 SpriteKit `SKEmitterNode`。
- **HUD**：SwiftUI 文本，数字用 `.contentTransition(.numericText())`。

### 6.2 酒类 / 试剂质感表（默认参数，可调）

| 类型 | 建议绑定 | 默认颜色 | 粘度 | 气泡密度 | 泡沫层 | 特色 |
|---|---|---|---|---|---|---|
| 试剂 A（清亮） | 轻量模型（Haiku / mini 类） | 琥珀黄 `#E8C547` | 低 | 低 | 无 | 液面干净、细小气泡 |
| 试剂 B（浓稠） | 旗舰模型（Opus 类） | 深靛紫 `#5B4B8A` | 中 | 中 | 无 | 缓慢的大气泡 |
| 威士忌 | 推理模型（o 系列 / GPT-5） | 琥珀 `#C7802A` | 高 | 极低 | 无 | 酒泪 |
| 红酒 | 通用大模型（Sonnet / Gemini） | 酒红 `#7B1E3A` | 中 | 无 | 无 | 挂杯 |
| 啤酒 | 高吞吐订阅模型（GLM Coding Plan） | 青蓝 `#1E9BD7` | 低 | 高 | 有 | 回填时泡沫溢出 |
| 清酒 | 其他 / 自定义 | 清透微青 `#CFE8E4` | 低 | 极低 | 无 | 安静 |

### 6.3 关键动画参数（起点值，在 POC 中调优）

| 动画 | 模型 | 参数 |
|---|---|---|
| 液位变化 | 弹簧 | `response` 0.5–0.8 s，`dampingFraction` 0.75–0.85；大幅排放用 `response` 1.0 s |
| 液面微波 | 3 层正弦叠加 | 振幅 1–3 pt，波长 60–160 pt，速度 0.3–0.8 Hz；液位越低越平缓 |
| 晃动 | 阻尼摆（表面倾角 θ） | 角频率 ω ≈ 6 rad/s，阻尼比 ζ ≈ 0.08；激励来自窗口加速度 |
| 气泡 | 泊松过程 + 上浮 | 速率与排放强度成正比；半径 1–4 pt；上浮速度随半径增大 |
| 染料扩散 | 双色噪声混合 | 2–4 s 完成，FBM 噪声做边界 |
| 帧率 | 分级 | 空闲 30 fps；交互 / 排放 60 fps；ProMotion 屏排放时 120 fps；窗口被遮挡或隐藏时 0 fps（`TimelineView(.animation(minimumInterval:))` / `MTKView.preferredFramesPerSecond`） |
| 减弱动态效果 | 系统辅助功能开启时 | 关闭微波与气泡，液位用 0.3 s 线性过渡，颜色直接切换 |

### 6.4 性能预算

- 着色器每帧成本：单容器 ≤ 0.3 ms（Apple Silicon GPU），三容器 ≤ 0.8 ms。
- 空闲 CPU < 2%（含日志监听）；首启全量解析时允许短暂 20%，但需限流。
- 内存：常驻 < 80 MB；仪表盘打开时 < 150 MB。

---

## 7. 技术方案建议

### 7.1 技术栈（全部原生）

| 层 | 选型 | 说明 |
|---|---|---|
| 语言 / UI | Swift 6 + SwiftUI | 最低 macOS 26 Tahoe；状态用 `@Observable`，事件流用 Swift Concurrency（`AsyncStream`），可动画视图用 `@Animatable` 宏 |
| 悬浮窗 | AppKit `NSPanel`（`.nonactivatingPanel`）+ SwiftUI `NSHostingView` | 不抢焦点；`collectionBehavior` 控制 Space / 全屏；`sharingType = .none` 排除录屏采集 |
| 液体渲染 | Metal 着色器 + SwiftUI `colorEffect` / `layerEffect` / `distortionEffect` | 连续帧动画；`TimelineView(.animation)` 提供时间 |
| 玻璃 | `glassEffect(_:in:)` / `GlassEffectContainer` | 瓶身、面板、按钮统一 Liquid Glass |
| 粒子 | SpriteKit（`SKEmitterNode`）或 `Canvas` | 气泡 / 泡沫 / 液滴 |
| 菜单栏 | SwiftUI `MenuBarExtra` | 无 Dock 图标的常驻入口 |
| 小组件 | WidgetKit + SwiftUI + App Intents | 时间线快照；条目间动画 ≤ 2 s；`@Animatable` 自定义 Shape |
| 图表 | Swift Charts | 仪表盘 |
| 持久化 | SwiftData（或 SQLite / GRDB） | 用量事件、额度快照、容器配置 |
| 文件监听 | `FSEvents` + `DispatchSource` | 增量读取 jsonl |
| 网络 | `URLSession` + `AsyncSequence` | 仅用于 GLM Coding Plan 额度接口 |
| 构建 / 运行 | M0：Command Line Tools + `swiftc` + Metal **运行时编译**（已在本机验证，零下载）；M1 起：Xcode 27+（WidgetKit 扩展、`ShaderLibrary` 编译期着色器、Previews 调参） | 不考虑分发；本地 ad-hoc 签名；直接读取 `~/.claude` 等目录，无沙盒限制 |

> 为什么不用 SpriteKit / RealityKit 全包：2D Metal 着色器在"液体表面 + 折射 + 颜色混合"上可控性最强、体积最小、能耗最低；3D 方案（RealityKit 液体模拟）留作 P2 实验项。

### 7.2 架构与数据流

```mermaid
flowchart LR
    subgraph sources["来源"]
        L1["Claude Code jsonl"]
        L2["Codex jsonl"]
        L3["pi-agent jsonl"]
        L4["其他适配器"]
        Q["GLM Coding Plan 额度接口"]
        U["URL scheme / Socket"]
    end
    subgraph core["TokenBottle 主进程"]
        W["文件监听器"] --> P["解析器 / 去重"]
        P --> S[("SwiftData 存储")]
        Q --> QP["额度轮询器<br/>2 min · 事件触发 · 退避"]
        QP --> S
        S --> AG["聚合器<br/>模型路由 · 窗口 · 容量"]
        AG --> LS["液体状态机<br/>接口定锚 + 日志驱动"]
        LS --> AN["动画器<br/>弹簧 · 晃动 · 气泡"]
        AN --> FW["悬浮窗渲染（Metal）"]
        AN --> MB["菜单栏图标"]
        LS --> TL["时间线提供器"]
        S --> DB["仪表盘（Swift Charts）"]
    end
    L1 --> W
    L2 --> W
    L3 --> W
    L4 --> W
    U --> P
    TL -- "App Group 快照" --> WG["WidgetKit 小组件"]
```

- 主进程为 `LSUIElement` 应用（无 Dock 图标，可在设置中切换）。
- 小组件通过 **App Group** 读取一份轻量快照（各容器当前液位 + 重置时间 + 最近事件），不直接读大日志。
- 模块边界：`Sources`（适配器 + 额度轮询）/ `Core`（模型路由、聚合、状态机）/ `Rendering`（着色器与动画）/ `UI`（悬浮窗、菜单栏、小组件、仪表盘）/ `App`。

### 7.3 需要先做技术验证（POC）的点

| 验证项 | 目标 | 风险 |
|---|---|---|
| 试管与酒瓶两版 Metal 液体在 `NSHostingView` 内、透明 `NSPanel` 上的性能与合成 | 各 1 容器 60 fps，三容器 CPU < 2% | 透明窗口上 Metal 层的合成代价 |
| 拖拽加速度 → 晃动的手感 | 跟手、不振荡 | 事件频率与阻尼参数 |
| `glassEffect` 与自定义瓶形 / 试管 Shape 叠加 | 瓶身真实折射，不遮挡液体层 | 与 Metal 层的渲染顺序 |
| WidgetKit `@Animatable` Shape 液位插值 | 条目切换有液位过渡 | 若不支持则退回 `Gauge` |
| GLM 额度接口字段解析与轮询频率 | 2 分钟轮询不被限流；字段与文档一致 | 非正式监控接口，可能变更 |
| 日志格式稳定性（含 pi-agent） | 适配器容错 | 第三方 CLI 随版本改格式 |

---

## 8. 非功能需求

| 类别 | 需求 |
|---|---|
| 性能 | 冷启动到首帧 < 1 s；日志落盘到液位变化 < 1 s；见 6.4 |
| 能耗 | 空闲 30 fps；窗口不可见时停止渲染；日志监听事件驱动，额度轮询按配置间隔 |
| 兼容 | macOS 26+；Apple Silicon 优先，Intel 尽力支持 |
| 隐私 | 默认完全本地；仅在启用 GLM Coding Plan 额度源时向 `open.bigmodel.cn` / `api.z.ai` 发起请求，不携带任何本地数据；不上传、不读取对话正文 |
| 安全 | 智谱 Coding Plan Key **由用户手动填写**（引导 / 设置）或通过环境变量提供，不从 Claude Code / Codex 等其他工具的配置读取；Kimi Code Key 可从 Kimi CLI 自家配置读取，界面显式告知来源并可在设置中关闭（SPEC D4）；Key 存本机 `~/.config/tokenbottle/…`（0600），有稳定签名后迁 Keychain（SPEC D3）；日志与界面脱敏；URL scheme 仅本机可用，带随机 token 防误触 |
| 稳健 | 单个来源解析失败不影响其他来源；额度接口失败保留上次快照；配置损坏时自动回退默认值 |
| 可访问性 | VoiceOver 描述（"GLM 剩余 63%，约 3 小时 20 分后重置"）；尊重"减弱动态效果"；不仅靠颜色区分模型（配标签 / SF Symbol） |
| 国际化 | 简体中文、英文；日期与数字本地化 |
| 可构建 | M0：`swiftc -sdk <CLT 26.5 SDK>` 直接编译，Metal 源码运行时编译；M1 起：Xcode 27+ 一键本地运行（M5 / macOS 27 已验证 CLT 路径可用） |

---

## 9. 数据模型（草案）

```swift
enum SourceKind { case claudeCode, codex, piAgent, urlScheme, manual /*, …*/ }
enum QuotaSourceKind { case glmCodingPlan }
enum QuotaWindow { case fiveHour, weekly, toolMonthly }

struct UsageEvent: Identifiable, Hashable {
    let id: UUID                 // 由 source + requestId / 行号派生，保证幂等
    let timestamp: Date
    let source: SourceKind
    let model: String            // 原始模型名，经模型路由表映射到容器
    let inputTokens: Int
    let outputTokens: Int
    let cacheCreationTokens: Int
    let cacheReadTokens: Int
    let estimatedCostUSD: Double?
    let sessionID: String?
    let projectPath: String?
}

struct QuotaSnapshot: Identifiable, Codable {
    let id: UUID
    let source: QuotaSourceKind
    let window: QuotaWindow
    let usedPercent: Double      // 接口 percentage；剩余 = 100 − usedPercent
    let totalTokens: Int?        // usage（若返回），用作本地折算容量
    let usedTokens: Int?         // currentValue
    let nextResetAt: Date?       // nextResetTime（毫秒 → Date）
    let fetchedAt: Date
}

struct ContainerConfig: Identifiable, Codable {
    var id: UUID
    var kind: ContainerKind     // tube, bottle
    var mode: LevelMode         // budget, context
    var modelPattern: String    // 正则；"*" 表示全部
    var liquidProfileID: String // 颜色 + 酒类参数
    var capacity: CapacityRule  // rolling5h（默认）, weekly, monthly, dollarBudget, contextWindow
    var customCapacityTokens: Int?
    var windowAnchor: Date?     // 滚动窗口起点
    var quotaSourceID: String?  // 非空时液位由额度接口定锚
}

struct LiquidState {
    var level: Double            // 0…1
    var targetLevel: Double
    var anchorLevel: Double?     // 最近一次额度快照的权威液位
    var phase: LiquidPhase       // idle, draining, refilling, warning, empty
    var tiltAngle: Double        // 晃动倾角
    var bubbleIntensity: Double  // 0…1
    var colorMix: [ColorStop]    // 支持染料扩散
    var lastEventAt: Date?
    var nextResetAt: Date?
}
```

---

## 10. 里程碑与范围

| 里程碑 | 周期 | 范围 | 退出标准 |
|---|---|---|---|
| M0 技术验证 | 1–2 周 | **试管、酒瓶两版** Metal 液体 + 悬浮窗 + 模拟用量；GLM 额度接口联调；验证 7.3 各项 | 两版并排按评估表打分定主视觉；60 fps、手感、能耗达标；额度字段解析通过 |
| M1 MVP | 3–4 周 | 主视觉容器（FR-1.1 / 1.2 / 1.3）、悬浮窗与菜单栏（FR-2.1 / 2.2）、排放与状态机（FR-3.1 / 3.2）、Claude Code + Codex + pi-agent 适配器、GLM Coding Plan 额度源与混合驱动（FR-4.1 / 4.2）、提醒（FR-5.2）、基础设置，默认 5 小时窗口 | 自用一周不崩；与 ccusage 偏差 ≤ 0.5%；GLM 液位与官方一致 |
| M2 完整版 | +4 周 | 回填 / 酒泪 / 染料动效、WidgetKit 小组件、仪表盘与图表（含 GLM 周 / MCP 额度）、hooks 触发、URL scheme、时间回放、中英文 | 全部 P1 功能可用；自用两周不崩 |
| M3 扩展 | +6 周 | 多模型布局（分层 / 酒架 / 调酒）、更多来源适配器、主题（液体皮肤）、GLM 扩展接口 | — |
| M4 实验 | 持续 | 本地代理来源、RealityKit 3D 酒瓶 | — |

### M0 主视觉评估表

| 维度 | 说明 | 权重 |
|---|---|---|
| 动效表现 | 排放 / 晃动 / 回填的表现力与"液体感" | 30% |
| 视觉辨识度 | 一眼看出液位高低与模型 | 25% |
| 多模型布局扩展 | 试管架 / 酒架的并排与分层效果 | 15% |
| 性能 | 同参数下的着色器耗时与能耗 | 15% |
| 实现复杂度 | 达到 M2 完整动效的工作量 | 15% |

### M0 POC 结果（2026-12-30，`app/`）

已用 Command Line Tools + `swiftc` + 运行时编译 Metal 跑通两版悬浮窗（无需 Xcode），详见 `app/README.md`。

| 7.3 验证项 | 结果 |
|---|---|
| Metal 液体在透明 `NSPanel` 上的性能与合成 | 通过。离屏稳态 GPU：试管 p50 0.087 ms、酒瓶 0.099 ms（预算 ≤ 0.3 ms）；透明合成正常 |
| 拖拽加速度 → 晃动手感 | 已实现（低阻尼单摆 + 加速度激励，`[` `]` 实时调增益），待人工评估 |
| `glassEffect` 与瓶形叠加 | 未验证（需 SwiftUI / Xcode）；POC 用着色器绘制双层轮廓 + 软阴影，深浅背景均可读 |
| WidgetKit `@Animatable` Shape 插值 | 未验证（M2） |
| GLM 额度接口字段与轮询 | 通过（M1，2026-12-30）。实测 `limits[]`：5h `TOKENS_LIMIT/3/5`、周 `TOKENS_LIMIT/6/1`、MCP 月 `TIME_LIMIT/5/1`；`percentage` 为已用百分比，`nextResetTime` 毫秒；**不返回容量 token 数**，本地排放按估计容量折算、接口定锚校正 |
| 日志格式稳定性 | 部分通过。Claude Code `requestId` 去重、pi-agent `responseId` 去重、Codex `total_token_usage` 差分均已在真实日志上验证；另发现 Codex rollout 的 `token_count.rate_limits` 自带 5h / 周额度快照（`used_percent` / `resets_at` / `plan_type`），可零联网作为 Codex 额度来源 |

实测屏上帧率（Apple M5，60 Hz）：空闲 30 fps、活跃 50–60 fps，CPU 每帧 < 0.3 ms。本机 CLT 的 SDK 目录混有 27.0 残留，构建需显式 `-sdk …/MacOSX26.5.sdk`（已写入 `app/build.sh`）。

---

## 11. 验收标准（节选）

1. 在终端连续使用 Claude Code 10 分钟，悬浮窗液位在每次模型响应后 ≤ 1 s 内开始下降；无可见卡顿。
2. 同一日 `ccusage daily` 与 TokenBottle 的总 token 偏差 ≤ 0.5%，缓存读取计数一致。
3. 通过 pi-agent 使用 GLM 时，排放动效 ≤ 1 s 内触发；GLM 容器液位与官方用量页的 5 小时百分比一致。
4. 到达 `nextResetTime` 后，液位在 2 s 内完成回填动效，并自动请求一次额度快照。
5. 额度接口超时或返回异常结构时，app 不崩溃，保留上次快照并显示"数据可能过期"。
6. 悬浮窗打开时焦点始终在终端；点击悬浮窗不切换前台 app。
7. 拖拽悬浮窗到屏幕边缘自动吸附；重启 app 后位置一致。
8. 开启"减弱动态效果"后无持续动画，液位仍有过渡。
9. 空闲 10 分钟，活动监视器显示 CPU < 2%，内存 < 80 MB。
10. 删除 `~/.claude/projects` 下任一文件或写入非法 JSON，app 不崩溃且诊断日志有记录。

---

## 12. 风险与依赖

| 风险 | 影响 | 缓解 |
|---|---|---|
| 第三方 CLI 日志格式变化 | 数据中断 | 适配器隔离 + 脱敏样本库单测 + 诊断面板；hooks 作为备用触发 |
| GLM 额度接口为监控接口，非正式对外 API | 字段变更或限流 | 适配器隔离；按 `type + unit + number` 识别而非位置；失败退回本地日志推算并标注 |
| Claude 订阅额度不公开 | 容量只能校准 | 引导式校准；明确标注"估算" |
| 持续动画的能耗 | 用户关闭 | 严格帧率策略；遮挡即停；提供"静态模式" |
| WidgetKit 刷新预算 | 小组件滞后 | 事件驱动 reload + 倒计时文本；明确"快照"定位 |
| Metal 着色器维护成本 | 迭代慢 | 着色器参数全部由 `LiquidProfile` 驱动，设计侧可直接调参 |
| 相似产品 | 差异化 | 强调"原生动效 + 试管 / 酒瓶世界观 + 零打扰" |

依赖：各 CLI 的脱敏样本日志、一枚 GLM Coding Plan Key 用于额度接口联调。Xcode 27.3（`.xip` 约 2.1 GB 下载，解压后约 9–11 GB；首次启动只勾 macOS 平台）**M1 前安装即可**——M0 用 CLT 完成；注意本机 CLT 的 SDK 目录混有残留的 `MacOSX27.0.sdk`，默认解析会报编译器 / SDK 版本错配，需显式 `-sdk …/MacOSX26.5.sdk`（或装好 Xcode 后 `xcode-select` 切换）。

---

## 13. 决策记录与待确认

### 13.1 已确认（2026-12-30）

| # | 决策 | 结论 |
|---|---|---|
| D1 | MVP 来源 | Claude Code、Codex、**GLM Coding Plan**（额度接口 + `glm-*` 本地用量，pi-agent 适配器一并进 MVP） |
| D2 | 默认容量口径 | 5 小时滚动窗口 |
| D3 | 主视觉 | M0 试管、酒瓶两版都做 POC，按评估表定 |
| D4 | 最低系统 | macOS 26 Tahoe |
| D5 | 分发 | 不考虑分发，本地构建运行 |

### 13.2 待确认

1. ~~GLM Coding Plan Key 的来源~~ **已定（SPEC v0.4 D4，2026-12-31 修订）**：智谱 Key 由用户手动填写或环境变量，**不从 Claude Code / Codex 配置读取**；Kimi 可从自家 CLI 配置读取（可关）。
2. ~~站点~~ **已定（SPEC D8）**：默认国内站，引导 / 设置可切海外站。
3. 周额度、MCP 工具月度余量是否也做成独立容器，还是只在仪表盘显示？
4. "上下文模式"是否作为与预算并列的核心卖点？
5. 产品名 / 图标 / 世界观（实验室 vs 酒吧）是否已定？

---

## 附录 A：默认色板与模型路由（建议，可改）

| 模型匹配 | 名称 | 颜色 | 酒类 / 试剂 |
|---|---|---|---|
| `glm-*` | GLM Coding Plan | 青蓝 `#1E9BD7` | 啤酒 |
| `claude-opus*` | Claude Opus | 深靛紫 `#5B4B8A` | 试剂 B |
| `claude-sonnet*` | Claude Sonnet | 珊瑚 `#D97757` | 红酒 |
| `claude-haiku*` | Claude Haiku | 琥珀黄 `#E8C547` | 试剂 A |
| `gpt-5*` / `o*` | OpenAI | 翠绿 `#10A37F` | 威士忌 |
| `gemini*` | Gemini | 蓝 `#4285F4` | 红酒 |
| `deepseek*` | DeepSeek | 深海蓝 `#4D6BFE` | 清酒 |
| `qwen*` | Qwen | 紫 `#615CED` | 试剂 B |
| 其他 | Other | 青灰 `#8A9BA8` | 清酒 |

## 附录 B：ccusage 支持的来源与默认目录（适配器排期参考）

| 变量 | 来源 | 默认目录 |
|---|---|---|
| `CLAUDE_CONFIG_DIR` | Claude Code | `~/.config/claude` 与 `~/.claude` |
| `CODEX_HOME` | Codex | `~/.codex` |
| `PI_AGENT_DIR` | pi-agent | `~/.pi/agent/sessions` |
| `OPENCODE_DATA_DIR` | OpenCode | `~/.local/share/opencode` |
| `AMP_DATA_DIR` | Amp | `~/.local/share/amp` |
| `DROID_SESSIONS_DIR` | Droid | `~/.factory/sessions` |
| `CODEBUFF_DATA_DIR` | Codebuff | `~/.config/manicode` |
| `CLINE_DATA_DIR` | Cline | `~/.cline` 及编辑器 `globalStorage` |
| `HERMES_HOME` | Hermes Agent | `~/.hermes` |
| `OPENCLAW_DIR` | OpenClaw | `~/.openclaw` 等 |
| `KILO_DATA_DIR` | Kilo | `~/.local/share/kilo` |
| `KIMI_DATA_DIR` | Kimi | `~/.kimi`、`~/.kimi-code` |
| `QWEN_DATA_DIR` | Qwen | `~/.qwen` |
| `COPILOT_HOME` | Copilot CLI | `~/.copilot` |
| `GEMINI_DATA_DIR` | Gemini CLI | `~/.gemini/tmp` |
| `GROK_HOME` | Grok Build CLI | `~/.grok` |
| `ZCODE_HOME` | ZCode | `~/.zcode` |
| `DSH_HOME` | DeepSeek Harness | `~/.dsh` |

## 附录 C：参考资料

- Apple · Bring widgets to life（WWDC23）：小组件在时间线条目间做 SwiftUI 动画、单次最长 2 秒、`containerBackground`。
- Apple · Animating data updates in widgets and Live Activities。
- Apple · SwiftUI Shaders：`colorEffect` / `layerEffect` / `distortionEffect`。
- Apple · Liquid Glass：`glassEffect(_:in:)`、`GlassEffectContainer`；`@Animatable` 宏（WWDC25，macOS 26+）。
- zai-org · ZCode / zai-coding-plugins：GLM Coding Plan 额度接口 `/api/monitor/usage/quota/limit` 的鉴权、站点与 `type + unit + number` 字段语义。
- ccusage 文档：来源目录表、Codex 与 pi-agent 实验性支持、`blocks` 口径。
- Claude Code transcript 结构分析：`message.usage` 字段、`requestId` 去重、`subagents` 路径。
