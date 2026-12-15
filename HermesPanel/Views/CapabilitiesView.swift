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

/// Full description of one skill.
private struct SkillDetailView: View {
    let skill: SkillInfo

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: skill.name, leadingTitle: "关闭", onLeading: {
                AppHelper.shared.dismissSheet()
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        if let category = skill.category, !category.isEmpty {
                            pill(category, color: Color.cc.primary)
                        }
                        if skill.source != nil {
                            pill("来源：\(skill.sourceTitle)", color: Color.cc.mutedForeground)
                        }
                        if skill.enabledSource != nil {
                            pill("状态来源：\(skill.enabledSourceTitle)", color: Color.cc.mutedForeground)
                        }
                        if skill.isEssential {
                            pill("必需技能", color: Color.cc.warning)
                        }
                    }
                    Text(skill.description.isEmpty ? "（无说明）" : skill.description)
                        .ccText(font: .cc.base, color: .cc.foreground)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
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
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .ccText(font: .cc.sm, color: color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}
