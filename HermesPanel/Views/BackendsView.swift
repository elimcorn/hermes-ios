import SwiftUI
import UIKit

/// Lists every gateway the phone knows about (desktop calls them machines) and lets
/// the user switch, edit, delete, add one or pick the one the app starts on. Each
/// backend keeps its own history, models and key, so switching never mixes servers.
struct BackendsView: View {
    @EnvironmentObject private var store: AppStore
    var onBack: () -> Void

    @State private var showAdd = false
    @State private var editTarget: Backend?
    @State private var deleteTarget: Backend?
    @State private var error: String?
    @State private var showExport = false
    @State private var exportText = ""

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "服务器",
                       leadingTitle: "返回", onLeading: onBack,
                       trailingTitle: store.probingBackends ? "检测中…" : "刷新",
                       onTrailing: {
                           Task { await store.probeAllBackends() }
                       })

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
                        var payload: [String: Any] = [
                            "schemaVersion": 1,
                            "servers": store.backends.map { ["id": $0.id, "name": $0.name, "url": $0.url] }
                        ]
                        if let id = store.defaultBackendID { payload["defaultServerID"] = id }
                        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                           let text = String(data: data, encoding: .utf8) {
                            exportText = text
                            showExport = true
                        }
                    } label: {
                        Text("导出服务器配置（不含密钥）")
                            .font(.body)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("servers.export")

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

                    Text("点一行即可切换；「设为默认」决定下次打开 App 时先用哪台服务器。每个服务器各自保存对话、模型与密钥，删除只清理本机记录。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .padding(14)
            }
            .refreshable {
                await store.probeAllBackends()
            }
        }
        .background(Theme.bg)
        .task {
            await store.probeAllBackends()
        }
        .sheet(isPresented: $showAdd) {
            AddBackendView().environmentObject(store)
        }
        .sheet(item: $editTarget) { backend in
            EditBackendView(backend: backend).environmentObject(store)
        }
        .sheet(isPresented: $showExport) { TextShareSheet(text: exportText) }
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
        let isDefault = backend.id == store.defaultBackendID
        let health = store.backendHealth[backend.id] ?? BackendHealth()
        return HStack(spacing: 4) {
            Button {
                guard !active else { return }
                error = nil
                UISelectionFeedbackGenerator().selectionChanged()
                store.switchBackend(backend.id)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(backend.name.isEmpty ? "未命名服务器" : backend.name)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if isDefault {
                                Text("默认")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                            }
                        }
                        Text(backend.url.isEmpty ? "未连接" : backend.url)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusColor(health.state))
                                .frame(width: 6, height: 6)
                            Text(health.statusText)
                                .font(.system(size: 11))
                                .foregroundStyle(health.state == .offline ? Theme.danger : Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if active {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .padding(.leading, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 68)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("server.\(backend.id)")

            Menu {
                Button {
                    editTarget = backend
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                if !isDefault {
                    Button {
                        store.setDefaultBackend(backend.id)
                    } label: {
                        Label("设为默认", systemImage: "star")
                    }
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

    private func statusColor(_ state: BackendHealth.State) -> Color {
        switch state {
        case .online: return Theme.online
        case .offline: return Theme.danger
        case .checking: return Theme.accent
        case .unknown: return Theme.textSecondary.opacity(0.6)
        }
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

/// Edits a saved gateway. The key field stays empty and keeps the stored key unless
/// the user types a new one, so renaming never requires re-entering the secret.
struct EditBackendView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let backend: Backend

    @State private var name: String
    @State private var address: String
    @State private var token = ""
    @State private var error: String?
    @State private var busy = false

    init(backend: Backend) {
        self.backend = backend
        _name = State(initialValue: backend.name)
        _address = State(initialValue: backend.url)
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "编辑服务器", leadingTitle: "取消", onLeading: { dismiss() })

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DarkField(title: "名称", placeholder: "例如：家里的 VPS", text: $name)
                    DarkField(title: "API 地址",
                              placeholder: "https://api.example.com:8443",
                              text: $address,
                              keyboard: .URL)
                    DarkField(title: "访问密钥",
                              placeholder: "留空则保持原密钥",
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
                            Text(busy ? "正在保存" : "保存")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("server.edit.save")

                    Text("修改地址或密钥时会先验证连接，验证失败不会改动原有配置。")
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
            let failure = await store.updateBackend(backend.id,
                                                    name: name,
                                                    urlString: address,
                                                    token: token)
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
