import SwiftUI
import ChunUI

/// Read-only list of MCP servers returned by `GET /v1/mcp/servers` (N-03).
/// Never displays or allows viewing environment variables or header values.
struct MCPServersView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(
                title: "MCP 服务器",
                leadingTitle: "返回",
                onLeading: onBack,
                trailingTitle: store.mcpServersLoading ? "刷新中…" : "刷新",
                onTrailing: {
                    Task { await store.refreshMCPServers(force: true) }
                }
            )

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
                        CCFormSection("已配置的 MCP 服务器（只读）") {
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

    private func serverRow(_ server: MCPServerInfo, isLast: Bool) -> some View {
        let conn = server.connectionSummary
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

            Text(conn.text)
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                .lineLimit(1)
                .truncationMode(conn.isURL ? .middle : .tail)
                .padding(.leading, 32)

            if server.hasEnv || server.hasHeaders || server.toolsFilterSummary != nil {
                HStack(spacing: 6) {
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
        .accessibilityIdentifier("mcp.row.\(server.name)")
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
