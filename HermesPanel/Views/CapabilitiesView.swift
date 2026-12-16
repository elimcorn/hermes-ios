import SwiftUI
import ChunUI

/// 设置 → 技能与工具：浏览并按网关能力开关已安装的技能与工具集（R-07）。
struct CapabilitiesView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    @State private var tab: Tab = .skills
    @State private var query = ""
    @State private var expandedToolset: String?

    enum Tab: String, CaseIterable, Identifiable {
        case skills = "技能"
        case toolsets = "工具集"
        var id: String { rawValue }
    }

    private var canWriteSkills: Bool {
        store.gatewayCapabilities.skillsWrite
    }

    private var canWriteToolsets: Bool {
        store.gatewayCapabilities.toolsetsWrite
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "技能与工具", leadingTitle: "返回", onLeading: onBack)

            CompatibilityBanner(capabilities: store.gatewayCapabilities,
                                feature: tab == .skills ? "skills_write" : "toolsets_write", title: "配置写入")
                .id(store.activeBackendID + tab.id)
            VStack(spacing: 10) {
                tabPicker
                searchBar
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let error = store.capabilitiesError, store.skills.isEmpty, store.toolsets.isEmpty {
                        errorCard(error)
                    } else if store.capabilitiesLoading && !store.capabilitiesLoaded {
                        loadingCard
                    } else {
                        if let error = store.capabilitiesError {
                            Text(error)
                                .ccText(font: .cc.sm, color: .cc.destructive)
                                .padding(.horizontal, 4)
                        }
                        content
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .refreshable {
                await store.probeRunsIfNeeded(force: true)
                await store.refreshCapabilities(force: true)
            }
        }
        .background(Color.cc.background)
        .task {
            await store.probeRunsIfNeeded()
            await store.refreshCapabilities()
        }
    }

    // MARK: - Filters

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { option in
                Button {
                    AppHelper.shared.mada(.selection)
                    withAnimation(CCMotion.reveal) { tab = option }
                } label: {
                    Text("\(option.rawValue) \(count(for: option))")
                        .ccText(font: .cc.smBold, color: tab == option ? .cc.primaryForeground : .cc.foreground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(tab == option ? Color.cc.primary : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("capability.tab.\(option.rawValue)")
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            PikaIcon(PikaIcon.Name.search, size: 15, color: .cc.mutedForeground)
            TextField("搜索名称或说明", text: $query)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    PikaIcon(PikaIcon.Name.close, size: 14, color: .cc.mutedForeground)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }

    private func count(for tab: Tab) -> Int {
        switch tab {
        case .skills: return store.skills.count
        case .toolsets: return store.toolsets.count
        }
    }

    // MARK: - Content

    private var needle: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredSkills: [SkillInfo] {
        guard !needle.isEmpty else { return store.skills }
        return store.skills.filter {
            $0.name.lowercased().contains(needle)
                || $0.description.lowercased().contains(needle)
                || ($0.category ?? "").lowercased().contains(needle)
        }
    }

    private var filteredToolsets: [ToolsetInfo] {
        guard !needle.isEmpty else { return store.toolsets }
        return store.toolsets.filter {
            $0.name.lowercased().contains(needle)
                || $0.title.lowercased().contains(needle)
                || ($0.description ?? "").lowercased().contains(needle)
                || $0.toolList.contains { $0.lowercased().contains(needle) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .skills:
            let rows = filteredSkills
            if rows.isEmpty {
                emptyCard(needle.isEmpty ? "服务器没有安装技能" : "没有匹配「\(query)」的技能")
            } else {
                SectionTitle("已安装技能")
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { item in
                        skillRow(item.element)
                        if item.offset != rows.count - 1 {
                            Rectangle()
                                .fill(Color.cc.border)
                                .frame(height: 1)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                Text(canWriteSkills
                     ? "点开查看完整说明；切换开关会立即同步到服务器（必需技能不可关闭）。"
                     : "点开查看完整说明。当前网关版本暂不支持手机端切换技能，呈只读展示。")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .padding(.leading, 4)
            }
        case .toolsets:
            if store.toolsetRestartBannerVisible {
                restartBanner
            }
            let rows = filteredToolsets
            if rows.isEmpty {
                emptyCard(needle.isEmpty ? "服务器没有返回工具集" : "没有匹配「\(query)」的工具集")
            } else {
                SectionTitle("工具集")
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { item in
                        toolsetRow(item.element)
                        if item.offset != rows.count - 1 {
                            Rectangle()
                                .fill(Color.cc.border)
                                .frame(height: 1)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                Text(canWriteToolsets
                     ? "工具集开关修改后保存在网关配置中，需重启网关后完全生效。"
                     : "工具在服务器上执行；当前网关版本暂不支持手机端切换工具集。")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .padding(.leading, 4)
            }
        }
    }

    private var restartBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.cc.warning)
            Text("已保存，需重启网关后完全生效")
                .ccText(font: .cc.smBold, color: .cc.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                store.toolsetRestartBannerVisible = false
            } label: {
                PikaIcon(PikaIcon.Name.close, size: 12, color: .cc.mutedForeground)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
            .accessibilityIdentifier("capability.restartBanner.dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.warning.opacity(0.14)))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.cc.warning.opacity(0.35), lineWidth: 1)
        )
    }

    private func skillRow(_ skill: SkillInfo) -> some View {
        let busy = store.skillBusy.contains(skill.name)
        return HStack(alignment: .center, spacing: 10) {
            Button {
                AppHelper.shared.presentSheet(.sheet) {
                    SkillDetailView(skill: skill)
                        .environmentObject(store)
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(skill.name)
                            .ccText(font: .cc.baseBold, color: .cc.foreground)
                            .lineLimit(1)
                        if let category = skill.category, !category.isEmpty {
                            statusPill(category, color: Color.cc.primary)
                        }
                        if skill.isEssential {
                            statusPill("必需", color: Color.cc.warning)
                        } else if skill.source != nil {
                            statusPill(skill.sourceTitle, color: Color.cc.mutedForeground)
                        }
                    }
                    Text(skill.summary)
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if canWriteSkills {
                if busy {
                    ProgressView().controlSize(.small)
                        .frame(width: 51)
                } else {
                    Toggle("", isOn: Binding(
                        get: { skill.isEnabled },
                        set: { newValue in
                            Task { await store.toggleSkill(skill, enabled: newValue) }
                        }
                    ))
                    .labelsHidden()
                    .tint(Color.cc.primary)
                    .disabled(skill.isEssential || AppStore.isDemoMode)
                    .accessibilityLabel(skill.isEssential ? "\(skill.name)（必需技能，不可关闭）" : "切换技能 \(skill.name)")
                    .accessibilityIdentifier("capability.skill.toggle.\(skill.name)")
                }
            } else {
                if skill.enabled != nil {
                    statusPill(skill.isEnabled ? "已启用" : "已停用",
                               color: skill.isEnabled ? Color.cc.success : Color.cc.mutedForeground)
                }
                PikaIcon(PikaIcon.Name.chevronRight, size: 14, color: .cc.mutedForeground)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func toolsetRow(_ toolset: ToolsetInfo) -> some View {
        let expanded = expandedToolset == toolset.id
        let busy = store.toolsetBusy.contains(toolset.name)
        let pendingRestart = store.toolsetsPendingRestart.contains(toolset.name)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Button {
                    withAnimation(CCMotion.reveal) {
                        expandedToolset = expanded ? nil : toolset.id
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(toolset.title)
                                .ccText(font: .cc.baseBold, color: .cc.foreground)
                                .lineLimit(1)
                            if !canWriteToolsets {
                                statusPill(toolset.isEnabled ? "已启用" : "未启用",
                                           color: toolset.isEnabled ? Color.cc.success : Color.cc.mutedForeground)
                            }
                            if !toolset.isConfigured {
                                statusPill("未配置", color: Color.cc.warning)
                            }
                            if pendingRestart {
                                statusPill("待重启生效", color: Color.cc.warning)
                            }
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.cc.mutedForeground)
                        }
                        if toolset.name != toolset.title {
                            Text(toolset.name)
                                .font(.cc.mono(11))
                                .foregroundStyle(Color.cc.mutedForeground)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if canWriteToolsets {
                    if busy {
                        ProgressView().controlSize(.small)
                            .frame(width: 51)
                    } else {
                        Toggle("", isOn: Binding(
                            get: { toolset.isEnabled },
                            set: { newValue in
                                Task { await store.toggleToolset(toolset, enabled: newValue) }
                            }
                        ))
                        .labelsHidden()
                        .tint(Color.cc.primary)
                        .disabled(AppStore.isDemoMode)
                        .accessibilityLabel("切换工具集 \(toolset.title)")
                        .accessibilityIdentifier("capability.toolset.toggle.\(toolset.name)")
                    }
                }
            }

            if let description = toolset.description, !description.isEmpty {
                Text(description)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !toolset.isConfigured && toolset.isEnabled {
                Text("该工具集尚未完成服务器配置，启用后部分工具可能不可用。")
                    .ccText(font: .cc.sm, color: .cc.warning)
            }

            if expanded {
                let tools = toolset.toolList
                if tools.isEmpty {
                    Text("没有登记工具名")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 6, alignment: .leading)],
                              alignment: .leading, spacing: 6) {
                        ForEach(tools, id: \.self) { tool in
                            Text(tool)
                                .font(.cc.mono(11.5))
                                .foregroundStyle(Color.cc.foreground)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.cc.input)
                                )
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在读取服务器能力…")
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
    }

    private func emptyCard(_ text: String) -> some View {
        Text(text)
            .ccText(font: .cc.sm, color: .cc.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 28)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("读取失败：\(message)")
                .ccText(font: .cc.sm, color: .cc.destructive)
                .fixedSize(horizontal: false, vertical: true)
            CCNeoButton("重试", variant: .outline, size: .small) {
                await store.refreshCapabilities(force: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
    }
}

/// Full description and configuration editor for one skill (C-04 / G-01 / G-02).
private struct SkillDetailView: View {
    @EnvironmentObject private var store: AppStore
    let skill: SkillInfo

    @State private var detail: SkillDetail?
    @State private var loading = false
    @State private var loadError: String?
    @State private var enabledState: Bool
    @State private var stringDrafts: [String: String] = [:]
    @State private var boolDrafts: [String: Bool] = [:]
    @State private var dirtyKeys: Set<String> = []
    @State private var resetKeys: Set<String> = []
    @State private var saving = false
    @State private var saveError: String?

    init(skill: SkillInfo) {
        self.skill = skill
        _enabledState = State(initialValue: skill.isEnabled)
    }

    private var canWriteEnabled: Bool {
        store.gatewayCapabilities.skillsWrite && !(detail?.essential ?? skill.isEssential)
    }

    private var canWriteConfig: Bool {
        store.gatewayCapabilities.skillsConfigWrite
    }

    private var hasPendingConfigChanges: Bool {
        !dirtyKeys.isEmpty || !resetKeys.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(skill.name)
                    .ccText(font: .cc.baseBold, color: .cc.foreground)
                    .lineLimit(1)

                HStack {
                    Button("关闭") {
                        AppHelper.shared.dismissSheet()
                    }
                    .font(.cc.base)
                    .foregroundStyle(Color.cc.primary)
                    .buttonStyle(.plain)
                    .disabled(saving)

                    Spacer()

                    if canWriteConfig, let d = detail, !d.configVars.isEmpty {
                        Button {
                            saveConfig()
                        } label: {
                            if saving {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("保存")
                                    .ccText(font: .cc.baseBold, color: hasPendingConfigChanges ? .cc.primary : .cc.mutedForeground)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(saving || !hasPendingConfigChanges)
                        .accessibilityIdentifier("skill.detail.save")
                    }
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
                    HStack(spacing: 6) {
                        if let category = skill.category, !category.isEmpty {
                            pill(category, color: Color.cc.primary)
                        }
                        if (detail?.source ?? skill.source) != nil {
                            pill("来源：\(skill.sourceTitle)", color: Color.cc.mutedForeground)
                        }
                        if (detail?.enabledSource ?? skill.enabledSource) != nil {
                            pill("状态来源：\(skill.enabledSourceTitle)", color: Color.cc.mutedForeground)
                        }
                        if detail?.essential ?? skill.isEssential {
                            pill("必需技能", color: Color.cc.warning)
                        }
                    }

                    Text((detail?.description ?? skill.description).isEmpty ? "（无说明）" : (detail?.description ?? skill.description))
                        .ccText(font: .cc.base, color: .cc.foreground)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    if canWriteEnabled {
                        Toggle(isOn: Binding(
                            get: { enabledState },
                            set: { newValue in
                                enabledState = newValue
                                Task {
                                    if let err = await store.updateSkillConfig(name: skill.name, enabled: newValue, config: nil) {
                                        enabledState = !newValue
                                        CCToastCenter.shared.show(.error, err)
                                    } else {
                                        CCToastCenter.shared.show(.success, newValue ? "已启用技能" : "已禁用技能")
                                    }
                                }
                            }
                        )) {
                            Text("启用此技能")
                                .ccText(font: .cc.base, color: .cc.foreground)
                        }
                        .tint(Color.cc.primary)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                    }

                    if let saveError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.cc.destructive)
                            Text(saveError)
                                .ccText(font: .cc.sm, color: .cc.destructive)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.destructive.opacity(0.10)))
                    }

                    if loading && detail == nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载技能配置…")
                                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        }
                        .padding(.vertical, 8)
                    } else if let d = detail, !d.configVars.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(canWriteConfig ? "技能配置" : "技能配置（只读）")
                                .ccText(font: .cc.smBold, color: .cc.mutedForeground)

                            ForEach(d.configVars) { item in
                                configField(item, entry: d.config[item.key])
                            }
                        }
                        .padding(.top, 4)
                    } else if let loadError, detail == nil {
                        Text(loadError)
                            .ccText(font: .cc.xs, color: .cc.mutedForeground)
                    }

                    Text("名称：\(skill.name)")
                        .font(.cc.mono(12))
                        .foregroundStyle(Color.cc.mutedForeground)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .background(Color.cc.background)
        .task {
            await loadDetail()
        }
    }

    @ViewBuilder
    private func configField(_ item: SkillConfigVar, entry: SkillConfigEntry?) -> some View {
        let isSecret = entry?.isSecret ?? false
        let kind = item.inferredKind(currentValue: entry?.value)
        let isReset = resetKeys.contains(item.key)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.prompt?.isEmpty == false ? item.prompt! : item.key)
                    .ccText(font: .cc.smBold, color: .cc.foreground)
                if isSecret {
                    pill("密钥", color: Color.cc.warning)
                }
                Spacer(minLength: 4)
                if canWriteConfig && (entry?.isDefault == false || dirtyKeys.contains(item.key)) && !isReset {
                    Button("恢复默认") {
                        resetKeys.insert(item.key)
                        dirtyKeys.remove(item.key)
                        if let def = item.defaultValue {
                            if case let .bool(b) = def { boolDrafts[item.key] = b }
                            else { stringDrafts[item.key] = def.displayString }
                        } else {
                            stringDrafts[item.key] = ""
                        }
                    }
                    .font(.cc.xs)
                    .foregroundStyle(Color.cc.primary)
                    .buttonStyle(.plain)
                    .disabled(saving)
                } else if isReset {
                    Text("将恢复默认")
                        .ccText(font: .cc.xs, color: .cc.warning)
                }
            }

            if !canWriteConfig {
                let display: String = {
                    if isSecret { return (entry?.hasValue == true) ? "已设置（已隐藏）" : "未设置" }
                    let val = entry?.value.displayString ?? ""
                    return val.isEmpty ? "（未设置）" : val
                }()
                Text(display)
                    .ccText(font: .cc.base, color: .cc.mutedForeground)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.muted))
            } else if kind == .bool && !isSecret {
                Toggle(isOn: Binding(
                    get: { boolDrafts[item.key] ?? entry?.value.boolValue ?? item.defaultValue?.boolValue ?? false },
                    set: { newVal in
                        boolDrafts[item.key] = newVal
                        dirtyKeys.insert(item.key)
                        resetKeys.remove(item.key)
                    }
                )) {
                    Text(item.key)
                        .font(.cc.mono(12))
                        .foregroundStyle(Color.cc.mutedForeground)
                }
                .tint(Color.cc.primary)
                .disabled(saving)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.card))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
            } else if isSecret {
                let placeholder = (entry?.hasValue == true) ? "已设置，留空保持不变" : "未设置"
                SecureField(placeholder, text: Binding(
                    get: { stringDrafts[item.key] ?? "" },
                    set: { newVal in
                        stringDrafts[item.key] = newVal
                        if !newVal.isEmpty {
                            dirtyKeys.insert(item.key)
                            resetKeys.remove(item.key)
                        } else {
                            dirtyKeys.remove(item.key)
                        }
                    }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.input))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                .disabled(saving)
            } else {
                let placeholder = item.defaultValue.map { "默认：\($0.displayString)" } ?? item.key
                TextField(placeholder, text: Binding(
                    get: { stringDrafts[item.key] ?? "" },
                    set: { newVal in
                        stringDrafts[item.key] = newVal
                        dirtyKeys.insert(item.key)
                        resetKeys.remove(item.key)
                    }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(kind == .number ? .decimalPad : .default)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.input))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                .disabled(saving)
            }

            if let desc = item.description, !desc.isEmpty {
                Text(desc)
                    .ccText(font: .cc.xs, color: .cc.mutedForeground)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }

    private func loadDetail() async {
        loading = true
        loadError = nil
        defer { loading = false }
        switch await store.fetchSkillDetail(name: skill.name) {
        case let .success(d):
            detail = d
            enabledState = d.enabled
            seedDrafts(from: d)
        case let .failure(err):
            // Older gateways without GET /v1/skills/{name} degrade silently to basic view.
            if case let .server(status, _) = err, status == 404 {
                loadError = nil
            } else {
                loadError = err.message
            }
        }
    }

    private func seedDrafts(from d: SkillDetail) {
        stringDrafts.removeAll()
        boolDrafts.removeAll()
        dirtyKeys.removeAll()
        resetKeys.removeAll()
        for item in d.configVars {
            let entry = d.config[item.key]
            if entry?.isSecret == true {
                stringDrafts[item.key] = ""
            } else if item.inferredKind(currentValue: entry?.value) == .bool {
                boolDrafts[item.key] = entry?.value.boolValue ?? item.defaultValue?.boolValue ?? false
            } else {
                stringDrafts[item.key] = entry?.value.displayString ?? ""
            }
        }
    }

    private func saveConfig() {
        guard let d = detail, hasPendingConfigChanges, !saving else { return }
        var updates: [String: SkillConfigValue] = [:]
        for key in resetKeys {
            updates[key] = .null
        }
        for key in dirtyKeys {
            guard let item = d.configVars.first(where: { $0.key == key }) else { continue }
            let entry = d.config[key]
            let isSecret = entry?.isSecret ?? false
            let kind = item.inferredKind(currentValue: entry?.value)
            if kind == .bool && !isSecret {
                updates[key] = .bool(boolDrafts[key] ?? false)
            } else if kind == .number && !isSecret {
                let raw = (stringDrafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if raw.isEmpty {
                    updates[key] = .null
                } else if let intVal = Int(raw) {
                    updates[key] = .int(intVal)
                } else if let dblVal = Double(raw) {
                    updates[key] = .double(dblVal)
                } else {
                    saveError = "「\(item.key)」需要填写数字"
                    return
                }
            } else {
                let raw = stringDrafts[key] ?? ""
                if isSecret && raw.isEmpty { continue }
                updates[key] = raw.isEmpty ? .null : .string(raw)
            }
        }
        guard !updates.isEmpty else { return }
        saving = true
        saveError = nil
        Task {
            let err = await store.updateSkillConfig(name: skill.name, enabled: nil, config: updates)
            saving = false
            if let err {
                saveError = err
            } else {
                CCToastCenter.shared.show(.success, "已保存技能配置")
                await loadDetail()
            }
        }
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .ccText(font: .cc.sm, color: color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}
