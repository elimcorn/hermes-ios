import SwiftUI
import UIKit
import ChunUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var appLock = AppLockManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// On iPad (regular width) the drawer stays pinned beside the chat.
    private var isSplitLayout: Bool { sizeClass == .regular }

    @State private var drawerOpen = false
    @State private var showSettings = false
    @State private var settingsPresented = false
    @State private var menu: MenuTarget?
    @State private var frames: [String: CGRect] = [:]

    struct MenuTarget: Equatable {
        let conversationID: String
        let anchor: CGRect
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.cc.background.ignoresSafeArea()

                if store.needsSetup {
                    ConnectView(isFirstRun: true)
                } else if isSplitLayout {
                    HStack(spacing: 0) {
                        ConversationDrawer(width: Theme.drawerWidth,
                                           frames: frames,
                                           onSelect: { id in
                                               Keyboard.dismiss()
                                               store.select(id)
                                           },
                                           onSelectSearchHit: { hit in
                                               Keyboard.dismiss()
                                               store.openSearchHit(hit)
                                           },
                                           onNew: {
                                               Keyboard.dismiss()
                                               store.startNewConversation()
                                           },
                                           onLongPress: { conversation, frame in
                                               menu = MenuTarget(conversationID: conversation.id, anchor: frame)
                                           },
                                           onOpenServer: { session in
                                               Keyboard.dismiss()
                                               Task { await store.openServerSession(session) }
                                           },
                                           onForkServer: { session in
                                               Keyboard.dismiss()
                                               Task { await store.forkServerSession(sessionID: session.id) }
                                           },
                                           onOpenSettings: {
                                               Keyboard.dismiss()
                                               showSettings = true
                                           })
                        ChatView(drawerOpen: $drawerOpen,
                                 showSettings: $showSettings,
                                 viewportHeight: geo.size.height,
                                 viewportWidth: geo.size.width,
                                 showsDrawerButton: false)
                    }

                    if let menu,
                       let conversation = store.conversations.first(where: { $0.id == menu.conversationID }) {
                        menuLayer(menu: menu, conversation: conversation, size: geo.size)
                    }
                } else {
                    ChatView(drawerOpen: $drawerOpen,
                             showSettings: $showSettings,
                             viewportHeight: geo.size.height,
                             viewportWidth: geo.size.width)

                    if drawerOpen {
                        drawerLayer(size: geo.size)
                    }

                    if let menu,
                       let conversation = store.conversations.first(where: { $0.id == menu.conversationID }) {
                        menuLayer(menu: menu, conversation: conversation, size: geo.size)
                    }
                }
            }
            .coordinateSpace(name: "root")
            .animation(CCMotion.reveal, value: drawerOpen)
        }
        .onChange(of: store.appearance) { _, value in
            Self.applyWindowAppearance(value)
        }
        .onChange(of: showSettings) { _, wantOpen in
            if wantOpen {
                presentSettingsSheet()
            } else if settingsPresented {
                settingsPresented = false
                AppHelper.shared.dismissSheet()
            }
        }
        .onChange(of: store.notice) { _, notice in
            guard let notice, !notice.isEmpty else { return }
            CCToastCenter.shared.show(.info, notice)
        }
        .onChange(of: store.recoveryAlert) { _, message in
            guard let message, !message.isEmpty else { return }
            presentRecoveryAlert(message)
        }
        .onChange(of: store.notificationRouteNonce) { _, _ in
            drawerOpen = false
            showSettings = false
            menu = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ChunUIBridge.attachActiveSceneIfNeeded()
                Self.applyWindowAppearance(store.appearance)
            }
            store.handleScenePhase(phase)
            switch phase {
            case .active: appLock.handleScenePhase("active")
            case .inactive: appLock.handleScenePhase("inactive")
            case .background: appLock.handleScenePhase("background")
            @unknown default: break
            }
        }
        .overlay {
            if appLock.privacyShieldVisible || appLock.isLocked {
                appLockOverlay
            }
        }
        .onPreferenceChange(CellFramePreferenceKey.self) { frames = $0 }
        .onAppear {
            ChunUIBridge.attachActiveSceneIfNeeded()
            Self.applyWindowAppearance(store.appearance)
            if let recovery = store.recoveryAlert, !recovery.isEmpty {
                presentRecoveryAlert(recovery)
            }
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-uiDemoSettings") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    showSettings = true
                }
            }
            if arguments.contains("-uiDemoDrawer") { drawerOpen = true }
            if arguments.contains("-uiDemoMenu") {
                drawerOpen = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    guard let first = store.activeConversations.first else { return }
                    menu = MenuTarget(conversationID: first.id,
                                      anchor: CGRect(x: 0, y: 150, width: 280, height: 42))
                }
            }
        }
    }

    private var appLockOverlay: some View {
        ZStack {
            Color.cc.background.ignoresSafeArea()
            VStack(spacing: 16) {
                AvatarView(size: 56, isStreaming: false)
                Text("Hermes Panel 已锁定")
                    .ccText(font: .cc.lgBold, color: .cc.foreground)
                if let err = appLock.authError, !err.isEmpty {
                    Text(err)
                        .ccText(font: .cc.sm, color: .cc.destructive)
                }
                if !appLock.privacyShieldVisible {
                    Button {
                        Task { await appLock.unlock() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "lock.open.fill")
                                .font(.system(size: 14, weight: .semibold))
                            Text(appLock.authenticating ? "验证中…" : "使用 \(appLock.biometricLabel) 解锁")
                                .ccText(font: .cc.baseBold, color: .cc.primaryForeground)
                        }
                        .padding(.horizontal, 20)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.cc.primary))
                    }
                    .buttonStyle(.plain)
                    .disabled(appLock.authenticating)
                    .accessibilityIdentifier("applock.unlock")
                }
            }
            .padding(24)
        }
    }

    private func presentSettingsSheet() {
        guard !settingsPresented else { return }
        settingsPresented = true
        AppHelper.shared.presentSheet(
            .sheet,
            onDismiss: {
                settingsPresented = false
                showSettings = false
            },
            onPresent: { _ in
                Self.applyWindowAppearance(store.appearance)
            }
        ) {
            SettingsView()
                .environmentObject(store)
        }
    }

    private func presentRecoveryAlert(_ message: String) {
        AppHelper.shared.showBottomAlert(
            title: "本地存档已备份",
            message: message,
            actions: [
                CCAlertAction(title: "知道了", role: .default) {
                    store.recoveryAlert = nil
                }
            ]
        )
    }

    /// Appearance changes are driven solely by window-level `overrideUserInterfaceStyle`
    /// across all windows (including ChunUI Toast & BottomAlert overlay windows).
    static func applyWindowAppearance(_ appearance: AppAppearance) {
        ChunUIBridge.configure(oledBlack: appearance == .oledBlack)
        let style: UIUserInterfaceStyle
        switch appearance {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark, .oledBlack: style = .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
                applyStyle(style, to: window.rootViewController)
            }
        }
    }

    private static func applyStyle(_ style: UIUserInterfaceStyle, to controller: UIViewController?) {
        guard let controller else { return }
        controller.overrideUserInterfaceStyle = style
        controller.setNeedsStatusBarAppearanceUpdate()
        if let presented = controller.presentedViewController {
            applyStyle(style, to: presented)
        }
    }

    // MARK: - Drawer

    private func drawerLayer(size: CGSize) -> some View {
        let width = min(Theme.drawerWidth, size.width * 0.82)
        return ZStack(alignment: .topLeading) {
            Color.cc.overlay
                .ignoresSafeArea()
                .onTapGesture { drawerOpen = false }
                .transition(.opacity)

            ConversationDrawer(width: width,
                               frames: frames,
                               onSelect: { id in
                                   Keyboard.dismiss()
                                   store.select(id)
                                   drawerOpen = false
                               },
                               onSelectSearchHit: { hit in
                                   Keyboard.dismiss()
                                   store.openSearchHit(hit)
                                   drawerOpen = false
                               },
                               onNew: {
                                   Keyboard.dismiss()
                                   store.startNewConversation()
                                   drawerOpen = false
                               },
                               onLongPress: { conversation, frame in
                                   menu = MenuTarget(conversationID: conversation.id, anchor: frame)
                               },
                               onOpenServer: { session in
                                   Keyboard.dismiss()
                                   drawerOpen = false
                                   Task { await store.openServerSession(session) }
                               },
                               onForkServer: { session in
                                   Keyboard.dismiss()
                                   drawerOpen = false
                                   Task { await store.forkServerSession(sessionID: session.id) }
                               },
                               onOpenSettings: {
                                   Keyboard.dismiss()
                                   drawerOpen = false
                                   showSettings = true
                               })
                .transition(.move(edge: .leading))
        }
    }

    // MARK: - Long-press menu

    private func menuLayer(menu: MenuTarget, conversation: Conversation, size: CGSize) -> some View {
        let cardWidth: CGFloat = 156
        let cardHeight: CGFloat = 224
        let drawerWidth = min(Theme.drawerWidth, size.width * 0.82)
        let outside = drawerWidth + 10
        let inside = max(8, drawerWidth - cardWidth - 12)
        let x = outside + cardWidth + 8 <= size.width ? outside : inside
        let rawY = menu.anchor.midY - cardHeight / 2
        let y = min(max(rawY, 8), max(size.height - cardHeight - 8, 8))

        return ZStack(alignment: .topLeading) {
            Color.cc.overlay.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { self.menu = nil }

            ConversationMenuCard(
                isPinned: conversation.isPinned,
                onTogglePin: {
                    store.togglePin(conversation)
                    self.menu = nil
                },
                isMuted: conversation.isMuted,
                onToggleMute: {
                    store.toggleMuteNotifications(conversation)
                    self.menu = nil
                },
                onRename: {
                    self.menu = nil
                    ChunUIBridge.presentTextPrompt(
                        title: "重命名对话",
                        placeholder: "对话标题",
                        initialText: conversation.title,
                        confirmTitle: "保存"
                    ) { title in
                        store.rename(conversation, title: title)
                    }
                },
                onDelete: {
                    self.menu = nil
                    AppHelper.shared.showBottomAlert(
                        title: "删除这个对话？",
                        message: "删除后无法恢复。",
                        actions: [
                            CCAlertAction(title: "删除", role: .destructive) {
                                store.delete(conversation)
                            }
                        ]
                    )
                },
                onArchive: {
                    store.archive(conversation)
                    self.menu = nil
                }
            )
            .offset(x: x, y: y)
            .transition(.opacity)
        }
    }
}
