# 需求：Hermes Panel 完整接入 ChunUI 设计系统

> 状态：待实施。本文是给外部 AI / 开发者的完整需求说明，按此文档改完后需通过文末验收。

## 1. 目标

把 Hermes Panel（SwiftUI iOS 客户端，仓库 `elimcorn/hermes-ios`）从现有自绘 `Theme.swift` 风格迁移到 ChunUI 设计系统，作为真正的 SPM 依赖使用，而不是只抄令牌：

- 使用 `CCColors` 换肤、ChunUI 组件（按钮、表单、卡片、列表行、反馈、媒体等）。
- 使用命令式呈现（`AppHelper.presentSheet` / `showBottomAlert` / `CCToastCenter`）替换系统 `.sheet` / `.alert` / `.confirmationDialog`。
- 视觉与交互质感对齐 ChunUI 的「质感五铁律」。
- 现有功能一个都不能丢，UI 测试可访问性标识保持不变。

## 2. 参考技能与源码（实施前必读）

本机技能目录：`/opt/data/skills/software-development/chunui/`（来自 https://github.com/liseami/ChunUI ，MIT，commit 517bb7c）。

- `SKILL.md`：五铁律、快速上手、常见坑。
- `usage/setup.md`：SPM 接入、换肤、宿主接线座、`CCStrings` 本地化、可选资产。
- `usage/presentation.md`：UIKit×SwiftUI 窗口分层、sheet 标准（脏态/zoom 转场）、toast/alert、相册相机。
- `usage/effects-motion.md`：入场动画、AI 工作态特效、骨架屏、打字机/流式、性能纪律。
- `components/reference.md`：全组件逐类参考。
- `examples/`：5 个真实生产页面源码，可直接参考写法。

## 3. 当前现状

- 部署目标：`project.yml` 中 `deploymentTarget.iOS: "17.0"`，`SWIFT_VERSION: "5.9"`，XcodeGen 生成工程。
- 无第三方依赖。
- 入口：`HermesPanel/App/HermesPanelApp.swift`（`@main struct HermesPanelApp: App` + `AppDelegate`，`WindowGroup { RootView().environmentObject(store) }`）。
- 主题：`HermesPanel/Core/Theme.swift`（或 `Views` 同层，实施时 grep `enum Theme`），自定义颜色与字号。
- 系统弹层：`.sheet(` / `.alert(` / `.confirmationDialog(` 分布在约 10 个视图文件（`RoutinesView`、`ChatView`、`ConversationDrawer`、`SettingsView`、`CapabilitiesView`、`RootView`、`MessageBubble`、`MediaViews`、`BackendsView`、`ModelManagementView`）。
- 自动化测试：`HermesPanelTests`（单测）与 `HermesPanelUITests`（8 个用例，约 88 秒，依赖 `accessibilityIdentifier`，demo 模式驱动）。
- CI：`.github/workflows/ios.yml`，`unit-tests` 与 `build-ipa` 在 `macos-15-intel`，`ui-tests` 在 `macos-15`；测试模拟器 UDID 动态获取。

## 4. 硬性约束

1. **最低系统升到 iOS 18.6**：`project.yml` 的 `deploymentTarget.iOS` 改为 `"18.6"`，并在 README / `设计与项目说明.md` 的「已知限制」中记录。
2. **允许且只允许新增一个第三方依赖**：ChunUI（`https://github.com/liseami/ChunUI`，branch `main`，MIT），Pow 由其自动带入。不得再引入其他 UI 库。
3. **不得改动网关与 API 契约**：`/v1/capabilities`、`/v1/media`、`/v1/runs` 等调用逻辑不动。所有网络、缓存、会话、后台运行、通知逻辑保留。
4. **功能零丢失**（见第 6 节）。
5. **测试必须继续通过**：单测与 UI 测试的断言可随 UI 实现调整，但覆盖的行为不能删；`accessibilityIdentifier` 优先保持原值。
6. 不做 WebView、不做 iPad 适配（维持 iPhone-only）。

## 5. 实施步骤

### 5.1 工程与依赖

1. `project.yml`：
   - `deploymentTarget.iOS: "18.6"`。
   - 顶层加：
     ```yaml
     packages:
       ChunUI:
         url: https://github.com/liseami/ChunUI
         branch: main
     ```
   - `HermesPanel` target 的 `dependencies` 加 `- package: ChunUI`。
2. 用 XcodeGen 重新生成 `.xcodeproj`，确认 `ChunUI` 与 `Pow` 都解析成功（`xcodebuild -resolvePackageDependencies`）。
3. 检查 CI 的 Xcode 版本是否带 iOS 18.6 SDK/模拟器；若 `macos-15` 默认 Xcode 不满足，在 workflow 中用 `sudo xcode-select -s` 切到满足的 Xcode，或升级 runner 镜像。**不要**为了绕过编译而把部署目标降回 17.0。

### 5.2 启动初始化（必须最早）

在 `HermesPanelApp` 创建任何视图之前（`init()` 或 `AppDelegate.didFinishLaunching` 最前面）：

```swift
var colors = CCColors.default
colors.primary = Theme.accent          // 保持现有品牌色
colors.ring = colors.primary
ChunUI.configure(colors: colors)       // 如需中文化，同时传 strings
```

- 建立单一桥接文件（如 `HermesPanel/App/ChunUIBridge.swift`）集中放所有 ChunUI 定制（`ChunUI.hapticsResolver`、`CCImageLoader` 接现有 `MediaCache`、`CCStrings` 中文文案、`sheetPresentHook` 等），禁止散写。
- 运行时切换深浅色：当前设置页有外观切换，需保证切换后根视图重建、`CCColors.current` 生效；ChunUI 若只支持静态 `configure`，在主题变更时重新 `configure` 并重建根视图，不要静默失效。

### 5.3 窗口接线

- 按 `usage/presentation.md` 把 `CCToastWindow.shared`、`CCAlertWindow.shared` attach 到当前 `UIWindowScene`。
- 当前是纯 SwiftUI `WindowGroup`，需要用 `UIApplicationDelegateAdaptor` + scene 连接（`UIApplicationDelegate.application(_:configurationForConnecting:)` 或 scene delegate）把 `CCToastWindow` / `CCAlertWindow` 挂到 scene 上。
- 保留 `AppDelegate` 现有的 `UNUserNotificationCenter` 代理、`BackgroundTurnRunner`、`CrashDiagnostics`、`Diagnostics` 逻辑，不能因为改窗口层丢掉冷启动通知跳转（`pendingNotificationRoute`）。

### 5.4 呈现层迁移

1. grep 所有 `.sheet(`、`.alert(`、`.confirmationDialog(`、`.popover(`，逐个替换为 `AppHelper.shared.presentSheet(...)` / `showBottomAlert(...)` / `CCToastCenter.shared.show(...)`。
2. 编辑类 sheet 接入 `CCEditSheetContext` 与 `.ccEditSheetDirty`，保证有未保存修改时弹出脏态确认。
3. 原来用 `.sheet(item:)` 的（如设置页 `backupShare` / `diagnosticShare`）改成命令式呈现后，注意同一时间只呈现一个弹层，避免互相覆盖。
4. 错误提示统一走 toast 或 `store.notice` 对应界面可见的呈现方式——**不能出现设置了 `store.notice` 但当前页面看不到**的情况（这是现有已知问题）。
5. 图片/文件选择器按 `presentation.md` 的相册相机标准接入（系统 `PhotosPicker`/`fileImporter` 如果保留，需确认不会与命令式 sheet 冲突）。

### 5.5 界面组件迁移（按页面推进，每步可编译）

顺序建议：`RootView` → `ChatView`（含 `MessageBubble`、输入栏、`MediaViews`）→ `ConversationDrawer` → `SettingsView` → `CapabilitiesView` → `RoutinesView` → `BackendsView` → `ModelManagementView`。

- 颜色：全部改 `Color.cc.*` 语义色，删除/保留 `Theme.swift` 作为兼容垫片均可，但最终页面不得再出现硬编码颜色。
- 字体：只用 `Font.cc.sm(13)` / `base(17)` / `lg(24)`（+Bold），文字统一 `.ccText(font:color:)`。
- 图标：业务图标用 `PikaIcon`（`PikaIcon.Name.*` 常量，防拼错）；系统控件必要的 SF Symbols 可保留。
- 按钮/卡片/列表行/表单/空态/加载/骨架屏用 ChunUI 组件；参考 `examples/`。
- 动效：入场用 `ccReveal` / `ccWaveReveal`，禁止 `repeatForever`；shader 特效必须用 `CCShaders.xxx`，禁止 `ShaderLibrary.xxx`。
- 唯一彩色原则：页面只保留 `Color.cc.primary` 一个彩色，功能色从同轴冷调选。
- 品牌色：沿用现有 `Theme.accent` 作为 `colors.primary`，深浅色都要可读。

### 5.6 测试与文档

- 单测：适配 `Theme` / 视图相关断言；保持 79 个左右单测覆盖不减少。
- UI 测试：8 个用例继续通过；`accessibilityIdentifier` 尽量不改，改了要同步 UI 测试。
- 更新 `CHANGELOG.md`、`设计与项目说明.md`（版本演进 + 已知限制：最低 iOS 18.6、新增 ChunUI/Pow 依赖）、`README.md` 的构建要求（Xcode 版本、iOS 18.6+）。
- 把 `待办与修复清单.md` 中「设置页文字样式统一」按新体系落实（字号以 `Font.cc` 三档为准）。

## 6. 必须保留的功能（验收时逐项确认）

- 聊天：流式输出、Markdown、图片/音频/视频内联渲染（`/v1/media` 鉴权下载、Range）、附件上传、模型切换、重试、停止、审批卡片。
- 会话：本地对话列表、搜索、置顶、草稿、重命名、删除、fork、导出。
- 设置：服务器配置、模型管理、能力页、网关版本、外观（深/浅/跟随系统）、通知与免打扰、备份导入导出、诊断分享。
- 定时任务：列表、编辑（skills、重复次数）、运行历史与事件。
- 后台运行：`/v1/runs` 后台提交、后台 URLSession 续传、本地通知点击跳转。
- 其它：demo 模式（UI 测试用）、崩溃诊断、隐私清单 `PrivacyInfo.xcprivacy`。
- 行为一致性：媒体缓存、鉴权头、超时/错误提示不回归。

## 7. 验收标准

1. `xcodebuild` 在 iOS 18.6 模拟器编译通过，0 error；无新增 warning 泛滥。
2. `unit-tests` 全部通过；`ui-tests` 8 个用例全部通过；`build-ipa` 成功产出未签名 IPA。
3. 真机（iOS 18.6+）安装后走一遍第 6 节清单，重点：聊天收发、媒体内联、设置页、深/浅色切换、通知跳转。
4. 代码中 `grep -rnE "\.sheet\(|\.alert\(|\.confirmationDialog\(" HermesPanel` 无残留（系统必须的除外，需在 PR 说明理由）。
5. 代码中无硬编码颜色（`Color(red:` / `Color(hex:` 除 `Theme` 垫片外），无 `repeatForever`，无 `ShaderLibrary.` 直调。
6. `project.yml` 仅新增 ChunUI 一个包；部署目标为 18.6；README/设计文档已更新。
7. 交付说明列出：改了哪些文件、每个页面迁移到什么组件、测试结果、真机结果、遗留问题。

## 8. 已知坑（务必避开）

- `ChunUI.configure` 必须在任何视图创建之前调用，否则换肤不生效；运行时换肤要重建根视图。
- toast 不显示：没 attach 窗口或 scene 不在 `foregroundActive`。
- 组件文案默认英文：必须用 `CCStrings` 覆写为中文（取消/保存/加载失败/相机权限等）。
- 编辑 sheet 无脏态确认：内容视图缺 `CCEditSheetContext` 或没挂 `.ccEditSheetDirty`。
- shader 黑块：宿主直调 `ShaderLibrary.*` 会黑，必须用 `CCShaders.*`。
- 图标空白：图标名不在 pika 集，用 `PikaIcon.Name.*` 常量。
- SwiftUI 容器（VStack/HStack）上的 `.accessibilityIdentifier` 会覆盖子控件标识，导致 UI 测试找不到元素——标识只加在叶子控件上。
- UI 测试跑在 `macos-15`（arm64），可能因容量排队被取消，重跑 `gh run rerun <id> --failed` 即可，不是代码问题。
- 本机没有 Swift 编译器，只能靠 CI 验证；不要声称“已编译通过”而没有 CI 记录。

## 9. 不做的事

- 不改网关代码与接口。
- 不改服务器配置、不重启网关。
- 不引入除 ChunUI 外的第三方库。
- 不删减现有功能或测试覆盖。
- 不提交密钥、真实域名/IP（仓库内既有 `dl.lcorn.top` 更新源除外）。

## 10. 回滚

改动前打分支；若无法在合理时间内通过 CI，保留原 `Theme.swift` 兼容层并把迁移拆成多个 PR（先依赖+窗口接线，再逐页迁移），不要一次性大爆炸提交。
