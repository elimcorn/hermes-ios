# 更新记录

## 1.28 (Build 43) - 2026-12-16

### 细节修正与 CI 修复（C-01 ～ C-03）
- **抽屉按钮精简（C-01）**：移除「管理对话」「新建对话」文字前图标，保留 42pt 卡片、计数徽标与「系统设置」图标。
- **左上角三条横杠按钮（C-02）**：`HamburgerButton` 改回三条等长等距同色（`Theme.textPrimary`）简洁横杠，无底卡描边，保持 ≥44×44pt 点击热区。
- **CI 单测加速（C-03）**：`unit-tests` 切换为 arm64 `macos-15` runner，开启并行测试并打印模拟器启动与测试耗时。

### 新能力与体验补全（C-04 ～ C-08 / C-10 ～ C-12）
- **技能详情与配置编辑（C-04）**：接入 `GET/PATCH /v1/skills/{name}`，支持字符串/布尔/数字/密钥配置项编辑、恢复默认（`null`）与旧网关只读降级。
- **MCP 服务器测试连接（C-05）**：接入 `POST /v1/mcp/servers/{name}/probe`，行内展示可达状态、耗时、工具数与可展开工具列表。
- **多图一次发送（C-06）**：相册多选（最多 6 张）、缩略图预览与单张移除、总大小 ≤5MB 校验提示。
- **离线发送队列（C-07）**：接入 `NWPathMonitor` 与本地持久化队列，断网文本入队并在恢复联网后按序自动重发（失败 3 次标红）。
- **长对话分页（C-08）**：超过 200 条消息时默认渲染最近 80 条并支持顶部按页加载更早消息，搜索跳转自动展开分页。
- **记忆搜索与条数统计（C-12）**：记忆页新增搜索过滤与关键字高亮，展示条目数与字数统计，过滤态编辑/删除保留原始文本匹配。
- **应用锁与本机朗读（C-10 / C-11）**：新增 Face ID/设备密码应用锁与后台隐私遮罩；助手消息长按支持本机中文 TTS 朗读（自动跳过代码块与 Markdown）。

## 1.27 (Build 42) - 2026-12-15

### 交互与视觉修正（N-09 ～ N-11）
- **键盘收起按钮防遮挡（N-09）**：移除与输入栏重叠的 `.toolbar(placement: .keyboard)`，在输入栏操作行聚焦时提供独立收起键盘按钮（`chat.keyboard.dismiss`）。
- **顶栏橘猫头像（N-10）**：`AvatarView` 切换为与 App 图标一致的橘猫矢量形象，仅在流式回复且可见前台状态下以 `TimelineView` 播放轻动画，空闲或切后台静止。
- **抽屉「系统设置」置顶（N-11）**：抽屉内「设置」更名为「系统设置」并移至「管理对话」上方，顺序统一为「系统设置 → 管理对话 → 新建对话 → 搜索框 → 列表」。

### 写管理能力补全（N-12 ～ N-17）
- **能力探测与路径替换（N-12）**：`GatewayCapabilities` 新增 `agentsWrite`（`agents_write`）与 `mcpWrite`（`mcp_write`）及 `endpointPath(for:default:substituting:)`，旧网关安全降级只读。
- **智能体 CRUD（N-13 / N-14）**：接入 `POST/PATCH/DELETE /v1/agents`，提供 `AgentEditorSheet`（成对 `provider`+`model` 校验、`clone_from`、`no_skills`）、默认智能体删除保护与二次确认弹窗。
- **MCP 服务器 CRUD 与启停（N-15 / N-16）**：接入 `POST/PATCH/DELETE /v1/mcp/servers`，行内启停开关仅发送 `{"enabled": bool}`；编辑弹窗默认留空 `env`/`headers` 以保留原密钥，支持显式清空发送 `{}`。
- **记忆首尾空白匹配修正（N-17）**：新增 `MemoryEntry` 与 `MemoryEntryParser.splitRaw(_:)` 保留 `§` 分隔行之间的原始文本用于 `patch`/`remove` 匹配。

### 工程与可观测性（N-29 / N-31）
- **CI 模拟器重试（N-29）**：`.github/workflows/ios.yml` 为 `simctl bootstatus` 增加 1 次自动 `shutdown` + 重启重试。
- **诊断埋点（N-31）**：全部新增 1.27 端点记录 `.http` 与 `.transport` 诊断指标，不记录请求体与密钥。

## 1.26 (Build 41) - 2026-12-16

### 端点接入（N-01 ～ N-06）
- **能力探测与门控**：`GatewayCapabilities` 新增 `agents_api`、`mcp_api`、`memory_read_api`、`memory_write_api` 及 `endpoints` 路径解析，缺省降级为 `false` 并在设置页隐藏对应入口。
- **智能体列表（只读）**：接入 `GET /v1/agents`（`Views/AgentsView.swift`），展示名称/别名/默认徽标/运行状态/独立环境锁图标与元信息。
- **MCP 服务器列表（只读）**：接入 `GET /v1/mcp/servers`（`Views/MCPServersView.swift`），展示启用状态/手动覆盖/传输协议/地址或命令与工具过滤摘要，不展示任何环境变量或请求头值。
- **记忆读取与写入**：接入 `GET/POST /v1/memory`（`Views/MemoryView.swift`），支持「记忆」与「用户画像」双标签、`§` 拆分展示、北京时间更新时间，以及 `add` / `patch` / `remove` 写入与服务端回拉刷新。

### 图标与界面修正（N-07 ～ N-09）
- **可爱橘猫 App 图标**：新增 `scripts/gen-appicon.py` 生成默认/深色/Tinted 三套 1024×1024 不透明橘猫图标替换 `AppIcon.appiconset/`。
- **设置页视觉整改**：全量行补充 24pt 宽线性图标、统一 ≥ 52pt 行高与内缩分割线、20pt 分组节奏、主机名截断与「Hermes 版本」点击复制。
- **对话抽屉优化**：统一「管理对话 / 新建对话」字体颜色与 42pt 高度，搜索框移至两按钮下方。

## 1.25 (Build 40) - 2026-12-15

### 界面与图标改版（P0）
- **小机器人图标与头像动画**：新增 `scripts/generate-app-icon.py` 生成默认/深色/Tinted 三套 1024×1024 App 图标；顶栏 `AvatarView` 改为矢量小机器人并在流式回复时以 `TimelineView` 播放轻量呼吸与眨眼动画，空闲或切后台自动静止。
- **抽屉与导航重构**：移除顶栏右侧设置齿轮，在 `ConversationDrawer` 左下角新增固定设置按钮（预留 Home indicator 安全区）；重做左上角抽屉触发按钮（≥ 44×44pt）；抽屉顶部精简为整行“管理对话”入口。
- **输入区空间优化**：重构输入栏为上方全宽 2–6 行自适应输入框 + 下方紧凑模型胶囊（短名截断）与附件/语音/发送操作栏。
- **设置页二级信息架构**：将“外观”分段控件置顶，“网关版本”更名为“Hermes 版本”；拆出“对话设置”“存储”“通知”“诊断与更新”二级子页，首页仅展示精简入口与状态摘要。

### 网关 `/v1` 功能对齐（P1）
- **推理过程展示**：接入 `reasoning.available` 事件，消息气泡提供可折叠“思考过程”区块。
- **实时子代理监控**：识别 `delegate`/`subagent` 工具调用并在消息内展示独立子代理任务状态条。
- **工具调用详情与长输出折叠**：解析工具参数与输出，支持点击展开查看并在超过 320 字时提供折叠/展开切换。

## 1.24 (Build 39) — ChunUI 完整接入与展示层统一

- **依赖与系统基线**：`deploymentTarget.iOS` 升至 `18.6`，在 `project.yml` 接入唯一设计系统依赖 `ChunUI`（`https://github.com/liseami/ChunUI`, `main`），CI 自动选用支持 Swift 6.2 / iOS 18.6+ 的最新 Xcode 与模拟器。
- **桥接与主题令牌**：新增 `HermesPanel/App/ChunUIBridge.swift`，统一配置 `CCColors`（保留 Hermes 品牌强调色 `Theme.brandAccent`）、中文化 `CCStrings`、顶部胶囊 Toast 路由、命令式分享与文本输入 Sheet；`HermesPanelApp` / `SceneDelegate` 挂载 `CCToastWindow` 与 `CCAlertWindow`；`Theme.swift` 重构为 `Color.cc.*` 语义色薄适配层。
- **全量替换系统弹窗（0 `.sheet`/`.alert`/`.confirmationDialog`）**：将 10 个视图中全部 30 处系统弹窗迁移至 `AppHelper.shared.presentSheet(...)`、`AppHelper.shared.showBottomAlert(...)`、`CCToastCenter.shared.show(...)` 及 `ChunUIBridge.presentShareSheet(...)`；`store.notice` 全面接入顶部胶囊 Toast 可见提示。
- **组件与编辑 Sheet 升级**：设置页升级为 `CCFormSection` / `CCFormRow` / `CCSegmentedControl`；模型编辑、服务器增改、定时任务编辑接入 `CCEditSheetHeader` + `.ccEditSheetDirty` + `.ccEditSheetSave` 脏态保护协议；`TypingBubble` 移除 `.repeatForever()`，改为 `TimelineView` 时钟取模动画；全量 UI 测试 `accessibilityIdentifier` 保持不变。

## 1.23 (Build 38) - 2026-12-15

### Added
- **内联媒体渲染与播放（R-02 / R-03 / R-04 / R-05）**：支持聊天消息内联图片（Markdown、`/v1/media/...` Bearer 鉴权、`data:image/`、围栏 base64 魔数识别、全屏缩放/保存/分享）、视频（`AVPlayer` 缓存播放）、音频（单活播放器、进度条、1x/1.5x/2x 倍速）及 `Caches/Media/` 500MB LRU 磁盘缓存与设置页「存储」清理入口。
- **对话置顶、批量管理与 5 秒撤销（R-06）**：支持长按置顶/取消置顶、抽屉「选择」批量归档/删除及 5 秒撤销恢复 Toast。
- **全文搜索增强（R-07）**：200ms 防抖、「标题+正文 / 仅标题」范围切换、「含归档」开关、跨服务器分组结果及点击跳转定位对应消息高亮 2 秒。
- **草稿持久化（R-08）**：按会话 ID 自动保存/恢复未发送草稿，发送后自动清空，设置页支持一键清空全部草稿。
- **多服务器管理增强（R-09）**：支持拖拽排序、单服务器默认模型、左滑编辑/删除（禁止删除当前活动服务器，可选是否清理本地历史）与配置 JSON 导入导出（不含密钥）。
- **通知与免打扰设置（R-10）**：设置页新增「通知」区块（后台完成、定时任务失败、免打扰时段起止时间、权限关闭引导）及同对话 10 分钟通知合并。
- **定时任务与上下文详情（R-11 / R-12）**：定时任务支持设置 `end_at` 结束时间并接入失败通知；点击聊天顶栏上下文用量可查看实际用量与分项估算详情。
- **单元测试**：新增 `PanelTestsV123.swift` 覆盖 R-02 ～ R-12 核心逻辑。

### Changed
- **设置页排版统一（R-01）**：统一设置页各行标题与数值字号为 `.font(.body)`（17pt）并采用自适应行高。
- **诊断埋点（R-21）**：补充 Run 提交与会话请求错误路径的脱敏元数据记录。

## 1.22（Build 37）— 2026-12-15

- 修复 B-01：后台不再把未拿到 runID 的回合以非流式 chat completion 重发（这是 524 与重复用户消息的来源）；回到前台只重新接上原 run，不再自动重发请求；恢复前台时取消后台 run 观察任务，避免同一答案写两遍。
- 修复 B-02：聊天页模型选择器改为两行（模型名 + `提供商 · model` 副标题），与设置页一致，长模型名不再挤掉提供商。
- CI：push 跳过纯文档改动；单测 job 显式启动并等待模拟器、加超时与测试超时；UI 测试改为在单测之后串行执行并上传 `.xcresult`；IPA 等待单测通过，UI 测试在 push 上并行运行并上传结果；同一分支新提交会取消旧的运行。
- CI push 增加阻塞式 UI 测试，IPA 构建等待单测，测试目标启用完整 Swift 并发检查。
- 新增 1.21 功能真机回归清单与 1.22 实施状态。
- 增加本机脱敏诊断日志、MetricKit 崩溃诊断导出和网关能力兼容提示。
- 消息增加 Markdown 与围栏代码块操作；文本和 PDF 附件提取移至后台执行。
- 定时任务增加名称搜索、运行记录状态/输出筛选和下次运行倒计时。
- ATS 收窄为 HTTPS 与本地网络例外；补充 UserDefaults 与文件时间戳隐私原因声明。

已知缺口和网关依赖见 `docs/实施状态-1.22.md`。
