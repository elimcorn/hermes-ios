import SwiftUI
import ChunUI

/// Hermes Agent profiles list & CRUD management (N-02 / N-12 / N-13 / N-14).
/// Write controls (create / edit / delete) are gated by `gatewayCapabilities.agentsWrite`.
struct AgentsView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    private var canWrite: Bool {
        store.gatewayCapabilities.agentsWrite
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = store.agentsError {
                        errorBanner(error)
                    }

                    if store.agentsLoading && !store.agentsLoaded {
                        loadingCard
                    } else if store.agents.isEmpty {
                        emptyCard
                    } else {
                        CCFormSection(canWrite ? "智能体名册" : "智能体名册（只读）") {
                            ForEach(Array(store.agents.enumerated()), id: \.element.id) { index, agent in
                                agentRow(agent, isLast: index == store.agents.count - 1)
                            }
                        }
                    }

                    Button {
                        Task { await store.refreshAgents(force: true) }
                    } label: {
                        HStack(spacing: 6) {
                            PikaIcon(PikaIcon.Name.refresh, size: 15, color: .cc.mutedForeground)
                            Text("刷新列表")
                                .ccText(font: .cc.smBold, color: .cc.mutedForeground)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                    }
                    .buttonStyle(CCNeoPressStyle())
                    .disabled(store.agentsLoading)
                    .accessibilityIdentifier("agents.refresh")
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .refreshable {
                await store.refreshAgents(force: true)
            }
            .accessibilityIdentifier("agents.list")
        }
        .background(Color.cc.background.ignoresSafeArea())
        .task {
            await store.refreshAgents()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        ZStack {
            Text("智能体")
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
                    .disabled(store.agentsSaving)
                    .accessibilityIdentifier("agents.add")
                    .accessibilityLabel("新建智能体")
                } else {
                    Button {
                        Task { await store.refreshAgents(force: true) }
                    } label: {
                        Text(store.agentsLoading ? "刷新中…" : "刷新")
                            .ccText(font: .cc.base, color: .cc.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.agentsLoading)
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

    private func agentRow(_ agent: AgentInfo, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(agent.isDefault ? Color.cc.primary : Color.cc.mutedForeground)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.title)
                            .ccText(font: .cc.baseBold, color: .cc.foreground)
                            .lineLimit(1)
                        if agent.isDefault {
                            badge("默认", fg: .cc.primary, bg: Color.cc.primary.opacity(0.14))
                        }
                        if agent.hasEnv {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.cc.mutedForeground)
                                .accessibilityLabel("含独立环境配置")
                        }
                    }

                    HStack(spacing: 6) {
                        Text(agent.name)
                            .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            .lineLimit(1)
                        if let alias = agent.alias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty, alias != agent.name {
                            Text("· \(alias)")
                                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Circle()
                        .fill(agent.gatewayRunning ? Color.cc.success : Color.cc.mutedForeground.opacity(0.45))
                        .frame(width: 7, height: 7)
                    Text(agent.gatewayRunning ? "运行中" : "未运行")
                        .ccText(font: .cc.sm, color: agent.gatewayRunning ? .cc.success : .cc.mutedForeground)
                }
            }

            if let desc = agent.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                Text(desc)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 32)
            }

            Text(agent.metaSummary)
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 32)

            if canWrite {
                HStack(spacing: 16) {
                    Button {
                        presentEditor(existing: agent)
                    } label: {
                        HStack(spacing: 4) {
                            PikaIcon(PikaIcon.Name.edit, size: 13, color: .cc.mutedForeground)
                            Text("编辑")
                                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(store.agentsSaving)
                    .accessibilityIdentifier("agents.edit.\(agent.name)")

                    if !agent.isDefault {
                        Button {
                            confirmDelete(agent)
                        } label: {
                            HStack(spacing: 4) {
                                PikaIcon(PikaIcon.Name.trash, size: 13, color: .cc.destructive)
                                Text("删除")
                                    .ccText(font: .cc.sm, color: .cc.destructive)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(store.agentsSaving)
                        .accessibilityIdentifier("agents.delete.\(agent.name)")
                    }

                    Spacer(minLength: 0)
                }
                .padding(.leading, 32)
                .padding(.top, 2)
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
        .accessibilityIdentifier("agents.row.\(agent.name)")
    }

    // MARK: - Actions (N-13 / N-14)

    private func presentEditor(existing: AgentInfo?) {
        let cloneOptions = store.agents.map(\.name)
        AppHelper.shared.presentSheet(.sheet) {
            AgentEditorSheet(
                existing: existing,
                cloneOptions: cloneOptions,
                onCreate: { req in
                    let err = await store.createAgent(req)
                    if err == nil {
                        CCToastCenter.shared.show(.success, "已创建智能体")
                    }
                    return err
                },
                onUpdate: { name, req in
                    let err = await store.updateAgent(name: name, request: req)
                    if err == nil {
                        CCToastCenter.shared.show(.success, "已更新智能体")
                    }
                    return err
                }
            )
            .environmentObject(store)
        }
    }

    private func confirmDelete(_ agent: AgentInfo) {
        guard !agent.isDefault else { return }
        AppHelper.shared.showBottomAlert(
            title: "删除智能体「\(agent.title)」？",
            message: "将移除网关中的 \(agent.name) 配置，该操作无法撤销。",
            actions: [
                CCAlertAction(title: "删除", role: .destructive) {
                    Task {
                        let result = await store.deleteAgent(name: agent.name)
                        if let err = result.error {
                            CCToastCenter.shared.show(.error, err)
                        } else if result.outcome?.settlementPending == true {
                            CCToastCenter.shared.show(.warning, "已删除配置，后台进程清理中")
                        } else {
                            CCToastCenter.shared.show(.success, "已删除智能体")
                        }
                    }
                }
            ]
        )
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
                Task { await store.refreshAgents(force: true) }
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
            Text("正在加载智能体…")
                .ccText(font: .cc.base, color: .cc.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.2.slash")
                .font(.system(size: 24))
                .foregroundStyle(Color.cc.mutedForeground)
            Text("暂无智能体")
                .ccText(font: .cc.baseBold, color: .cc.foreground)
            Text("网关当前未返回已配置的智能体。")
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(Color.cc.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }
}

/// Imperative ChunUI sheet for creating or editing a Hermes Agent profile (N-13 / N-14).
private struct AgentEditorSheet: View {
    let existing: AgentInfo?
    let cloneOptions: [String]
    let onCreate: (AgentCreateRequest) async -> String?
    let onUpdate: (String, AgentUpdateRequest) async -> String?

    @State private var name: String
    @State private var displayName: String
    @State private var descriptionText: String
    @State private var cloneFrom: String
    @State private var noSkills: Bool
    @State private var provider: String
    @State private var model: String
    @State private var saving = false
    @State private var errorMessage: String?

    private var isEdit: Bool { existing != nil }

    init(existing: AgentInfo?,
         cloneOptions: [String],
         onCreate: @escaping (AgentCreateRequest) async -> String?,
         onUpdate: @escaping (String, AgentUpdateRequest) async -> String?) {
        self.existing = existing
        self.cloneOptions = cloneOptions
        self.onCreate = onCreate
        self.onUpdate = onUpdate
        _name = State(initialValue: existing?.name ?? "")
        _displayName = State(initialValue: existing?.displayName ?? "")
        _descriptionText = State(initialValue: existing?.description ?? "")
        _cloneFrom = State(initialValue: "")
        _noSkills = State(initialValue: false)
        _provider = State(initialValue: existing?.provider ?? "")
        _model = State(initialValue: existing?.model ?? "")
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        if saving { return false }
        return isEdit || !trimmedName.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(isEdit ? "编辑智能体" : "新建智能体")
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
                    .accessibilityIdentifier("agents.editor.save")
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
                        fieldBlock(label: "标识名（不可修改）") {
                            Text(name)
                                .ccText(font: .cc.base, color: .cc.mutedForeground)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.muted))
                        }
                    } else {
                        fieldBlock(label: "标识名（必填）", hint: "仅限字母、数字、连字符或下划线，如 research") {
                            TextField("例如 research", text: $name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.cc.base)
                                .foregroundStyle(Color.cc.foreground)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                                .disabled(saving)
                                .accessibilityIdentifier("agents.editor.name")
                        }
                    }

                    fieldBlock(label: "显示名称", hint: isEdit ? "留空可清除自定义显示名" : "可选") {
                        TextField("例如 调研助手", text: $displayName)
                            .font(.cc.base)
                            .foregroundStyle(Color.cc.foreground)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                            .disabled(saving)
                            .accessibilityIdentifier("agents.editor.displayName")
                    }

                    fieldBlock(label: "简介描述", hint: isEdit ? "留空可清除简介" : "可选") {
                        TextField("一句话说明该智能体的职责", text: $descriptionText)
                            .font(.cc.base)
                            .foregroundStyle(Color.cc.foreground)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                            .disabled(saving)
                            .accessibilityIdentifier("agents.editor.description")
                    }

                    if !isEdit {
                        if !cloneOptions.isEmpty {
                            fieldBlock(label: "克隆自已有智能体", hint: "可选，复制源智能体的基础配置") {
                                Picker("克隆来源", selection: $cloneFrom) {
                                    Text("不克隆").tag("")
                                    ForEach(cloneOptions, id: \.self) { opt in
                                        Text(opt).tag(opt)
                                    }
                                }
                                .pickerStyle(.menu)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                                .disabled(saving)
                            }
                        }

                        Toggle(isOn: $noSkills) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("不复制技能（no_skills）")
                                    .ccText(font: .cc.base, color: .cc.foreground)
                                Text("开启后新建智能体不继承默认技能集")
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            }
                        }
                        .tint(Color.cc.primary)
                        .disabled(saving)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                    }

                    fieldBlock(label: "服务商（provider）", hint: "与模型成对填写；均留空则沿用网关默认") {
                        TextField("例如 deepseek / anthropic", text: $provider)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.cc.base)
                            .foregroundStyle(Color.cc.foreground)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                            .disabled(saving)
                            .accessibilityIdentifier("agents.editor.provider")
                    }

                    fieldBlock(label: "模型（model）", hint: "须与服务商同时填写") {
                        TextField("例如 deepseek-v4-1-flash", text: $model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.cc.base)
                            .foregroundStyle(Color.cc.foreground)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                            .disabled(saving)
                            .accessibilityIdentifier("agents.editor.model")
                    }
                }
                .padding(16)
            }
        }
        .background(Color.cc.background.ignoresSafeArea())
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
        let p = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty != m.isEmpty {
            errorMessage = "服务商（provider）与模型（model）必须成对填写"
            return
        }
        saving = true
        errorMessage = nil
        Task {
            let err: String?
            if let existing {
                let req = AgentUpdateRequest(
                    displayName: displayName,
                    description: descriptionText,
                    provider: p.isEmpty ? nil : p,
                    model: m.isEmpty ? nil : m
                )
                err = await onUpdate(existing.name, req)
            } else {
                let req = AgentCreateRequest(
                    name: trimmedName,
                    displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : displayName,
                    description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : descriptionText,
                    cloneFrom: cloneFrom.isEmpty ? nil : cloneFrom,
                    noSkills: noSkills,
                    provider: p.isEmpty ? nil : p,
                    model: m.isEmpty ? nil : m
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
