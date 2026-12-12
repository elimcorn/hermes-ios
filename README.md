# Hermes Panel（iOS 客户端）

独立 SwiftUI App，按需求文档实现：窄竖条对话侧栏 + 主聊天区、上下文用量标题、模型切换药丸、设置页（模型管理 / 归档）。

## 结构

- `HermesPanel/Core` — 主题、模型、上下文用量、SSE 解析、Keychain、Hermes API 客户端、AppStore
- `HermesPanel/Views` — RootView、SidebarView、ChatView、SettingsView、ArchiveView、AddModelView、ConnectView
- `HermesPanelTests` — 用量格式、模型命名、SSE 解析单测

## 连接方式

首次启动填写 Hermes API 地址（如 `https://api.example.com:8443`）与访问密钥；密钥只写入系统钥匙串，对话与设置存于 Application Support（已排除 iCloud/iTunes 备份）。

模型列表来自网关 `/api/model/options`（列出每个提供方的全部模型，DeepSeek V4.1 排最前），"添加新模型"为本地自定义端点，直接调用其 `/chat/completions`，显示名与模型 ID 可分别填写。

聊天走 `POST /v1/chat/completions`，`stream: true`，带 `provider` / `model` 与 `X-Hermes-Session-Key`；每个对话独立 session key、独立模型。

## 构建

```
xcodegen generate
xcodebuild -project HermesPanel.xcodeproj -scheme HermesPanel \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

CI（GitHub Actions, macos-15）先跑单测，再产出 `HermesPanel-unsigned.ipa` 工件。未签名 IPA 需自行签名/自签安装。
