import SwiftUI
import AppKit

struct ConnectionsTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var filterText = ""

    private var filtered: [MihomoConnection] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.connections }
        return store.connections.filter { c in
            c.metadata.displayHost.lowercased().contains(q)
                || (c.metadata.process?.lowercased().contains(q) ?? false)
                || c.displayRule.lowercased().contains(q)
                || c.displayChain.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AetherGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField("过滤域名、进程、规则或链路…（右键可快速加规则）", text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                            .overlay(Capsule().strokeBorder(AetherTheme.specularRim, lineWidth: 0.7))
                    )

                    Text("\(filtered.count) 条")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .aetherGlassControl(in: Capsule(), interactive: false)

                    Button(role: .destructive) {
                        Task { await store.closeAllConnections() }
                    } label: {
                        Label("断开全部", systemImage: "xmark.circle")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(AetherTheme.coral)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .aetherGlassControl(in: Capsule(), tint: AetherTheme.coral, interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: false) {
                if store.hasTunConflictWarning {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AetherTheme.coral)
                        Text("TUN 未生效（被旧 Clash Verge 服务抢占路由），点击右侧一键接管即可恢复所有连接。")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Button("一键修复") {
                            Task { await store.installIndependentTunDaemon() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AetherTheme.coral)
                        .controlSize(.small)
                        .disabled(store.isDaemonBusy)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AetherTheme.coral.opacity(0.10))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AetherTheme.coral.opacity(0.32), lineWidth: 0.7))
                    )
                    .padding(.leading, 8)
                    .padding(.trailing, 20)
                    .padding(.bottom, 10)
                }

                LazyVStack(spacing: 7) {
                    ForEach(filtered) { conn in
                        ConnectionRowView(
                            conn: conn,
                            onClose: {
                                Task { await store.closeConnection(id: conn.id) }
                            },
                            onAddRule: { matchType, value, target in
                                Task { await store.addCustomRule(matchType: matchType, value: value, target: target, applyImmediately: true) }
                            },
                            onCopyHost: { host in
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(host, forType: .string)
                                store.showToast("已复制：\(host)")
                            }
                        )
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 20)
                .padding(.bottom, 22)
            }
        }
    }
}

private struct ConnectionRowView: View {
    let conn: MihomoConnection
    let onClose: () -> Void
    let onAddRule: (CustomRuleMatchType, String, CustomRuleTarget) -> Void
    let onCopyHost: (String) -> Void
    @State private var hovering = false

    private var isDirect: Bool {
        conn.chains.first == "DIRECT"
    }

    private var hasDomainHost: Bool {
        if let h = conn.metadata.host, !h.isEmpty { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(conn.metadata.displayHost)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                    if let port = conn.metadata.destinationPort {
                        Text(":\(port)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    if let net = conn.metadata.network?.uppercased() {
                        Text(net)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(AetherTheme.cardFill))
                    }
                }

                HStack(spacing: 8) {
                    if let proc = conn.metadata.process, !proc.isEmpty {
                        Label(proc, systemImage: "app.dashed")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(conn.displayRule)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(conn.displayChain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isDirect ? Color.secondary : AetherTheme.emerald)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isDirect ? AetherTheme.cardFill : AetherTheme.emeraldSoft))
                    .lineLimit(1)

                Text("↓ \(ByteFormatter.size(conn.download))  ↑ \(ByteFormatter.size(conn.upload))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if hovering {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(AetherTheme.cardHoverFill))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.68))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(AetherTheme.hairline, lineWidth: 0.6))
        )
        .contextMenu {
            if hasDomainHost, let host = conn.metadata.host {
                Button("域名加入「反重力·AI」通道") {
                    onAddRule(.domainSuffix, host, .ai)
                }
                Button("域名加入「日常海外」通道") {
                    onAddRule(.domainSuffix, host, .daily)
                }
                Button("域名加入直连 (DIRECT)") {
                    onAddRule(.domainSuffix, host, .direct)
                }
                Divider()
            }
            if let proc = conn.metadata.process, !proc.isEmpty {
                Button("进程「\(proc)」加入「反重力·AI」") {
                    onAddRule(.processName, proc, .ai)
                }
                Button("进程「\(proc)」加入直连 (DIRECT)") {
                    onAddRule(.processName, proc, .direct)
                }
                Divider()
            }
            Button("复制地址") {
                onCopyHost(conn.metadata.displayHost)
            }
            Button("断开此连接", role: .destructive) {
                onClose()
            }
        }
        .onHover { isHovering in
            withAnimation(.easeOut(duration: 0.16)) {
                hovering = isHovering
            }
        }
    }
}
