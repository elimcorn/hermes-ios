import SwiftUI
import UIKit

/// Lists every gateway the phone knows about (desktop calls them machines) and lets
/// the user switch, rename, delete or add one. Each backend keeps its own history,
/// models and key, so switching never mixes two servers.
struct BackendsView: View {
    @EnvironmentObject private var store: AppStore
    var onBack: () -> Void

    @State private var showAdd = false
    @State private var renameTarget: Backend?
    @State private var renameText = ""
    @State private var deleteTarget: Backend?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "服务器", leadingTitle: "返回", onLeading: onBack)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if store.backends.isEmpty {
                        Text("还没有保存的服务器")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    }

                    ForEach(store.backends) { backend in
                        row(backend)
                    }

                    Button {
                        showAdd = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                            Text("添加服务器")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card.opacity(0.6)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("servers.add")
                    .padding(.top, 4)

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("每个服务器各自保存对话、模型与密钥，切换后互不影响；删除只清理本机记录。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .padding(14)
            }
        }
        .background(Theme.bg)
        .sheet(isPresented: $showAdd) {
            AddBackendView().environmentObject(store)
        }
        .alert("重命名服务器", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget {
                    store.renameBackend(target.id, name: renameText)
                }
                renameTarget = nil
            }
        }
        .alert("删除服务器", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                if let target = deleteTarget, let failure = store.deleteBackend(target.id) {
                    error = failure
                }
                deleteTarget = nil
            }
        } message: {
            Text("这台服务器在本机的对话记录与密钥会被删除，服务器上的数据不受影响。")
        }
    }

    private func row(_ backend: Backend) -> some View {
        let active = backend.id == store.activeBackendID
        return HStack(spacing: 4) {
            Button {
                guard !active else { return }
                error = nil
                UISelectionFeedbackGenerator().selectionChanged()
                store.switchBackend(backend.id)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(backend.name.isEmpty ? "未命名服务器" : backend.name)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(backend.url.isEmpty ? "未连接" : backend.url)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if active {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .padding(.leading, 14)
                .frame(height: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("server.\(backend.id)")

            Menu {
                Button {
                    renameText = backend.name
                    renameTarget = backend
                } label: {
                    Label("重命名", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    deleteTarget = backend
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 4)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
    }
}

/// Form for adding another gateway. The connection is validated before the entry is
/// stored, so a typo never leaves an unreachable backend in the list.
struct AddBackendView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "添加服务器", leadingTitle: "取消", onLeading: { dismiss() })

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DarkField(title: "名称（可选）",
                              placeholder: "例如：家里的 VPS",
                              text: $name)
                    DarkField(title: "API 地址",
                              placeholder: "https://api.example.com:8443",
                              text: $address,
                              keyboard: .URL)
                    DarkField(title: "访问密钥",
                              placeholder: "Bearer 密钥",
                              text: $token,
                              secure: true)

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: save) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在连接" : "连接并切换")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("servers.save")

                    Text("连接成功后会自动切换到新服务器；每个服务器的密钥分别存于系统钥匙串。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .background(Theme.bg)
    }

    private func save() {
        busy = true
        error = nil
        Task { @MainActor in
            let failure = await store.addBackend(name: name, urlString: address, token: token)
            busy = false
            if let failure {
                error = failure
                return
            }
            token = ""
            dismiss()
        }
    }
}
