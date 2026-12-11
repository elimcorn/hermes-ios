import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var sidebarVisible = true
    @State private var showSettings = false
    @State private var menu: MenuTarget?
    @State private var frames: [String: CGRect] = [:]
    @State private var pendingDelete: Conversation?
    @State private var pendingRename: Conversation?
    @State private var renameText = ""

    struct MenuTarget: Equatable {
        let conversationID: String
        let midY: CGFloat
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.bg.ignoresSafeArea()

            if store.needsSetup {
                ConnectView(isFirstRun: true)
            } else {
                HStack(spacing: 0) {
                    if sidebarVisible {
                        SidebarView(frames: frames,
                                    onLongPress: { conversation, frame in
                                        menu = MenuTarget(conversationID: conversation.id, midY: frame.midY)
                                    })
                        .transition(.move(edge: .leading))
                    }

                    ChatView(sidebarVisible: $sidebarVisible, showSettings: $showSettings)
                }

                if let menu,
                   let conversation = store.conversations.first(where: { $0.id == menu.conversationID }) {
                    menuLayer(menu: menu, conversation: conversation)
                }
            }
        }
        .preferredColorScheme(store.preferredScheme)
        .onChange(of: scenePhase) { _, phase in
            store.handleScenePhase(phase)
        }
        .coordinateSpace(name: "root")
        .onPreferenceChange(CellFramePreferenceKey.self) { frames = $0 }
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-uiDemoSettings") { showSettings = true }
            if arguments.contains("-uiDemoMenu"), let first = store.activeConversations.first {
                menu = MenuTarget(conversationID: first.id, midY: 150)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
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
        .alert("重命名对话", isPresented: renameBinding) {
            TextField("名称", text: $renameText)
            Button("保存") {
                if let conversation = pendingRename {
                    store.rename(conversation, to: renameText)
                }
                pendingRename = nil
            }
            Button("取消", role: .cancel) { pendingRename = nil }
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { pendingRename != nil }, set: { if !$0 { pendingRename = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func menuLayer(menu: MenuTarget, conversation: Conversation) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture { self.menu = nil }

            ConversationMenuCard(
                onRename: {
                    renameText = conversation.title
                    pendingRename = conversation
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
            .offset(x: Theme.sidebarWidth + 6, y: max(84, menu.midY - 63))
        }
    }
}
