import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// On iPad (regular width) the drawer stays pinned beside the chat.
    private var isSplitLayout: Bool { sizeClass == .regular }

    @State private var drawerOpen = false
    @State private var showSettings = false
    @State private var menu: MenuTarget?
    @State private var frames: [String: CGRect] = [:]
    @State private var pendingDelete: Conversation?
    @State private var renameTarget: Conversation?
    @State private var renameText = ""

    struct MenuTarget: Equatable {
        let conversationID: String
        let anchor: CGRect
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.bg.ignoresSafeArea()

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
            .animation(.easeOut(duration: 0.22), value: drawerOpen)
        }
        .onChange(of: store.appearance) { _, value in
            Self.applyWindowAppearance(value)
        }
        .onChange(of: showSettings) { _, _ in
            Self.applyWindowAppearance(store.appearance)
        }
        .onChange(of: store.notificationRouteNonce) { _, _ in
            drawerOpen = false
            showSettings = false
            menu = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Self.applyWindowAppearance(store.appearance)
            }
            store.handleScenePhase(phase)
        }
        .onPreferenceChange(CellFramePreferenceKey.self) { frames = $0 }
        .onAppear {
            Self.applyWindowAppearance(store.appearance)
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-uiDemoSettings") { showSettings = true }
            if arguments.contains("-uiDemoDrawer") { drawerOpen = true }
            if arguments.contains("-uiDemoMenu") {
                drawerOpen = true
                // Rows have no measured frame yet on first appearance; a stable
                // placeholder anchor keeps the screenshot deterministic.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    guard let first = store.activeConversations.first else { return }
                    menu = MenuTarget(conversationID: first.id,
                                      anchor: CGRect(x: 0, y: 150, width: 280, height: 42))
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
        }
        .alert("重命名对话", isPresented: renameBinding) {
            TextField("对话标题", text: $renameText)
            Button("保存") {
                guard let target = renameTarget else { return }
                let title = renameText
                renameTarget = nil
                store.rename(target, title: title)
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        }
        .alert("删除这个对话？", isPresented: deleteBinding) {
            Button("删除", role: .destructive) {
                if let conversation = pendingDelete { store.delete(conversation) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后无法恢复。")
        }
        .alert("本地存档已备份", isPresented: recoveryBinding) {
            Button("知道了", role: .cancel) { store.recoveryAlert = nil }
        } message: {
            Text(store.recoveryAlert ?? "")
        }
    }

    /// Appearance changes are driven solely by window-level `overrideUserInterfaceStyle`
    /// (avoiding conflicts with SwiftUI's `.preferredColorScheme` on sheets and when
    /// returning to `.system`), plus keyboard appearance sync.
    static func applyWindowAppearance(_ appearance: AppAppearance) {
        let style: UIUserInterfaceStyle
        switch appearance {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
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

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var recoveryBinding: Binding<Bool> {
        Binding(get: { store.recoveryAlert != nil }, set: { if !$0 { store.recoveryAlert = nil } })
    }

    // MARK: - Drawer

    private func drawerLayer(size: CGSize) -> some View {
        let width = min(Theme.drawerWidth, size.width * 0.82)
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.42)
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
                               })
                .transition(.move(edge: .leading))
        }
    }

    // MARK: - Long-press menu

    private func menuLayer(menu: MenuTarget, conversation: Conversation, size: CGSize) -> some View {
        let cardWidth: CGFloat = 150
        let cardHeight: CGFloat = 180
        let drawerWidth = min(Theme.drawerWidth, size.width * 0.82)
        // Sit beside the drawer when there is room, otherwise overlap the list so
        // the card is never clipped by the screen edge.
        let outside = drawerWidth + 10
        let inside = max(8, drawerWidth - cardWidth - 12)
        let x = outside + cardWidth + 8 <= size.width ? outside : inside
        let rawY = menu.anchor.midY - cardHeight / 2
        let y = min(max(rawY, 8), max(size.height - cardHeight - 8, 8))

        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
                .onTapGesture { self.menu = nil }

            ConversationMenuCard(
                isPinned: conversation.isPinned,
                onTogglePin: {
                    store.togglePin(conversation)
                    self.menu = nil
                },
                onRename: {
                    renameTarget = conversation
                    renameText = conversation.title
                    self.menu = nil
                },
                onDelete: {
                    pendingDelete = conversation
                    self.menu = nil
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
