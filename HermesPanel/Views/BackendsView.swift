import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ChunUI

/// Multi-server management screen (R-09): drag-to-reorder, per-server default model,
/// swipe edit/delete (blocking active server deletion, choosing whether to keep local
/// history), and JSON export/import without API keys.
struct BackendsView: View {
    @EnvironmentObject private var store: AppStore
    var onBack: () -> Void

    @State private var error: String?
    @State private var showImportPicker = false
    @State private var reordering = false
    @State private var lastProbeAt: Date = .distantPast

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "服务器",
                       leadingTitle: "返回", onLeading: onBack,
                       trailingTitle: reordering ? "完成" : (store.probingBackends ? "检测中…" : "排序"),
                       onTrailing: {
                           withAnimation(CCMotion.reveal) {
                               reordering.toggle()
                           }
                       })

            List {
                if store.backends.isEmpty {
                    Text("还没有保存的服务器")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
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
                                    requestDelete(backend)
                                } label: {
                                    Label("删除", pika: PikaIcon.Name.trash)
                                }
                                Button {
                                    presentEditBackend(backend)
                                } label: {
                                    Label("编辑", pika: PikaIcon.Name.edit)
                                }
                                .tint(Color.cc.primary)
                            }
                    }
                    .onMove { source, destination in
                        store.moveBackends(from: source, to: destination)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    CCNeoButton("添加服务器", variant: .secondary, size: .medium, icon: PikaIcon.Name.plus, fullWidth: true) {
                        presentAddBackend()
                    }
                    .accessibilityIdentifier("servers.add")

                    HStack(spacing: 8) {
                        CCNeoButton("导出配置", variant: .outline, size: .small, fullWidth: true) {
                            if let text = store.exportServerConfigText() {
                                ChunUIBridge.presentShareSheet(items: [text])
                            }
                        }
                        .accessibilityIdentifier("servers.export")

                        CCNeoButton("导入配置", variant: .outline, size: .small, fullWidth: true) {
                            showImportPicker = true
                        }
                        .accessibilityIdentifier("servers.import")

                        CCNeoButton(store.probingBackends ? "检测中" : "测速", variant: .outline, size: .small, fullWidth: true) {
                            await store.probeAllBackends()
                        }
                        .accessibilityIdentifier("servers.probe")
                    }

                    if let error {
                        Text(error)
                            .ccText(font: .cc.sm, color: .cc.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("点一行切换服务器，左滑可编辑或删除，点右上角「排序」可拖拽调整顺序。导出配置包含默认模型与能力开关，不含访问密钥。")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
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
        .background(Color.cc.background)
        .task {
            if Date().timeIntervalSince(lastProbeAt) >= 30 {
                lastProbeAt = Date()
                await store.probeAllBackends()
            }
        }
        .fileImporter(isPresented: $showImportPicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let msg = try store.importServerConfigData(data)
                CCToastCenter.shared.show(.success, msg)
                error = nil
            } catch {
                self.error = "导入服务器配置失败：\(error.localizedDescription)"
            }
        }
    }

    private func presentAddBackend() {
        AppHelper.shared.presentSheet(.form) {
            AddBackendView().environmentObject(store)
        }
    }

    private func presentEditBackend(_ backend: Backend) {
        AppHelper.shared.presentSheet(.form) {
            EditBackendView(backend: backend).environmentObject(store)
        }
    }

    private func requestDelete(_ backend: Backend) {
        if backend.id == store.activeBackendID {
            error = "无法删除当前正在使用的服务器，请先切换到其他服务器"
            return
        }
        AppHelper.shared.showBottomAlert(
            title: "删除服务器「\(backend.name)」？",
            message: "远程服务器数据不受影响；你可以选择是否清理这台服务器在本机的对话存档。",
            actions: [
                CCAlertAction(title: "删除服务器并清理本地历史", role: .destructive) {
                    if let failure = store.deleteBackend(backend.id, deleteLocalHistory: true) {
                        error = failure
                    }
                },
                CCAlertAction(title: "仅移除服务器（保留本地历史）", role: .destructive) {
                    if let failure = store.deleteBackend(backend.id, deleteLocalHistory: false) {
                        error = failure
                    }
                },
                CCAlertAction(title: "取消", role: .secondary)
            ]
        )
    }

    private func row(_ backend: Backend) -> some View {
        let active = backend.id == store.activeBackendID
        let isDefault = backend.id == store.defaultBackendID
        let health = store.backendHealth[backend.id] ?? BackendHealth()
        return HStack(spacing: 4) {
            Button {
                guard !active, !reordering else { return }
                error = nil
                AppHelper.shared.mada(.selection)
                store.switchBackend(backend.id)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if backend.tagColorHex?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                                Circle()
                                    .fill(Theme.tagColor(hex: backend.tagColorHex))
                                    .frame(width: 8, height: 8)
                            }
                            Text(backend.name.isEmpty ? "未命名服务器" : backend.name)
                                .ccText(font: .cc.baseBold, color: .cc.foreground)
                                .lineLimit(1)
                            if isDefault {
                                Text("默认")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.cc.primary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.cc.primary.opacity(0.14)))
                            }
                        }
                        Text(backend.url.isEmpty ? "未连接" : backend.url)
                            .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusColor(health.state))
                                .frame(width: 6, height: 6)
                            Text(health.statusText)
                                .ccText(font: .cc.sm, color: health.state == .offline ? .cc.destructive : .cc.mutedForeground)
                            if let defModel = backend.defaultModelID, !defModel.isEmpty {
                                Text("· 默认模型 \(ModelDisplay.pretty(defModel.components(separatedBy: "|").last ?? defModel))")
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    if active {
                        PikaIcon("check-tick-single", size: 16, color: .cc.primary)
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
                        presentEditBackend(backend)
                    } label: {
                        Label("编辑", pika: PikaIcon.Name.edit)
                    }
                    if !isDefault {
                        Button {
                            store.setDefaultBackend(backend.id)
                        } label: {
                            Label("设为默认", systemImage: "star")
                        }
                    }
                    Button(role: .destructive) {
                        requestDelete(backend)
                    } label: {
                        Label("删除", pika: PikaIcon.Name.trash)
                    }
                } label: {
                    PikaIcon(PikaIcon.Name.more, size: 16, color: .cc.mutedForeground)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, 4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }

    private func statusColor(_ state: BackendHealth.State) -> Color {
        switch state {
        case .online: return Color.cc.success
        case .offline: return Color.cc.destructive
        case .checking: return Color.cc.primary
        case .unknown: return Color.cc.mutedForeground.opacity(0.6)
        }
    }
}

/// Form for adding another gateway with ChunUI CCEditSheetHeader & dirty tracking.
struct AddBackendView: View {
    @EnvironmentObject private var store: AppStore

    @State private var name = ""
    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var busy = false

    private struct Draft: Equatable {
        let name: String
        let address: String
        let token: String
    }

    private var currentDraft: Draft { Draft(name: name, address: address, token: token) }

    var body: some View {
        VStack(spacing: 0) {
            CCEditSheetHeader(title: "添加服务器")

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
                            .ccText(font: .cc.sm, color: .cc.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: {
                        Task { if await performSave() { AppHelper.shared.dismissSheet() } }
                    }) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在连接" : "连接并切换")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("servers.save")

                    Text("连接成功后会自动切换到新服务器；每个服务器的密钥分别存于系统钥匙串。")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .background(Color.cc.background)
        .ccEditSheetDirty(currentDraft, baseline: Draft(name: "", address: "", token: ""))
        .ccEditSheetSave { await performSave() }
    }

    private func performSave() async -> Bool {
        guard !busy else { return false }
        busy = true
        error = nil
        let failure = await store.addBackend(name: name, urlString: address, token: token)
        busy = false
        if let failure {
            error = failure
            return false
        }
        token = ""
        return true
    }
}

/// Edits a saved gateway, including optional per-server default model (R-09).
struct EditBackendView: View {
    @EnvironmentObject private var store: AppStore

    let backend: Backend

    @State private var name: String
    @State private var address: String
    @State private var token = ""
    @State private var selectedDefaultModelID: String
    @State private var selectedTagColorHex: String?
    @State private var error: String?
    @State private var busy = false

    private struct Draft: Equatable {
        let name: String
        let address: String
        let token: String
        let defaultModelID: String
        let tagColorHex: String?
    }

    private let baseline: Draft

    init(backend: Backend) {
        self.backend = backend
        let defModel = backend.defaultModelID ?? ""
        _name = State(initialValue: backend.name)
        _address = State(initialValue: backend.url)
        _selectedDefaultModelID = State(initialValue: defModel)
        _selectedTagColorHex = State(initialValue: backend.tagColorHex)
        self.baseline = Draft(name: backend.name, address: backend.url, token: "", defaultModelID: defModel, tagColorHex: backend.tagColorHex)
    }

    private var currentDraft: Draft {
        Draft(name: name, address: address, token: token, defaultModelID: selectedDefaultModelID, tagColorHex: selectedTagColorHex)
    }

    var body: some View {
        VStack(spacing: 0) {
            CCEditSheetHeader(title: "编辑服务器")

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
                                .ccText(font: .cc.smBold, color: .cc.mutedForeground)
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
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("标签颜色（多服务器区分）")
                            .ccText(font: .cc.smBold, color: .cc.mutedForeground)
                        HStack(spacing: 10) {
                            Button {
                                selectedTagColorHex = nil
                            } label: {
                                Text("无")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(selectedTagColorHex == nil ? Color.cc.primaryForeground : Color.cc.mutedForeground)
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(selectedTagColorHex == nil ? Color.cc.primary : Color.cc.card))
                                    .overlay(Circle().stroke(Color.cc.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            ForEach(Backend.tagColorPalette, id: \.self) { hex in
                                let swatch = Theme.tagColor(hex: hex) ?? Color.cc.primary
                                let isSelected = selectedTagColorHex == hex
                                Button {
                                    selectedTagColorHex = hex
                                } label: {
                                    Circle()
                                        .fill(swatch)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle()
                                                .stroke(Color.cc.foreground, lineWidth: isSelected ? 2.5 : 0)
                                                .padding(-2)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("标签色 \(hex)")
                            }
                        }
                    }

                    if let error {
                        Text(error)
                            .ccText(font: .cc.sm, color: .cc.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button(action: {
                        Task { if await performSave() { AppHelper.shared.dismissSheet() } }
                    }) {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在保存" : "保存")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityIdentifier("server.edit.save")

                    Text("修改地址或密钥时会先验证连接，验证失败不会改动原有配置。")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .background(Color.cc.background)
        .ccEditSheetDirty(currentDraft, baseline: baseline)
        .ccEditSheetSave { await performSave() }
    }

    private func performSave() async -> Bool {
        guard !busy else { return false }
        busy = true
        error = nil
        let failure = await store.updateBackend(backend.id,
                                                name: name,
                                                urlString: address,
                                                token: token)
        busy = false
        if let failure {
            error = failure
            return false
        }
        store.setBackendDefaultModel(selectedDefaultModelID.isEmpty ? nil : selectedDefaultModelID, for: backend.id)
        store.setBackendTagColor(backendID: backend.id, hex: selectedTagColorHex)
        token = ""
        return true
    }
}
