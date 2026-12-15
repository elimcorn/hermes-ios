# Hermes Panel（iOS 客户端）

完整设计文档（最初设计 / 已实现 / 未完成 / 项目说明）见 `设计与项目说明.md`。

独立 SwiftUI App，按 2026-12-12 定稿需求实现：汉堡抽屉式对话列表、顶部居中头像与上下文用量、全宽主聊天区、模型切换药丸、设置页（模型管理 / 技能与工具 / 定时任务 / 归档）。

## 结构

- `HermesPanel/Core` — 主题、模型、上下文用量、SSE 解析、Keychain、持久化、Hermes API 客户端、AppStore、技能/工具集模型、定时任务、本地通知、多服务器（Backends）
- `HermesPanel/Views` — RootView、ConversationDrawer、ChatView、SettingsView、ArchiveView、AddModelView、ConnectView、CapabilitiesView、RoutinesView、BackendsView、MessageBubble、Components
- `HermesPanelTests` — 用量格式、模型命名、session key、模型顺序、SSE 解析单测
- `HermesPanelUITests` — 抽屉新建对话、模型切换、设置页删除按钮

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

CI（GitHub Actions, macos-15）先跑单测，再产出未签名 IPA 工件；`workflow_dispatch` 可额外生成 1.4 界面截图。未签名 IPA 需自行签名/自签安装。
