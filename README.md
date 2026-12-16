# Hermes Panel（iOS 客户端）

完整设计文档（最初设计 / 已实现 / 未完成 / 项目说明）见 `设计与项目说明.md`。

待处理事项见 `待办与修复清单.md` 的「待处理」；ChunUI 完整接入需求见 `需求-ChunUI完整接入.md`。

**接手开发请先看 `开发接手说明.md`（构建、代码地图、约定、坑）与 `需求清单-待完成.md`（全部未完成需求的唯一清单，R-01～R-21）。**

独立 SwiftUI App，当前客户端版本 1.29（Build 44）。1.28 完成抽屉与三条杠按钮细节修正、arm64 CI 单测提速、技能详情配置编辑、MCP 连通性测试、多图一次发送、离线发送队列、长对话分页、记忆搜索统计、应用锁与本机朗读。已实现项与验证状态见 `docs/实施状态-1.28.md`。

## 结构

- `HermesPanel/Core` — 主题、模型、上下文用量、SSE 解析、Keychain、持久化、Hermes API 客户端、AppStore、技能/工具集模型、定时任务、本地通知、多服务器（Backends）
- `HermesPanel/Views` — RootView、ConversationDrawer、ChatView、SettingsView、ArchiveView、AddModelView、ConnectView、CapabilitiesView、RoutinesView、BackendsView、MessageBubble、Components
- `HermesPanelTests` — Core 与 Markdown 解析单测
- `HermesPanelUITests` — 使用本地 demo fixture 检查主要页面与控件标识
- `docs/回归清单-1.21.md` — 发版前真机回归步骤
- `docs/隐私与审核备注草稿.md` — 上架材料初稿，提交前需按实际数据实践确认

设置页的「完整备份」导出会话、应用设置与服务器配置，不导出 Keychain 内容；导入会先在 Application Support 中生成一份导入前备份。导入的新服务器需要重新输入访问密钥。

## 界面约定

- 左上角汉堡按钮（两条杠圆形）打开对话列表抽屉；点遮罩或选中对话后收起。
- 顶部中间：头像、`Hermes` 标题、上下文用量小字，三者居中；不显示机器人字样与用户名。
- 右上角只有三个点菜单。
- 输入栏：蓝色加号、消息框、模型药丸（显示当前模型名）、发送/停止；齿轮按钮在加号正上方。
- 模型列表：标题「选择模型」，每行 `{提供方} / {模型名}`，右对齐，勾选在最右侧。

## 连接方式

首次启动填写 Hermes API 地址（如 `https://api.example.com:8443`）与访问密钥；密钥只写入系统钥匙串，对话与设置存于 Application Support（已排除 iCloud/iTunes 备份）。

模型列表来自网关 `/api/model/options`（列出每个提供方的全部模型，DeepSeek V4.1 排最前），"添加新模型"为本地自定义端点，直接调用其 `/chat/completions`，显示名与模型 ID 可分别填写。

设置 → 技能与工具只读浏览网关 `/v1/skills` 与 `/v1/toolsets`（技能可搜索、看完整说明；工具集可展开查看工具名与启用/配置状态）。模型列表读取 `/api/model/options` 的 `capabilities`，推理模型带「思考」标记。

设置 → 服务器支持保存多个网关（桌面端称 machines）并随时切换：列表可切换、重命名、删除，添加前先验证地址与密钥；每个服务器各自保存对话、模型、归档与密钥（钥匙串账号 `hermes.server.token.<id>`，原网关沿用 `hermes.server.token` 与 `state.json`，升级不丢数据），存档文件为 `state-<id>.json`。

设置 → 定时任务对接网关 `/api/jobs`：查看全部任务（下次运行、上次结果、暂停/失败原因），支持新建、编辑、暂停/恢复、立即触发、删除；计划按北京时间（`Asia/Shanghai`）执行，支持 cron 表达式与 `every 30m` 等写法。

聊天在网关支持 `/v1/runs` 时走可恢复的 run：`POST /v1/runs` 提交，`GET /v1/runs/{id}/events` 订阅事件（文本、工具步骤、审批），断线或后台回来后可重新 attach；带图片等非纯文本输入时降级为 `POST /v1/chat/completions`（`stream: true`）。两者都带 `provider` / `model` 与 `X-Hermes-Session-Key`；每个对话独立 session key、独立模型。

## 构建

```
make ipa        # xcodegen + Release 构建 + 打包 dist/HermesPanel-unsigned.ipa
make test       # 模拟器上跑单测与 UI 测试
```

等价的手工命令：

```
xcodegen generate
xcodebuild -project HermesPanel.xcodeproj -scheme HermesPanel \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
./scripts/build-ipa.sh build
```

CI（GitHub Actions, macos-15）在 push 时运行单测和阻塞式 UI 测试，IPA job 依赖单测成功。单测 `.xcresult` 会作为工件上传。未签名 IPA 需自行签名/自签安装。

### 网关与更新服务

设置页会读取 `/v1/capabilities` 返回的 `version` 或 `gateway_version`。更新检查读取 `https://dl.lcorn.top/version.json`，字段为 `build`、`download_url`、`release_notes`、`minimum_supported_version`；服务端需另行托管该清单。

## 1.25 界面改版与功能对齐（Build 40）

- 完成小机器人 App 图标（默认/深色/Tinted，`scripts/generate-app-icon.py`）与顶栏小机器人回复动画（`TimelineView`，无 `repeatForever`）。
- 抽屉顶栏精简为整行“管理对话”入口，设置入口移至抽屉左下角固定，重做左上角抽屉按钮。
- 输入区重构为全宽多行输入 + 紧凑模型胶囊；设置页二级化，“外观”置顶，“网关版本”改名“Hermes 版本”。
- 补齐现有 `/v1` 能力：可折叠“思考过程”、实时子代理任务监控与可展开工具参数/长输出详情。详见 `docs/实施状态-1.25.md`。

## 1.26 端点接入与界面修正（Build 41）

- 能力探测扩展 `agents_api`、`mcp_api`、`memory_read_api`、`memory_write_api` 及 `endpoints` 路径映射，旧网关安全降级隐藏入口。
- 接入 `GET /v1/agents`（`AgentsView.swift`，只读）、`GET /v1/mcp/servers`（`MCPServersView.swift`，只读）与 `GET/POST /v1/memory`（`MemoryView.swift`，支持 `§` 拆分展示与 `add`/`patch`/`remove` 写入）。
- 更换可爱橘猫三套 App 图标（`scripts/gen-appicon.py`），完成设置页 24pt 图标与层级整改，统一抽屉「管理对话 / 新建对话」样式并将搜索框下移。详见 `docs/实施状态-1.26.md`。
