import SwiftUI
import ChunUI

/// MCP servers list & CRUD management (N-03 / N-12 / N-15 / N-16).
/// Write controls (create / edit / toggle / delete) are gated by `gatewayCapabilities.mcpWrite`.
/// Never displays or logs environment variable or header secret values.
struct MCPServersView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    private var canWrite: Bool {
        store.gatewayCapabilities.mcpWrite
    }

    private var canProbe: Bool {
        store.gatewayCapabilities.mcpProbe
    }

    @State private var expandedProbeTools: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = store.mcpServersError {
                        errorBanner(error)
                    }

                    if store.mcpServersLoading && !store.mcpServersLoaded {
                        loadingCard
                    } else if store.mcpServers.isEmpty {
                        emptyCard
                    } else {
                        CCFormSection(canWrite ? "已配置的 MCP 服务器" : "已配置的 MCP 服务器（只读）") {
                            ForEach(Array(store.mcpServers.enumerated()), id: \.element.id) { index, server in
                                serverRow(server, isLast: index == store.mcpServers.count - 1)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .refreshable {
                await store.refreshMCPServers(force: true)
            }
            .accessibilityIdentifier("mcp.list")
        }
        .background(Color.cc.background.ignoresSafeArea())
        .task {
            await store.refreshMCPServers()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        ZStack {
            Text("MCP 服务器")
                .ccText(font: .cc.baseBold, color: .cc.foreground)

            HStack {
                Button(action: onBack) {
                    Text("返回")
                        .ccText(font: .cc.base, color: .cc.primary)
                }
                .buttonStyle(.plain)

                Spacer()

                if canWrite {
                    Button {
                        presentEditor(existing: nil)
                    } label: {
                        PikaIcon(PikaIcon.Name.plus, size: 18, color: .cc.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.mcpServersSaving)
                    .accessibilityIdentifier("mcp.add")
                    .accessibilityLabel("新建 MCP 服务器")
                } else {
                    Button {
                        Task { await store.refreshMCPServers(force: true) }
                    } label: {
                        Text(store.mcpServersLoading ? "刷新中…" : "刷新")
                            .ccText(font: .cc.base, color: .cc.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.mcpServersLoading)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color.cc.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.cc.border).frame(height: 1)
        }
    }

    // MARK: - Row

    private func serverRow(_ server: MCPServerInfo, isLast: Bool) -> some View {
        let conn = server.connectionSummary
        let isToggling = store.mcpTogglingNames.contains(server.name)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(server.enabled ? Color.cc.primary : Color.cc.mutedForeground)
                    .frame(width: 24, height: 24)

                Text(server.name)
                    .ccText(font: .cc.baseBold, color: .cc.foreground)
                    .lineLimit(1)

                badge(server.transport.uppercased(), fg: .cc.mutedForeground, bg: Color.cc.muted)

                Spacer(minLength: 6)

                if canWrite {
                    if isToggling {
                        ProgressView().controlSize(.small)
                    } else {
                        Toggle("", isOn: Binding(
                            get: { server.enabled },
                            set: { newValue in
                                Task {
                                    if let err = await store.toggleMCPServer(name: server.name, enabled: newValue) {
                                        CCToastCenter.shared.show(.error, err)
                                    } else {
                                        CCToastCenter.shared.show(.success, newValue ? "已启用 \(server.name)" : "已禁用 \(server.name)")
                                    }
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(Color.cc.primary)
                        .disabled(store.mcpServersSaving)
                        .accessibilityIdentifier("mcp.toggle.\(server.name)")
                        .accessibilityLabel(server.enabled ? "禁用 \(server.name)" : "启用 \(server.name)")
                    }
                } else {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(server.enabled ? Color.cc.success : Color.cc.mutedForeground.opacity(0.45))
                            .frame(width: 7, height: 7)
                        Text(server.enabled ? "已启用" : "已禁用")
                            .ccText(font: .cc.sm, color: server.enabled ? .cc.success : .cc.mutedForeground)
                        if server.enabledOverride != nil {
                            badge("手动", fg: .cc.mutedForeground, bg: Color.cc.muted)
                        }
                    }
                }
            }

            Text(conn.text)
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                .lineLimit(1)
                .truncationMode(conn.isURL ? .middle : .tail)
                .padding(.leading, 32)

            if server.hasEnv || server.hasHeaders || server.toolsFilterSummary != nil || (canWrite && server.enabledOverride != nil) {
                HStack(spacing: 6) {
                    if canWrite && server.enabledOverride != nil {
                        badge("手动", fg: .cc.mutedForeground, bg: Color.cc.muted)
                    }
                    if server.hasEnv {
                        badge("含环境变量", fg: .cc.mutedForeground, bg: Color.cc.muted)
                    }
                    if server.hasHeaders {
                        badge("含请求头", fg: .cc.mutedForeground, bg: Color.cc.muted)
                    }
                    if let summary = server.toolsFilterSummary {
                        Text(summary)
                            .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 32)
            }

            if canWrite || canProbe {
                let isProbing = store.mcpProbingNames.contains(server.name)
                HStack(spacing: 16) {
                    if canProbe {
                        Button {
                            Task {
                                if let err = await store.probeMCPServer(name: server.name) {
                                    CCToastCenter.shared.show(.error, err)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if isProbing {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.cc.primary)
                                }
                                Text(isProbing ? "探测中…" : "测试连接")
                                    .ccText(font: .cc.sm, color: .cc.primary)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isProbing || store.mcpServersSaving)
                        .accessibilityIdentifier("mcp.probe.\(server.name)")
                    }

                    if canWrite {
                        Button {
                            presentEditor(existing: server)
                        } label: {
                            HStack(spacing: 4) {
                                PikaIcon(PikaIcon.Name.edit, size: 13, color: .cc.mutedForeground)
                                Text("编辑")
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(store.mcpServersSaving || isToggling)
                        .accessibilityIdentifier("mcp.edit.\(server.name)")

                        Button {
                            confirmDelete(server)
                        } label: {
                            HStack(spacing: 4) {
                                PikaIcon(PikaIcon.Name.trash, size: 13, color: .cc.destructive)
                                Text("删除")
                                    .ccText(font: .cc.sm, color: .cc.destructive)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(store.mcpServersSaving || isToggling)
                        .accessibilityIdentifier("mcp.delete.\(server.name)")
                    }

                    Spacer(minLength: 0)
                }
                .padding(.leading, 32)
                .padding(.top, 2)
            }

            if let probe = store.mcpProbeResults[server.name] {
                probeResultCard(probe)
                    .padding(.leading, 32)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 52, alignment: .leading)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(Color.cc.border)
                    .frame(height: 0.5)
                    .padding(.leading, 48)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mcp.row.\(server.name)")
    }

    // MARK: - Actions (N-15 / N-16)

    private func presentEditor(existing: MCPServerInfo?) {
        AppHelper.shared.presentSheet(.sheet) {
            MCPServerEditorSheet(
                existing: existing,
                onCreate: { req in
                    let err = await store.createMCPServer(req)
                    if err == nil {
                        CCToastCenter.shared.show(.success, "已添加 MCP 服务器")
                    }
                    return err
                },
                onUpdate: { name, req in
                    let err = await store.updateMCPServer(name: name, request: req)
                    if err == nil {
                        CCToastCenter.shared.show(.success, "已更新 MCP 服务器")
                    }
                    return err
                }
            )
            .environmentObject(store)
        }
    }

    private func confirmDelete(_ server: MCPServerInfo) {
        AppHelper.shared.showBottomAlert(
            title: "删除 MCP 服务器「\(server.name)」？",
            message: "将从网关移除该连接器配置，该操作无法撤销。",
            actions: [
                CCAlertAction(title: "删除", role: .destructive) {
                    Task {
                        if let err = await store.deleteMCPServer(name: server.name) {
                            CCToastCenter.shared.show(.error, err)
                        } else {
                            CCToastCenter.shared.show(.success, "已删除 MCP 服务器")
                        }
                    }
                }
            ]
        )
    }

    private func probeResultCard(_ result: MCPProbeResult) -> some View {
        let isExpanded = expandedProbeTools.contains(result.name)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(result.reachable ? Color.cc.success : Color.cc.destructive)
                    .frame(width: 7, height: 7)
                if result.reachable {
                    Text("已连接 · \(result.latencyMs)ms · \(result.toolCount) 个工具")
                        .ccText(font: .cc.sm, color: .cc.success)
                } else {
                    Text(result.errorMessage ?? "连接不可达")
                        .ccText(font: .cc.sm, color: .cc.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if result.reachable && !result.tools.isEmpty {
                    Button(isExpanded ? "收起工具" : "查看工具") {
                        if isExpanded {
                            expandedProbeTools.remove(result.name)
                        } else {
                            expandedProbeTools.insert(result.name)
                        }
                    }
                    .font(.cc.sm)
                    .foregroundStyle(Color.cc.primary)
                    .buttonStyle(.plain)
                }
            }
            if isExpanded && !result.tools.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(result.tools) { tool in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.name)
                                .font(.cc.mono(11.5))
                                .foregroundStyle(Color.cc.foreground)
                            if let desc = tool.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                                Text(desc)
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.muted.opacity(0.65)))
    }

    // MARK: - Helpers & States

    private func badge(_ title: String, fg: Color, bg: Color) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(bg))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.cc.destructive)
            Text(message)
                .ccText(font: .cc.sm, color: .cc.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("重试") {
                Task { await store.refreshMCPServers(force: true) }
            }
            .font(.cc.smBold)
            .foregroundStyle(Color.cc.primary)
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cc.destructive.opacity(0.35), lineWidth: 1))
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在加载 MCP 服务器…")
                .ccText(font: .cc.base, color: .cc.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 24))
                .foregroundStyle(Color.cc.mutedForeground)
            Text("暂无 MCP 服务器")
                .ccText(font: .cc.baseBold, color: .cc.foreground)
            Text("网关当前未配置任何 MCP 连接器。")
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(Color.cc.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }
}

/// Imperative ChunUI sheet for creating or editing an MCP server (N-15 / N-16).
/// On edit, `env` and `headers` start blank and are omitted unless edited or explicitly cleared.
private struct MCPServerEditorSheet: View {
    let existing: MCPServerInfo?
    let onCreate: (MCPServerCreateRequest) async -> String?
    let onUpdate: (String, MCPServerUpdateRequest) async -> String?

    @State private var name: String
    @State private var transport: String
    @State private var urlText: String
    @State private var commandText: String
    @State private var argsText: String
    @State private var envText: String = ""
    @State private var headersText: String = ""
    @State private var clearEnv = false
    @State private var clearHeaders = false
    @State private var enabled: Bool
    @State private var toolsIncludeText: String
    @State private var toolsExcludeText: String
    @State private var saving = false
    @State private var errorMessage: String?

    private var isEdit: Bool { existing != nil }

    init(existing: MCPServerInfo?,
         onCreate: @escaping (MCPServerCreateRequest) async -> String?,
         onUpdate: @escaping (String, MCPServerUpdateRequest) async -> String?) {
        self.existing = existing
        self.onCreate = onCreate
        self.onUpdate = onUpdate
        _name = State(initialValue: existing?.name ?? "")
        let initialTransport = existing?.transport.lowercased() == "stdio" ? "stdio" : "http"
        _transport = State(initialValue: initialTransport)
        _urlText = State(initialValue: existing?.url ?? "")
        _commandText = State(initialValue: existing?.command ?? "")
        _argsText = State(initialValue: (existing?.args ?? []).joined(separator: "\n"))
        _enabled = State(initialValue: existing?.enabled ?? true)
        _toolsIncludeText = State(initialValue: (existing?.toolsInclude ?? []).joined(separator: ", "))
        _toolsExcludeText = State(initialValue: (existing?.toolsExclude ?? []).joined(separator: ", "))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        if saving { return false }
        if !isEdit && trimmedName.isEmpty { return false }
        if transport == "http" {
            return !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            return !commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(isEdit ? "编辑 MCP 服务器" : "新建 MCP 服务器")
                    .ccText(font: .cc.baseBold, color: .cc.foreground)

                HStack {
                    Button("取消") {
                        AppHelper.shared.dismissSheet()
                    }
                    .font(.cc.base)
                    .foregroundStyle(Color.cc.mutedForeground)
                    .buttonStyle(.plain)
                    .disabled(saving)

                    Spacer()

                    Button {
                        submit()
                    } label: {
                        if saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("保存")
                                .ccText(font: .cc.baseBold, color: canSubmit ? .cc.primary : .cc.mutedForeground)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("mcp.editor.save")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Color.cc.panel)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.cc.border).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.cc.destructive)
                            Text(errorMessage)
                                .ccText(font: .cc.sm, color: .cc.destructive)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.destructive.opacity(0.10)))
                    }

                    if isEdit {
                        fieldBlock(label: "服务器名称（不可修改）") {
                            Text(name)
                                .ccText(font: .cc.base, color: .cc.mutedForeground)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.muted))
                        }
                    } else {
                        fieldBlock(label: "服务器名称（必填）") {
                            TextField("例如 github", text: $name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.cc.base)
                                .foregroundStyle(Color.cc.foreground)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                                .disabled(saving)
                                .accessibilityIdentifier("mcp.editor.name")
                        }
                    }

                    fieldBlock(label: "传输协议（transport）") {
                        HStack(spacing: 8) {
                            transportTab("http", title: "HTTP")
                            transportTab("stdio", title: "STDIO")
                        }
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.muted))
                    }

                    if transport == "http" {
                        fieldBlock(label: "服务地址（url，必填）") {
                            TextField("https://mcp.example.com/v1/sse", text: $urlText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .font(.cc.base)
                                .foregroundStyle(Color.cc.foreground)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                                .disabled(saving)
                                .accessibilityIdentifier("mcp.editor.url")
                        }
                    } else {
                        fieldBlock(label: "启动命令（command，必填）") {
                            TextField("例如 npx", text: $commandText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.cc.base)
                                .foregroundStyle(Color.cc.foreground)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                                .disabled(saving)
                                .accessibilityIdentifier("mcp.editor.command")
                        }

                        fieldBlock(label: "命令参数（args）", hint: "每行一个参数，可选") {
                            multilineEditor(text: $argsText, minHeight: 72)
                        }
                    }

                    Toggle(isOn: $enabled) {
                        Text("启用此 MCP 服务器")
                            .ccText(font: .cc.base, color: .cc.foreground)
                    }
                    .tint(Color.cc.primary)
                    .disabled(saving)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))

                    fieldBlock(
                        label: "环境变量（env）",
                        hint: isEdit
                            ? "每行一条 KEY=VALUE；留空保留原值（安全原因不回显旧密钥）"
                            : "每行一条 KEY=VALUE，可选"
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            if isEdit && existing?.hasEnv == true {
                                Toggle(isOn: $clearEnv) {
                                    Text("清空现有环境变量")
                                        .ccText(font: .cc.sm, color: .cc.destructive)
                                }
                                .tint(Color.cc.destructive)
                                .disabled(saving)
                            }
                            if !clearEnv {
                                multilineEditor(text: $envText, minHeight: 72)
                            }
                        }
                    }

                    fieldBlock(
                        label: "请求头（headers）",
                        hint: isEdit
                            ? "每行一条 Name: value；留空保留原值（安全原因不回显旧密钥）"
                            : "每行一条 Name: value，可选"
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            if isEdit && existing?.hasHeaders == true {
                                Toggle(isOn: $clearHeaders) {
                                    Text("清空现有请求头")
                                        .ccText(font: .cc.sm, color: .cc.destructive)
                                }
                                .tint(Color.cc.destructive)
                                .disabled(saving)
                            }
                            if !clearHeaders {
                                multilineEditor(text: $headersText, minHeight: 72)
                            }
                        }
                    }

                    fieldBlock(label: "仅包含工具（tools_include）", hint: "逗号或换行分隔，留空表示不限制") {
                        TextField("例如 list_issues, get_pr", text: $toolsIncludeText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.cc.base)
                            .foregroundStyle(Color.cc.foreground)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                            .disabled(saving)
                    }

                    fieldBlock(label: "排除工具（tools_exclude）", hint: "逗号或换行分隔，可选") {
                        TextField("例如 delete_file", text: $toolsExcludeText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.cc.base)
                            .foregroundStyle(Color.cc.foreground)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                            .disabled(saving)
                    }
                }
                .padding(16)
            }
        }
        .background(Color.cc.background.ignoresSafeArea())
    }

    private func transportTab(_ value: String, title: String) -> some View {
        let active = transport == value
        return Button {
            transport = value
        } label: {
            Text(title)
                .ccText(font: active ? .cc.smBold : .cc.sm, color: active ? .cc.foreground : .cc.mutedForeground)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(active ? Color.cc.card : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(saving)
    }

    private func multilineEditor(text: Binding<String>, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.cc.sm)
            .foregroundStyle(Color.cc.foreground)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: minHeight)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
            .disabled(saving)
    }

    private func fieldBlock<Content: View>(label: String, hint: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .ccText(font: .cc.smBold, color: .cc.foreground)
            content()
            if let hint, !hint.isEmpty {
                Text(hint)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        let parsedEnv: [String: String]?
        if clearEnv {
            parsedEnv = [:]
        } else if !envText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch HermesClient.parseMCPKeyValueLines(envText, separator: "=") {
            case let .success(dict): parsedEnv = dict
            case let .failure(err):
                errorMessage = err.message
                return
            }
        } else {
            parsedEnv = nil
        }

        let parsedHeaders: [String: String]?
        if clearHeaders {
            parsedHeaders = [:]
        } else if !headersText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch HermesClient.parseMCPKeyValueLines(headersText, separator: ":") {
            case let .success(dict): parsedHeaders = dict
            case let .failure(err):
                errorMessage = err.message
                return
            }
        } else {
            parsedHeaders = nil
        }

        let args = argsText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let toolsInclude = HermesClient.parseMCPStringList(toolsIncludeText)
        let toolsExclude = HermesClient.parseMCPStringList(toolsExcludeText)

        saving = true
        errorMessage = nil
        Task {
            let err: String?
            if let existing {
                let req = MCPServerUpdateRequest(
                    transport: transport,
                    url: transport == "http" ? urlText : nil,
                    command: transport == "stdio" ? commandText : nil,
                    args: transport == "stdio" ? args : nil,
                    env: parsedEnv,
                    headers: parsedHeaders,
                    enabled: enabled,
                    toolsInclude: toolsInclude,
                    toolsExclude: toolsExclude
                )
                err = await onUpdate(existing.name, req)
            } else {
                let req = MCPServerCreateRequest(
                    name: trimmedName,
                    transport: transport,
                    url: transport == "http" ? urlText : nil,
                    command: transport == "stdio" ? commandText : nil,
                    args: transport == "stdio" ? args : [],
                    env: parsedEnv,
                    headers: parsedHeaders,
                    enabled: enabled,
                    toolsInclude: toolsInclude,
                    toolsExclude: toolsExclude
                )
                err = await onCreate(req)
            }
            saving = false
            if let err {
                errorMessage = err
            } else {
                AppHelper.shared.dismissSheet()
            }
        }
    }
}
