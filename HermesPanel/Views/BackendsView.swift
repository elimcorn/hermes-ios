import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Multi-server management screen (R-09): drag-to-reorder, per-server default model,
/// swipe edit/delete (blocking active server deletion, choosing whether to keep local
/// history), and JSON export/import without API keys.
struct BackendsView: View {
    @EnvironmentObject private var store: AppStore
    var onBack: () -> Void

    @State private var showAdd = false
    @State private var editTarget: Backend?
    @State private var deleteTarget: Backend?
    @State private var error: String?
    @State private var showExport = false
    @State private var exportText = ""
    @State private var showImportPicker = false
    @State private var reordering = false

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "服务器",
                       leadingTitle: "返回", onLeading: onBack,
                       trailingTitle: reordering ? "完成" : (store.probingBackends ? "检测中…" : "排序"),
                       onTrailing: {
                           withAnimation(.easeInOut(duration: 0.16)) {
                               reordering.toggle()
                           }
                       })

            List {
                if store.backends.isEmpty {
                    Text("还没有保存的服务器")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(store.backends) { backend in
                        row(backend)
                            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    if backend.id == store.activeBackendID {
                                        error = "无法删除当前正在使用的服务器，请先切换到其他服务器"
                                    } else {
                                        deleteTarget = backend
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    editTarget = backend
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .tint(Theme.accent)
                            }
                    }
                    .onMove { source, destination in
                        store.moveBackends(from: source, to: destination)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        showAdd = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                            Text("添加服务器")
                                .font(.body.weight(.medium))
                        }
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("servers.add")

                    HStack(spacing: 8) {
                        Button {
                            if let text = store.exportServerConfigText() {
                                exportText = text
                                showExport = true
                            }
                        } label: {
                            Text("导出配置")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("servers.export")

                        Button {
                            showImportPicker = true
                        } label: {
                            Text("导入配置")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("servers.import")

                        Button {
                            Task { await store.probeAllBackends() }
                        } label: {
                            Text(store.probingBackends ? "检测中" : "测速")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("servers.probe")
                    }

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("点一行切换服务器，左滑可编辑或删除，点右上角「排序」可拖拽调整顺序。导出配置包含默认模型与能力开关，不含访问密钥。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 20, trailing: 14))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(reordering ? .active : .inactive))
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
        .fileImporter(isPresented: $showImportPicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let msg = try store.importServerConfigData(data)
                store.notice = msg
                error = nil
            } catch {
                self.error = "导入服务器配置失败：\(error.localizedDescription)"
            }
        }
        .confirmationDialog("删除服务器「\(deleteTarget?.name ?? "")」？",
                            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
                            titleVisibility: .visible) {
            Button("删除服务器并清理本地历史", role: .destructive) {
                if let target = deleteTarget, let failure = store.deleteBackend(target.id, deleteLocalHistory: true) {
                    error = failure
                }
                deleteTarget = nil
            }
            Button("仅移除服务器（保留本地历史）", role: .destructive) {
                if let target = deleteTarget, let failure = store.deleteBackend(target.id, deleteLocalHistory: false) {
                    error = failure
                }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("远程服务器数据不受影响；你可以选择是否清理这台服务器在本机的对话存档。")
        }
    }

    private func row(_ backend: Backend) -> some View {
        let active = backend.id == store.activeBackendID
        let isDefault = backend.id == store.defaultBackendID
        let health = store.backendHealth[backend.id] ?? BackendHealth()
        return HStack(spacing: 4) {
            Button {
                guard !active, !reordering else { return }
                error = nil
                UISelectionFeedbackGenerator().selectionChanged()
                store.switchBackend(backend.id)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(backend.name.isEmpty ? "未命名服务器" : backend.name)
                                .font(.body.weight(.medium))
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
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusColor(health.state))
                                .frame(width: 6, height: 6)
                            Text(health.statusText)
                                .font(.system(size: 11))
                                .foregroundStyle(health.state == .offline ? Theme.danger : Theme.textSecondary)
                            if let defModel = backend.defaultModelID, !defModel.isEmpty {
                                Text("· 默认模型 \(ModelDisplay.pretty(defModel.components(separatedBy: "|").last ?? defModel))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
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

            if !reordering {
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
                        if active {
                            error = "无法删除当前正在使用的服务器，请先切换到其他服务器"
                        } else {
                            deleteTarget = backend
                        }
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

/// Edits a saved gateway, including optional per-server default model (R-09).
struct EditBackendView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let backend: Backend

    @State private var name: String
    @State private var address: String
    @State private var token = ""
    @State private var selectedDefaultModelID: String
    @State private var error: String?
    @State private var busy = false

    init(backend: Backend) {
        self.backend = backend
        _name = State(initialValue: backend.name)
        _address = State(initialValue: backend.url)
        _selectedDefaultModelID = State(initialValue: backend.defaultModelID ?? "")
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

                    if !store.models.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("此服务器默认模型")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                            Picker("默认模型", selection: $selectedDefaultModelID) {
                                Text("跟随全局默认").tag("")
                                ForEach(store.models) { model in
                                    Text(model.label).tag(model.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                        }
                    }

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
            store.setBackendDefaultModel(selectedDefaultModelID.isEmpty ? nil : selectedDefaultModelID, for: backend.id)
            token = ""
            dismiss()
        }
    }
}
