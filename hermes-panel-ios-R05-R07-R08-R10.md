# Hermes Panel iOS 需求文档 — R-05 / R-07 / R-08 / R-10

- 适用基线：1.20（Build 35），含当前工作区未提交的 R-05/R-07 客户端改动
- 文档日期：2026-12-15
- 范围：iOS 客户端（`/opt/data/cache/scratch/hermes-ios`）；网关侧只列接口契约
- 网关状态：R-05 / R-07 服务端代码已完成并通过 `tests/gateway/test_api_server_controls.py`（4 passed），**需重启网关后生效**；R-08 为纯客户端需求；R-10 本轮不需要改网关

> 当前进度：R-05 / R-07 的客户端实现已在工作区（未提交），但 `RoutinesView.swift` 已引用 `JobRunsView`，该视图文件尚未创建，当前工程不能编译。R-08、R-10 尚未开始。本文档是这四项的完整目标规格，按此核对、补齐即可。

---

## 1. 总览

| 编号 | 名称 | 优先级 | 网关依赖 | 主要改动面 | 状态 |
|---|---|---|---|---|---|
| R-05 | 定时任务运行历史 | P0 | 需要（重启后生效） | `CronJobs.swift`、`AppStore.swift`、`HermesClient.swift`、`RoutinesView.swift`（新增 `JobRunsView`） | 部分完成（缺 `JobRunsView`） |
| R-07 | 技能与工具集开关 | P0 | 需要（重启后生效） | `Capabilities.swift`、`AppStore.swift`、`HermesClient.swift`、`CapabilitiesView.swift` | 工作区已实现，待核对 |
| R-08 | 多服务器后台任务通知 | P0 | 不需要 | `BackgroundTurnRunner`、`AppStore.swift`、`LocalNotifications.swift`、`Backends.swift`、`HermesPanelApp.swift` | 未开始 |
| R-10 | 附件与输入增强（服务器会话图片、非图片文件占位、语音输入） | P1 | 不需要（服务器会话图片受网关能力限制） | `ChatView.swift`、`AppStore.swift`、`Models.swift`、`ServerSessions.swift`、`Info.plist` | 未开始 |

---

## 2. 通用约定

### 2.1 能力位与降级

- 所有来自 `GET /v1/capabilities` 的新特性开关按**可选布尔**解码，缺失、类型不符或请求失败一律视为 `false`。
- 开关为 `false` 时，客户端不显示写操作入口（或显示为只读），绝不能发送对应写请求。
- 旧网关、代理裁剪、离线场景都按"不支持"降级，不报错弹窗、不阻塞主流程。
- 服务器地址与令牌：始终使用**当前激活服务器**的 `serverURL` 与 `Keychain` 中该服务器的令牌；跨服务器请求（R-08）必须用目标服务器自己的地址和令牌。

### 2.2 时间与格式

- 界面所有时间按**北京时间（UTC+8）**显示，与现有客户端一致。
- 接口时间字段为 ISO 8601 字符串，可能带时区偏移和/或小数秒。解析时同时尝试带小数秒和不带小数秒两种格式；解析失败时原样显示字符串，不显示为 1970 年。
- 耗时格式：
  - `< 1000 ms` → `不到 1 秒`
  - `< 60 秒` → `12.3 秒`（保留一位小数）
  - `< 1 小时` → `1 分 05 秒`
  - `≥ 1 小时` → `1 小时 02 分`
  - 缺失或未结束 → `—`

### 2.3 错误与提示

- 错误文案用简体中文、短句；优先使用网关返回的 `error.message`，已知错误翻译成中文，未知错误显示"操作失败（HTTP xxx）"。
- 每个失败操作都要有可见反馈（横幅 / 行内错误 / 弹窗），不能静默失败。
- 网络类错误提供重试入口；4xx 业务错误不自动重试。
- 所有提示沿用现有 `store.notice` / 页面内错误条风格，不新增全局 Toast 体系。

### 2.4 可访问性与界面

- iOS 17+，SwiftUI，iPhone 竖屏，无第三方依赖，不用 WKWebView。
- 深浅色都要可读，颜色使用 `Theme` 现有语义色。
- 所有新按钮/开关提供 `accessibilityLabel`；可交互控件加 `accessibilityIdentifier`（`jobruns.*`、`capability.*`、`voice.*`）。
- 动态字体下不截断关键状态文字（至少 2 行）。

### 2.5 持久化与并发

- 状态变更一律走 `AppStore`（`@MainActor`），视图不直接发写请求。
- 同一资源的写操作要串行/去重（如正在切换的技能不能再点；正在加载的分页不重复发）。
- 新增持久化文件沿用 `Persistence` 的目录、原子写、排除 iCloud 备份策略。

---

## 3. R-05 定时任务运行历史

### 3.1 背景与目标

定时任务现在只能看到"上次运行/下次运行"，失败原因和输出无法回看。目标：

1. 在定时任务上提供「记录」入口，查看每次执行的状态、时间、耗时、错误与输出预览。
2. 支持分页加载更早的记录。
3. 点开单条记录查看完整输出与错误，失败记录可一键重新运行。

### 3.2 入口与页面结构

- 位置：`RoutinesView` 每个任务卡片的操作区，在「编辑」前新增「记录」按钮（图标可用 `clock.arrow.circlepath`，文字「记录」）。仅当 `capabilities.features.jobs_runs == true` 时显示；否则不显示。
- 任务 ID 不满足 `^[a-f0-9]{12}$` 时也隐藏入口（网关会返回 400）。
- 点击后弹出 Sheet（`.presentationDetents([.large])` 或中等+大两档），标题「运行记录」，副标题显示任务标题。
- Sheet 内使用 `NavigationStack`：
  - 第一级：运行记录列表。
  - 第二级：单次运行详情（push 进入，返回按钮回列表）。
- 关闭 Sheet 不丢失任务列表页状态；再次打开默认重新加载第一页。

### 3.3 数据模型

```swift
struct CronRun: Decodable, Identifiable, Hashable {
    var id: String
    var jobID: String?
    var status: String?              // claimed / running / completed / failed / unknown / cancelled / missed
    var claimedAt: String?
    var startedAt: String?
    var finishedAt: String?
    var durationMS: Int?
    var error: String?
    var deliveryOutcome: String?
    var outputPreview: String?
    var hasOutput: Bool?
    var output: String?              // 仅详情接口返回
    var outputTruncated: Bool?       // 仅详情接口返回
}

struct JobRunsPage: Decodable {
    var runs: [CronRun]
    var hasMore: Bool?
    var nextBefore: String?
}
```

- 所有字段除 `id` 外都可缺失/为 `null`；`durationMS` 兼容整数或数字字符串。
- 列表与详情复用同一个 `CronRun`；详情响应外层是 `{"run": {...}}`，客户端解码 `run` 字段后合并到同一对象。
- 状态派生：`isFailure`（failed / cancelled / missed / unknown）、`isRunning`（claimed / running）、`statusTitle`、`statusColor`。

### 3.4 接口契约

认证：`Authorization: Bearer <token>`，响应均为 JSON。

#### GET `/api/jobs/{job_id}/runs?limit=20&before=<claimed_at>`

- `limit`：默认 20，最大 100；超过按 100 处理，非法/负数按 20 处理。
- `before`：上一页的 `next_before`，只返回 `claimed_at` 早于该时间的记录；非法时间返回 400。
- 200 响应：

```json
{
  "runs": [
    {
      "id": "run1",
      "job_id": "aabbccddeeff",
      "status": "completed",
      "claimed_at": "2026-12-15T10:00:00+08:00",
      "started_at": "2026-12-15T10:00:00+08:00",
      "finished_at": "2026-12-15T10:00:10+08:00",
      "duration_ms": 10000,
      "error": null,
      "delivery_outcome": null,
      "output_preview": "输出前 200 字符（空白已压平）",
      "has_output": true
    }
  ],
  "has_more": false,
  "next_before": null
}
```

- 列表按 `claimed_at` 倒序（最新在前）。
- `duration_ms`：`started_at`（缺失用 `claimed_at`）到 `finished_at` 的毫秒数；未结束为 `null`。
- `output_preview`：输出文件（Markdown）压平空白后的前 200 字符；无输出时为 `""`。
- `has_output`：是否存在输出文件。
- 错误：`400` job_id 非法 / before 无法解析；`404` 任务不存在；`501` cron 模块不可用。

#### GET `/api/jobs/{job_id}/runs/{run_id}`

- 200 响应：`{"run": { ...列表字段..., "output": "完整输出", "output_truncated": false }}`。
- `output`：单次最多 200,000 字符；超过上限时截断并置 `output_truncated: true`。
- 失败时 `error` 为错误详情，`output` 可能为空字符串。
- 错误：`400` run_id 为空或超过 128 字符、job_id 非法；`404` 任务或记录不存在（或不属于该任务）。

#### 能力位

- `GET /v1/capabilities` 的 `features.jobs_runs == true`；`endpoints` 中有 `job_runs`、`job_run`。

### 3.5 列表行为

- 打开 Sheet 时加载第一页：`limit=20`，不带 `before`。
- 状态机：`loading`（首次加载）→ 显示居中 `ProgressView`；失败 → 整页错误视图（图标 + 中文原因 + 「重试」按钮）。
- 下拉刷新：重新请求第一页并替换列表，保留滚动位置尽量回到顶部。
- 加载更多：当最后一行出现且 `hasMore == true`、`loadingMore == false` 时，自动用 `before=nextBefore` 请求下一页并追加；同时提供行尾「加载更多」按钮作为兜底。
- 分页去重：追加时按 `id` 跳过已存在的记录；`next_before` 为空或 `has_more == false` 时停止请求。
- 列表尾部：`has_more == false` 且列表非空时显示「没有更多了」。
- 刷新失败时保留已有列表，顶部显示错误条与「重试」，不要清空。
- 自动刷新（P1）：列表中存在 `claimed`/`running` 记录且 Sheet 可见时，每 5 秒静默刷新第一页；无进行中记录、Sheet 关闭或退到后台时停止；同一时间只允许一个刷新请求。

### 3.6 行展示规则

每行（卡片或列表行）从上到下：

1. 第一行：状态图标 + 状态文字（左侧），右侧显示开始时间（`claimed_at`，缺失时用 `started_at`）。
2. 第二行：耗时（`duration_ms`，未结束显示 `—` 或 `运行中`），以及可选 `delivery_outcome`（有值时小字显示，如 `delivery: failed`）。
3. 第三行：输出预览（`output_preview`，最多 2 行，次要文字色）；为空时显示「无输出」（`has_output == false`）或「暂无输出预览」。
4. 失败记录额外显示错误摘要（`error` 前 2 行，`Theme.danger` 色）。

状态映射：

| status | 文字 | 图标 | 颜色 |
|---|---|---|---|
| completed | 成功 | checkmark.circle.fill | 绿色（成功色） |
| failed | 失败 | xmark.octagon.fill | 红色（danger） |
| running | 运行中 | arrow.triangle.2.circlepath | 强调色 |
| claimed | 排队中 | clock | 次要文字色 |
| cancelled | 已取消 | minus.circle | 次要文字色 |
| missed | 已错过 | exclamationmark.triangle | 橙色/警告色 |
| unknown / 其它 | 未知 | questionmark.circle | 次要文字色 |

- 失败记录整行背景或左侧边条使用淡红色高亮，使其在列表中一眼可辨。
- 行尾显示 `chevron.right` 表示可进入详情。

### 3.7 详情行为

- 点击行 → push 详情页，标题「运行详情」。
- 进入时调用 `GET /api/jobs/{job_id}/runs/{run_id}` 获取完整数据；加载中显示骨架或 `ProgressView`；失败显示错误与「重试」（404 时显示「记录不存在」并提供返回）。
- 详情内容顺序：
  1. 状态区：状态图标 + 文字（大号）、耗时；失败时整块淡红底。
  2. 时间区：领取时间、开始时间、结束时间、耗时（四行，北京时间，等宽数字）。
  3. 错误区（`error` 非空）：标题「错误」，完整错误文本，可选中复制，默认展开（超过 6 行可折叠）。
  4. 输出区：标题「输出」；`output` 非空时用等宽或正文文本完整显示（可选择文本；可选 Markdown 渲染），`output_truncated == true` 时在输出上方显示「输出过长，已截断，仅显示前 200,000 字符」。
  5. 无输出时显示「本次运行没有输出」。
  6. 操作区：失败状态（failed / cancelled / missed / unknown 且任务仍存在）显示「重新运行」按钮（主按钮样式）；成功记录不显示。
- 「重新运行」行为：调用现有 `runJobNow(job)`（`POST /api/jobs/{job_id}/run`），期间按钮禁用并显示 `ProgressView`；成功后关闭详情并回到列表刷新（新记录应出现在顶部），提示「已重新触发运行」；失败在详情页内显示错误。
  - 注意：重新运行执行的是任务**当前定义**，不是历史快照；按钮旁用小字说明「按当前任务配置重新运行」。

### 3.8 空态与错误态

- 空列表：居中图标 + 「暂无运行记录」+ 小字「任务运行后，记录会出现在这里」。
- 首次加载失败：整页错误 + 「重试」。
- 404：`任务不存在或已删除`，提供「关闭」。
- 501：`服务器不支持运行记录`（不显示重试）。
- 网络错误：`网络错误，请检查连接后重试`。
- Sheet 内错误不弹出全局 alert，使用页内错误条。

### 3.9 验收标准（R-05）

- [ ] `jobs_runs == false` 时任务卡片不出现「记录」入口；为 `true` 时出现。
- [ ] 打开 Sheet 请求 `limit=20` 且不带 `before`；滚动到底按 `next_before` 分页，不重复、不漏条，`has_more == false` 停止。
- [ ] 每行正确显示状态（7 种映射）、北京时间、耗时、输出预览；失败行高亮并显示错误摘要。
- [ ] 点击行能加载详情并显示完整 `output` / `error`；`output_truncated == true` 有截断提示。
- [ ] 失败记录详情提供「重新运行」，触发 `POST /api/jobs/{job_id}/run`，成功后列表刷新可见新记录。
- [ ] 空态、首次加载失败、刷新失败、404、501 均有明确中文提示和可操作按钮。
- [ ] 深浅色正常，VoiceOver 能读出状态、时间、耗时。

---

## 4. R-07 技能与工具集开关

### 4.1 背景与目标

网关已支持查询技能/工具集的启用状态并写入开关。客户端目标：

1. 在能力页展示技能与工具集的当前状态、来源、是否核心、是否已配置。
2. 能力允许时提供开关，写操作有进行中状态、失败回滚与明确反馈。
3. 工具集改动后明确告知需要重启网关才完全生效。

### 4.2 能力位

- `features.skills_write == true` → 技能开关可操作；`features.toolsets_write == true` → 工具集开关可操作。
- 任一为 `false`：对应列表只读展示（显示「已启用 / 已停用」文字而不是可点开关），不发送写请求。
- 读取仍按原有 `GET /v1/skills`、`GET /v1/toolsets`；列表加载失败时整页错误 + 重试。

### 4.3 接口契约

#### GET `/v1/skills`

```json
{
  "object": "list",
  "data": [
    {
      "name": "demo-skill",
      "description": "Demo",
      "category": "general",
      "enabled": true,
      "essential": false,
      "source": "user",
      "enabled_source": "default"
    }
  ]
}
```

- `enabled`：该技能在 `api_server` 平台上当前是否生效（旧网关缺失时按 `true` 显示为"已安装"）。
- `essential`：核心技能，不可关闭；缺失按 `false`。
- `source`：`project` / `user` / `create_dir` / `external` / `unknown` → 显示 项目 / 用户 / 自建目录 / 外部 / 未知。
- `enabled_source`：`essential` / `platform` / `global` / `default` → 显示 必需技能 / 平台配置 / 全局配置 / 默认启用 / 未知。

#### PATCH `/v1/skills/{skill_name}`

- 路径参数需做 URL 路径段转义（技能名可能含 `:`、`/`、空格、中文）。
- 请求：`{"enabled": false}`；响应 200：`{"ok": true, "name": "demo-skill", "enabled": false, "restart_required": false}`。
- 语义：关闭写入全局禁用列表（对所有平台生效）；开启同时从全局和 `api_server` 平台禁用列表移除；立即生效，无需重启。
- 响应中的 `enabled` 是 `api_server` 上的最终状态，客户端以此为准刷新该行。
- 错误：`400` 请求体非法或尝试关闭核心技能（`Essential skills cannot be disabled`）；`404` 技能不存在；`500` 写入失败。

#### GET `/v1/toolsets`

```json
{
  "object": "list",
  "platform": "api_server",
  "data": [
    {
      "name": "web",
      "label": "Web",
      "description": "...",
      "enabled": true,
      "configured": true,
      "tools": ["web_search", "web_extract"]
    }
  ]
}
```

- `enabled`：当前是否对 `api_server` 启用；`configured`：密钥/依赖是否已配置；`tools`：展开后的工具名。

#### PUT `/v1/toolsets/{toolset_name}`

- 请求：`{"enabled": true}`；响应 200：`{"ok": true, "name": "web", "enabled": true, "platform": "api_server", "restart_required": true}`。
- 语义：修改 `api_server` 平台配置；下次会话/回合生效；`restart_required` 固定为 `true`。
- 错误：`400` 请求体非法或该工具集不允许在 `api_server` 使用（如 `discord`）；`404` 工具集不存在；`500` 保存失败。

### 4.4 技能列表交互

- 行内容：名称（主文字）、描述（次要，最多 2 行）、标签行（分类、来源、状态来源）、右侧开关。
- `essential == true`：开关固定为开且禁用，行内标注「核心技能，不可停用」；不发送 `PATCH`。
- `skills_write == false`：右侧改为只读状态文字「已启用 / 已停用」。
- 切换流程：
  1. 点击开关 → 该行进入 busy（开关禁用，行尾小 `ProgressView`），同一技能重复点击忽略。
  2. 调用 `PATCH`，请求体用目标状态。
  3. 成功：用响应 `enabled` 回写本地行（同时更新 `enabled_source` 的显示为最新状态，必要时可静默刷新列表）；若响应 `restart_required == true` 也按提示展示。
  4. 失败：开关回到原状态，页面顶部显示错误条；404 时自动重新拉取技能列表并提示「技能不存在，列表已刷新」；400 核心技能显示「核心技能不可停用」。
- 页内说明（列表底部小字）：「关闭技能会对所有平台生效；核心技能不可关闭。」（P1）
- 支持下拉刷新；刷新失败保留旧列表。

### 4.5 工具集列表交互

- 行内容：显示名（`label`，缺失用 `name`）、描述、工具名摘要（前 3 个 + `+N`，可展开查看全部）、状态标签、右侧开关。
- `configured == false`：显示「未配置」警告标签；开关仍允许切换，但切换前/后提示「未配置所需密钥，启用后相关工具可能不可用」。
- `toolsets_write == false`：只读状态文字。
- 切换流程同技能：busy → `PUT` → 用响应 `enabled` 回写。
- 成功后若 `restart_required == true`：在工具集区域顶部显示可关闭的提示条「已保存，需重启网关后完全生效」，并在被修改的行加「待重启生效」标签（直到列表刷新或离开页面）。不要用阻塞式弹窗。
- 失败回滚开关并显示错误；400 且为"不允许在该平台使用"时显示「该工具集不可在 API 通道使用」；404 显示「工具集不存在」并刷新列表。
- 区域标题旁常驻小字说明：「工具集改动需重启网关后生效」。

### 4.6 验收标准（R-07）

- [ ] 旧网关（无新字段）下技能列表正常显示，开关不出现或只读；`enabled` 缺失按启用显示。
- [ ] `skills_write == true` 时可切换技能；成功后开关与响应一致；失败回滚并提示。
- [ ] 核心技能开关禁用并有说明，点击不会发请求。
- [ ] 技能来源、状态来源标签正确映射 5 种取值。
- [ ] `toolsets_write == true` 时可切换工具集；成功后出现「需重启网关后生效」提示与行内标签。
- [ ] `configured == false` 有「未配置」标识与提示。
- [ ] 技能/工具集名称含 `:`、`/`、空格、中文时请求 URL 正确编码，不出现 404。
- [ ] 演示模式（`-uiDemo`）下开关不可操作。

---

## 5. R-08 多服务器后台任务通知

### 5.1 背景与现状问题

客户端已支持保存多台网关并切换，但后台任务与通知仍是单服务器模型：

1. `BackgroundTurnRunner` 的 `taskDescription` 只编码 `conversationID|messageID|model[|runID]`，没有服务器标识；App 被系统重新拉起后无法知道结果属于哪台服务器。
2. `AppStore` 只把**当前激活服务器**的状态加载进内存（`conversations` 等）；`switchBackend` 会取消所有前台任务并整体替换状态。切到 B 服务器后，A 服务器的后台任务完成后结果无处可落，也不会通知。
3. 本地通知标题只有 `Hermes` / `Hermes · <会话标题>` / `Hermes 需要授权`，没有服务器名；也没有注册 `UNUserNotificationCenterDelegate`，点击通知不会跳到对应服务器和对话。
4. 非当前服务器的待完成运行（`runID != nil` 的助手消息）在前台没有任何跟踪；进入后台时只接管当前服务器正在流式输出的会话。

目标：任何服务器上的后台回合/运行完成或失败时都能收到本地通知，通知注明服务器名；点击通知切到对应服务器并打开对应对话；切服务器、退后台、被系统杀进程后都不丢结果、不重复通知。

### 5.2 任务元数据

- `BackgroundTurnRunner` 内部 job 信息与 `taskDescription` 统一改为 **JSON 字符串**（避免服务器名/会话名包含 `|` 导致解析错位）：

```json
{
  "backend_id": "default",
  "backend_name": "家里的 VPS",
  "conversation_id": "...",
  "message_id": "...",
  "model": "...",
  "run_id": "...",
  "kind": "turn"
}
```

- 字段：`backend_id` 必填；`backend_name` 为提交时的快照（展示时优先用 `backends.json` 里的当前名称，查不到再用快照）；`kind` 为 `turn`（非流式整轮）或 `run`（跟随网关 run）；`run_id` 仅 `kind == run` 时有。
- 兼容旧格式：解析 `taskDescription` 失败（旧版本创建的管道分隔格式）时，`backend_id` 按当前激活服务器处理，保证升级时在途任务不丢。
- 所有 `submit` / `watch` 调用点（`AppStore.handOffToBackground` 等）必须传入当前服务器 ID 与名称。

### 5.3 后台结果落盘（核心）

后台任务完成时（可能 App 已被系统重新拉起，当前激活服务器可能是另一台）：

1. 解析任务元数据，得到 `backend_id`。
2. 若 `backend_id == activeBackendID`：沿用现有逻辑，在主线程更新内存中的会话并 `persist()`。
3. 若 `backend_id != activeBackendID`：
   - 在后台队列读取该服务器的持久化状态（`Persistence.load(backendID:)`），找到 `conversation_id` 对应的会话与 `message_id` 对应的消息，写入结果文本/失败原因/用量/`runID` 清理，更新 `updatedAt`，原子写回（`Persistence.save(state, backendID:)`）。
   - 不修改当前内存中的 `conversations`，不切换当前服务器。
   - 会话或消息已不存在：丢弃结果，不崩溃、不创建新会话。
   - 状态文件损坏/读取失败：**不要覆盖**；把结果写入该服务器的待处理收件箱（如 `pending-results-<backendID>.json`，按 `conversation_id + message_id` 去重），下次成功加载该服务器或切到该服务器时合并后删除。
4. 竞态：落盘期间用户切到了该服务器 → 检测到 `backend_id == activeBackendID` 后改为应用到内存状态，避免旧文件覆盖新内存。
5. 所有落盘在主线程外完成，完成后回主线程只做必要的 UI 更新。

### 5.4 通知内容

- 触发条件：App 不处于 `.active` 时，任务到达终态（成功/失败/取消/中断）；App 在前台时沿用现有应用内状态，不弹横幅。
- 标题/正文：
  - 成功：标题 `Hermes · <服务器名>`；正文 `<会话标题>：<输出前 120 字>`；输出为空时正文 `回复已完成`。
  - 失败：标题同上；正文 `<会话标题>：生成失败 — <原因前 80 字>`。
  - 取消/中断：按失败格式，原因分别为「已停止」「网关重启，运行已中断」。
  - 授权：标题 `Hermes · <服务器名> · 需要授权`；正文 `等待授权：<命令前 90 字>` 或 `有操作等待你的授权`。
- `userInfo` 必须包含：`backend_id`、`conversation_id`、`message_id`（授权通知可为空）、`kind`（`turn` / `run` / `approval`）、`run_id`（如有）。
- `identifier`：回合完成用 `done-<messageID>`，授权用 `approval-<requestID>`，避免同一事件重复弹窗。
- 服务器名缺失时回退为「Hermes」；名称过长截断到 16 个字符。

### 5.5 通知点击路由

- 在 `AppDelegate` 启动时设置 `UNUserNotificationCenter.current().delegate`，并实现：
  - `willPresent`：App 前台时不弹横幅（返回 `[]`），保持现状；授权通知可按现有方式仅在非前台弹出。
  - `didReceive`（用户点击通知）：读取 `userInfo`，调用 `AppStore.openFromNotification(backendID:conversationID:messageID:)`。
- `openFromNotification` 行为：
  1. App 尚未完成初始加载（冷启动）时，先把路由请求暂存，初始化完成后再执行。
  2. `backendID` 不存在于 `backends`：提示「服务器已不存在」，不做其他跳转。
  3. 与当前服务器不同：调用 `switchBackend(backendID)`；切换完成后再选中会话。
  4. 找到 `conversationID`：若会话已归档则先取消归档；设置 `selectedID`；关闭抽屉/搜索/弹层（通过现有通知或状态让 `RootView` 回到对话页）；若消息存在可滚动到该消息（P1）。
  5. 会话不存在：仍切到对应服务器，提示「对话已不存在」。
- 授权通知点击后：切到对应服务器与对话，授权卡片由现有 `refreshPendingApprovals()` 在回到前台时恢复。

### 5.6 非当前服务器的任务跟踪

**前台（App 处于 `.active`）**

- 对每台非当前且已配置（有 URL 和令牌）的服务器，从其状态文件读取「待完成」会话：最后一条助手消息带 `runID` 且未终态。
- 有候选时启动轻量轮询：`GET /v1/runs/{run_id}`（使用该服务器自己的 base URL 与令牌）。
- 频率与并发：
  - 同一服务器串行，不同服务器可并行；全局同时最多 3 个状态请求。
  - 每次轮询每台服务器最多查 2 个 run（优先最新的）；其余排队，下一轮再查。
  - 间隔 15 秒；连续 3 次网络失败对该服务器退避到 60 秒，网络恢复或回到前台时重置。
  - 没有待完成 run 时不保留定时器；退到后台停止轮询。
- 收到终态（`completed` / `failed` / `cancelled` / `interrupted` 等）：按 5.3 写入该服务器状态；若 App 此时非前台，按 5.4 发通知；成功后不再轮询该 run。
- 不修改非当前服务器的内存状态；仅写文件。

**后台（`.background`）**

- `handOffToBackground` 除当前服务器的流式回合外，还要扫描所有服务器的待完成 run，为尚未有后台任务的 run 注册 `BackgroundTurnRunner.watch`（后台下载任务），元数据带 `backend_id`。
- 数量上限：每台服务器最多 2 个、全局最多 6 个后台 watch 任务，优先最新；超出部分不注册，等下次前台轮询或再次退后台时补上。
- 这些任务不因切换服务器而取消（系统后台任务由 `BackgroundTurnRunner` 统一持有）；切换服务器只取消当前服务器前台的 SSE 任务。
- 后台任务完成 → 按 5.3 落盘 → 按 5.4 发通知（即使当前激活的是另一台服务器）。

**去重**

- 同一 `(backend_id, message_id, run_id)` 的成功/失败只通知一次、只落盘一次；已终态的消息不再被轮询或后台任务重复处理。
- 前台轮询与后台 watch 可能同时观察到同一 run：写入前检查消息是否已终态，通知前检查去重集合（持久化最近 50 条即可）。

### 5.7 验收标准（R-08）

- [ ] 在 A 服务器发起长回答，切到 B 服务器，再退到后台：A 完成时收到标题含 A 服务器名的通知；结果写入 A 的状态文件；切回 A 能看到完整回答。
- [ ] 切到 B 后 A 的待完成 run 在前台仍会被跟踪（有界轮询），完成后通知一次；无待完成 run 时没有轮询请求。
- [ ] 同时存在多台服务器待完成 run 时，全局并发不超过 3 个状态请求、6 个后台 watch。
- [ ] App 被系统杀掉后由后台任务拉起：结果落到正确服务器，不丢、不串服务器。
- [ ] 点击通知：切到对应服务器并打开对应会话；会话已归档时自动取消归档；服务器/会话不存在时有提示。
- [ ] 授权通知标题含服务器名，点击后切到对应服务器和对话。
- [ ] 同一 run 完成只弹一次通知，不重复。
- [ ] 旧格式（管道分隔）`taskDescription` 的在途任务完成时仍能落到当前服务器，不崩溃。

---

## 6. R-10 附件与输入增强

### 6.1 服务器会话图片

**现状**

- `AppStore.send` 在 `serverSessionID != nil` 且带任何附件时直接提示「服务器会话暂不支持附加图片或文件，请直接发送文字」并返回；附件菜单仍可选。
- 网关 `POST /v1/runs` 目前只接收文本：`input` 中的多段内容会被压平成文本，图片会被丢弃，因此服务端**当前不支持**服务器会话带图片。
- `ServerMessage` 解码只保留文本，服务器会话历史里的图片会被丢弃。

**需求**

1. 能力判定：客户端检查 `GET /v1/capabilities` 的 `features.runs_multimodal == true` 才允许服务器会话携带图片/附件；当前网关不返回该字段 → 视为 `false`（本轮不要求网关实现该开关）。
2. 不允许时的明确提示：
   - 在服务器会话中打开「+」菜单时，照片/文件选项置灰并标注「服务器会话不支持」，或点击后立即提示且不加入 `pending`。
   - 用户选择照片/文件后提示一次「服务器会话暂不支持图片或文件，只能发送文字」；不清空已输入的文字草稿。
   - 发送时若仍有附件（如切换对话带过来的），再次拦截并提示，不发送请求。
   - 现有提示文案改为上述更明确的版本。
3. 允许时（未来网关支持）：按本地会话同样规则处理图片（`ImagePrep` 压缩到 ≤1.2MB JPEG、data URL、图片轮数预算、早期图片占位），文件按文本内嵌；仍使用 `/v1/runs` 且保持 `session_id`；发送失败按现有错误处理。
4. 历史图片展示（P1）：`GET /api/sessions/{id}/messages` 的 `content` 为数组时，除 `text` 外保留 `image_url` 的 URL（http/https 或 data:）。消息气泡显示缩略图（最大宽度约 240pt，圆角 12），点按可全屏查看；加载失败显示 `[图片]` 占位；图片解析失败不能导致整条消息丢失。
5. 切换对话时清空 `pending` 并取消进行中的图片压缩/文件读取任务，避免把本地会话的附件带进服务器会话。

### 6.2 非图片文件占位

**现状**

- 文件选择后：图片走 `ImagePrep`；其他文件读取整个文件、取前 20,000 字节尝试 UTF-8 解码存入 `textBody`。二进制文件解码失败得到 `nil`，最终请求只追加 `[文件 <name>]`，用户看不出内容没被发送；大于 20,000 字符的文本没有任何截断提示。

**需求**

1. 类型判定（按顺序）：
   - `UTType.image` 且 `UIImage(data:)` 成功 → 图片附件（压缩规则不变；超过 1.2MB 仍提示）。
   - UTF-8 可解码且不含 NUL 控制字符 → 文本附件。
   - 其他（PDF、DOCX、XLSX、PPTX、ZIP、音视频等二进制）→ 占位附件。
2. 文本附件：
   - 只读取前 20,000 个字符（不是字节），不要为取预览把大文件整体读入内存；超过时附件条标注「已截断」，并提示一次「仅发送前 20,000 字符」。
   - 发送时按现有格式内嵌 `[文件 <name>]\n<内容>`；沿用 60,000 字符总预算，超出时按现有规则显示「内容已省略」。
   - 非 UTF-8 编码（如 GBK）不猜测编码，按占位附件处理。
3. 占位附件：
   - 不发送文件内容；附件条显示「文件 <name> · 仅文件名」。
   - 发送文本追加 `[文件 <name>（不支持预览，仅保留文件名）]`；消息气泡附件行同样显示该说明。
   - 空文件：`[文件 <name>（空文件）]`。
   - 单个非文本文件大于 5MB：直接占位，不整体读取。
4. 读取失败（无权限、安全作用域失败、文件已删除）：提示「无法读取 <name>」，不加入 `pending`；多选时逐个处理，失败的跳过并汇总提示一次。
5. 发送前用户可在附件条上移除任意附件；占位附件也允许移除。
6. 续写不重发、早期文件省略等现有规则（R-03）保持不变。

### 6.3 语音输入

**目标**：输入栏提供麦克风按钮，用系统 Speech 框架（`SFSpeechRecognizer` + `AVAudioEngine`）把语音转成文字填入输入框，**绝不自动发送**。不引入第三方依赖，不上传音频到自建服务器。

**入口与状态**

- 位置：输入栏「+」与文本框之间，或文本框内右侧；图标 `mic.fill`。服务器会话与本地会话都可用（只填文字）。
- 状态机：`idle` → `requestingPermission` → `listening`（显示实时部分结果）→ `finalizing` → `idle`；另有 `cancel` 路径。
- 按钮表现：
  - idle：`mic.fill`，次要样式。
  - listening：按钮变强调/红色，显示停止图标或波形动画，输入框内实时显示 `开始前文本 + 部分识别结果`。
  - requestingPermission / finalizing：按钮禁用并显示小 `ProgressView`。
- 辅助功能：`accessibilityLabel` 在「开始语音输入 / 停止语音输入」间切换；`accessibilityIdentifier("voice.mic")`。

**交互规则**

- 点击开始：检查权限（Speech 授权 + 麦克风授权）；已授权则启动音频会话与识别；未决定则请求；被拒绝/受限则弹出说明与「去设置」按钮（`UIApplication.openSettingsURLString`）。
- 识别中：部分结果实时更新到输入框（不修改 `pending`）；用户可继续滚动对话，不强制收起键盘。
- 再次点击（停止）：停止录音，等待最终结果（最多 1.5 秒），把最终文本写入 `draft`：
  - `draft` 开始前为空 → 直接写入；
  - 开始前非空 → 追加到末尾，前面加一个空格。
  - 若最终结果为空但已有部分结果，保留部分结果；都为空则恢复开始前文本并提示「没有识别到内容」。
- 取消：识别中提供「取消」按钮（或长按麦克风）；取消后丢弃本次识别结果，`draft` 恢复为开始前的快照。
- 发送时若正在识别：先停止识别并等待最终结果（同上 1.5 秒），再执行发送；识别结果为空则按当前 `draft` 发送。
- 切换对话、退出页面、App 进入后台：停止识别并保留已识别文本到对应对话的 `draft`（至少保留在输入框，不自动发送）。
- 单次识别约 60 秒上限：到达后自动停止，保留文本并提示「已达到单次语音输入上限」。

**权限与可用性**

- `Info.plist` 新增：
  - `NSSpeechRecognitionUsageDescription`：「将语音转成文字填入输入框。」
  - `NSMicrophoneUsageDescription`：「语音输入时需要使用麦克风。」
- 首次点击时请求授权；拒绝后不再反复弹系统框，每次点击给出说明与「去设置」。
- 设备不支持语音识别 / 识别器不可用：提示「当前设备不支持语音识别」。
- 无网络且不支持设备端识别：提示「语音识别不可用，请检查网络后重试」，保留已有文本。
- 优先设备端：`supportsOnDeviceRecognition == true` 时设置 `requiresOnDeviceRecognition = true`；否则走系统在线识别。
- 语言：跟随系统语言，中文环境用 `zh-CN`，从 `SFSpeechRecognizer.supportedLocales()` 中选择最接近的；找不到回退 `en-US`。

**音频会话与中断**

- 使用 `AVAudioSession` 的 `.record`（或 `.playAndRecord` + `.defaultToSpeaker`），开始前激活，结束后释放。
- 来电、闹钟、音频路由变化、App 退后台：立即停止识别，保留已识别文本，不发送，不崩溃。
- 不保存音频文件；识别结束后释放音频引擎与任务。

**验收标准（R-10）**

- [ ] 服务器会话点「+」选照片/文件立即得到明确提示，不加入 `pending`，已输入文字不丢；发送时也不会带附件。
- [ ] 切换到服务器会话时 `pending` 被清空；不会出现本地会话附件被带进服务器会话的请求。
- [ ] `runs_multimodal == true` 时（可用假网关验证）服务器会话图片按本地规则压缩并以 `/v1/runs` 发送，失败有错误提示。
- [ ] 服务器会话历史中的图片能显示缩略图；加载失败显示 `[图片]`，不丢文本。
- [ ] 选择 PDF/DOCX/ZIP 等二进制文件：不发送内容，消息里明确出现「不支持预览，仅保留文件名」占位。
- [ ] 选择大于 20,000 字符的文本文件：只发送前 20,000 字符并有截断提示；空文件、读取失败各有明确提示。
- [ ] 点麦克风开始识别，文字实时进入输入框；停止后文字保留在输入框，**不会自动发送**。
- [ ] 识别中点发送：先结束识别，再携带识别文本发送。
- [ ] 拒绝麦克风/语音识别权限：出现说明与「去设置」；设置中重新开启后再次点击可正常使用。
- [ ] 飞行模式（无设备端识别）：给出「请检查网络」提示，不崩溃、不丢草稿。
- [ ] 来电或退后台：识别停止，已识别文字保留。
- [ ] 真机验证通过（模拟器语音识别能力有限）。

---

## 7. 兼容性矩阵

| 场景 | R-05 | R-07 | R-08 | R-10 |
|---|---|---|---|---|
| 旧网关（无新字段/未重启） | 无「记录」入口 | 只读展示 | 不受影响 | 服务器会话附件被拦截并提示 |
| 新网关，能力位为 true | 全部功能 | 全部功能 | 不受影响 | 仍按 `runs_multimodal`（当前 false） |
| 演示模式 `-uiDemo` | 入口隐藏或空态 | 开关禁用 | 不发通知/不轮询 | 语音可禁用，附件流程可演示 |
| 单服务器用户 | 正常 | 正常 | 通知带唯一服务器名 | 正常 |
| 多服务器切换 | 仅当前服务器 | 仅当前服务器 | 全部服务器可通知/落盘 | 切换清空 pending |
| 无网络 | 错误+重试 | 错误+重试，保留旧列表 | 退避，恢复后继续 | 语音明确提示，附件本地处理不受影响 |

---

## 8. 联调与测试要点

### 8.1 网关重启后接口自检

```bash
BASE=http://127.0.0.1:8642
TOKEN=...   # 从服务器配置读取，勿写入日志或对话

curl -s -H "Authorization: Bearer $TOKEN" $BASE/v1/capabilities \
  | jq '.features | {skills_write, toolsets_write, jobs_runs}'
curl -s -H "Authorization: Bearer $TOKEN" $BASE/v1/skills | jq '.data[0]'
curl -s -H "Authorization: Bearer $TOKEN" $BASE/v1/toolsets | jq '.data[0]'
JOB=<12位hex任务ID>
curl -s -H "Authorization: Bearer $TOKEN" "$BASE/api/jobs/$JOB/runs?limit=5" | jq
```

### 8.2 客户端测试重点

- 单元/逻辑：`CronRun` 解码（缺字段、null、数字字符串、带/不带小数秒时间）、状态映射、耗时格式化；`buildPayloadMessages` 对占位附件的输出；`taskDescription` JSON 编解码与旧格式兼容。
- 视图：分页去重、busy 时重复点击、失败回滚、空态/错误态、深浅色、VoiceOver。
- 多服务器场景建议用两台测试网关或 mock 服务：验证跨服务器通知、落盘不串、通知点击路由、并发上限。
- 语音输入必须真机验证；至少覆盖授权拒绝、飞行模式、来电中断、退后台。
- 每项完成后对照各节「验收标准」逐条勾选。

---

## 9. 不在范围内

- 不做网页面板、Mini App；不改 iPad 布局。
- R-08 不引入 APNs 远程推送：通知仍由 App 本地发起（后台 URLSession 唤醒 / 前台轮询），App 被用户强杀后不再主动轮询。
- R-05 不提供运行日志的流式实时输出；不做记录删除/清理。
- R-07 不做技能内容编辑、安装/卸载、工具集参数配置。
- R-10 不实现 PDF/Office 文档解析（仅占位）；不接入第三方语音服务；不做语音回复（TTS）。
- 服务器会话多模态发送依赖网关后续提供能力位，本轮只做能力判定与明确提示。
