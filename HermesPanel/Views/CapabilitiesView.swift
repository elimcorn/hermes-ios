import SwiftUI

/// 设置 → 技能与工具：只读浏览网关已安装的技能与工具集。
struct CapabilitiesView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    @State private var tab: Tab = .skills
    @State private var query = ""
    @State private var expandedToolset: String?
    @State private var selectedSkill: SkillInfo?

    enum Tab: String, CaseIterable, Identifiable {
        case skills = "技能"
        case toolsets = "工具集"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "技能与工具", leadingTitle: "返回", onLeading: onBack)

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
                        content
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .refreshable {
                await store.refreshCapabilities(force: true)
            }
        }
        .background(Theme.bg)
        .task {
            await store.refreshCapabilities()
        }
        .sheet(item: $selectedSkill) { skill in
            SkillDetailView(skill: skill)
        }
    }

    // MARK: - Filters

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { option in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.15)) { tab = option }
                } label: {
                    Text("\(option.rawValue) \(count(for: option))")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(tab == option ? Color.white : Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(tab == option ? Theme.accent : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("capabilities.\\(option.rawValue)")
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.card))
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            TextField("搜索名称或说明", text: $query)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.inputBG))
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
                                .fill(Theme.hairline)
                                .frame(height: 1)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                Text("点开查看完整说明。技能由服务器管理，手机上只读。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 4)
            }
        case .toolsets:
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
                                .fill(Theme.hairline)
                                .frame(height: 1)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                Text("工具在服务器上执行；启停与配置请在服务器上修改。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 4)
            }
        }
    }

    private func skillRow(_ skill: SkillInfo) -> some View {
        Button {
            selectedSkill = skill
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(skill.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let category = skill.category, !category.isEmpty {
                        Text(category)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent.opacity(0.14)))
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(skill.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("skill.\\(skill.name)")
    }

    private func toolsetRow(_ toolset: ToolsetInfo) -> some View {
        let expanded = expandedToolset == toolset.id
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                expandedToolset = expanded ? nil : toolset.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(toolset.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    statusPill(toolset.isEnabled ? "已启用" : "未启用",
                               color: toolset.isEnabled ? .green : Theme.textSecondary)
                    if toolset.isEnabled && !toolset.isConfigured {
                        statusPill("未配置", color: Theme.danger)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                if toolset.name != toolset.title {
                    Text(toolset.name)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                }
                if let description = toolset.description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if expanded {
                    let tools = toolset.toolList
                    if tools.isEmpty {
                        Text("没有登记工具名")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 6, alignment: .leading)],
                                  alignment: .leading, spacing: 6) {
                            ForEach(tools, id: \.self) { tool in
                                Text(tool)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Theme.inputBG)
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("toolset.\\(toolset.name)")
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
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func emptyCard(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 28)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("读取失败：\(message)")
                .font(.system(size: 13))
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await store.refreshCapabilities(force: true) }
            } label: {
                Text("重试")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }
}

/// Full description of one skill.
private struct SkillDetailView: View {
    let skill: SkillInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: skill.name, leadingTitle: "关闭", onLeading: { dismiss() })

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let category = skill.category, !category.isEmpty {
                        Text(category)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Theme.accent.opacity(0.14)))
                    }
                    Text(skill.description.isEmpty ? "（无说明）" : skill.description)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("名称：\(skill.name)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .background(Theme.bg)
    }
}
