import SwiftUI
import UIKit
import ChunUI

/// Central bootstrap and presentation bridge for ChunUI.
/// Configures brand palette, Chinese copy, toast/alert windows,
/// compact text-input prompts, and UIKit share sheets.
@MainActor
enum ChunUIBridge {
    private static var configured = false

    static func configure(oledBlack: Bool = false) {
        var colors = CCColors.default
        colors.primary = Theme.brandAccent
        colors.ring = Theme.brandAccent
        if oledBlack {
            colors.background = .black
            colors.sidebarBg = .black
            colors.panel = Color(hex: 0x0A0A0A)
            colors.card = Color(hex: 0x111111)
        }

        var strings = CCStrings()
        strings.cancel = "取消"
        strings.confirm = "确定"
        strings.done = "完成"
        strings.save = "保存"
        strings.discard = "放弃更改"
        strings.retry = "重试"
        strings.loading = "加载中…"
        strings.loadFailed = "加载失败"
        strings.empty = "暂无内容"
        strings.loadingMore = "正在加载更多…"
        strings.noMoreData = "没有更多了"
        strings.loadMore = "加载更多"
        strings.pageLoadFailed = "页面加载失败"
        strings.cameraPermissionTitle = "需要相机权限"
        strings.cameraPermissionSubtitle = "请前往系统设置允许 Hermes 面板访问相机"
        strings.openSettings = "前往设置"
        strings.appName = "Hermes 面板"
        strings.unsavedTitle = "有未保存的更改"
        strings.unsavedMessage = "现在离开将丢失刚刚的修改。"
        strings.keepEditing = "继续编辑"

        ChunUI.configure(colors: colors, strings: strings)
        AppHelper.toastRouteResolver = { .capsule }
        configured = true
    }

    static func ensureConfigured() {
        if !configured {
            configure()
        }
    }

    static func attachWindows(to scene: UIWindowScene) {
        ensureConfigured()
        CCToastWindow.shared.attach(to: scene)
        CCAlertWindow.shared.attach(to: scene)
    }

    static func attachActiveSceneIfNeeded() {
        ensureConfigured()
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else {
            return
        }
        CCToastWindow.shared.attach(to: scene)
        CCAlertWindow.shared.attach(to: scene)
    }

    /// Presents a system share sheet imperatively without SwiftUI `.sheet(...)`.
    static func presentShareSheet(items: [Any]) {
        guard !items.isEmpty else { return }
        AppHelper.shared.dismissKeyboard()
        guard let presenter = AppHelper.shared.topMostViewController() else { return }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }

    /// Presents a compact ChunUI sheet with a single text input (replaces `.alert` with `TextField`).
    static func presentTextPrompt(
        title: String,
        message: String? = nil,
        placeholder: String,
        initialText: String = "",
        confirmTitle: String = "保存",
        onConfirm: @escaping @MainActor (String) -> Void
    ) {
        AppHelper.shared.presentSheet(.compact(248)) {
            CCTextPromptSheet(
                title: title,
                message: message,
                placeholder: placeholder,
                initialText: initialText,
                confirmTitle: confirmTitle,
                onConfirm: onConfirm
            )
        }
    }
}

private struct CCTextPromptSheet: View {
    let title: String
    let message: String?
    let placeholder: String
    let confirmTitle: String
    let onConfirm: @MainActor (String) -> Void

    @State private var text: String
    @FocusState private var focused: Bool

    init(
        title: String,
        message: String?,
        placeholder: String,
        initialText: String,
        confirmTitle: String,
        onConfirm: @escaping @MainActor (String) -> Void
    ) {
        self.title = title
        self.message = message
        self.placeholder = placeholder
        self.confirmTitle = confirmTitle
        self.onConfirm = onConfirm
        self._text = State(initialValue: initialText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .ccText(font: .cc.baseBold, color: .cc.foreground)

            if let message, !message.isEmpty {
                Text(message)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
            }

            TextField(placeholder, text: $text)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .tint(Color.cc.primary)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.cc.input)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.cc.border, lineWidth: 1)
                )
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { submit() }

            HStack(spacing: 10) {
                CCNeoButton("取消", variant: .outline, size: .medium, fullWidth: true) {
                    AppHelper.shared.dismissSheet()
                }
                CCNeoButton(
                    confirmTitle,
                    variant: .primary,
                    size: .medium,
                    fullWidth: true,
                    disabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    submit()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.cc.background.ignoresSafeArea())
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                focused = true
            }
        }
    }

    private func submit() {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        AppHelper.shared.dismissSheet()
        onConfirm(value)
    }
}
