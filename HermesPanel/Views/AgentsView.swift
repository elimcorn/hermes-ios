import SwiftUI
import ChunUI

/// Read-only list of Hermes Agent profiles returned by `GET /v1/agents` (N-02).
struct AgentsView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(
                title: "智能体",
                leadingTitle: "返回",
                onLeading: onBack,
                trailingTitle: store.agentsLoading ? "刷新中…" : "刷新",
                onTrailing: {
                    Task { await store.refreshAgents(force: true) }
                }
            )
            .accessibilityElement(children: .contain)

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
                        CCFormSection("智能体名册（只读）") {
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
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agents.row.\(agent.name)")
    }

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
