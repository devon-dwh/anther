import SwiftUI

struct LogsTabView: View {
    @Environment(ProxyStore.self) private var store
    @State private var searchText = ""
    @State private var levelFilter: String = "all"
    @State private var cachedLogs: [MihomoLogEntry] = []

    private let levels = ["all", "info", "warning", "error"]

    private func recomputeFilteredLogs() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [MihomoLogEntry] = []
        out.reserveCapacity(store.logEntries.count)
        for entry in store.logEntries.reversed() {
            let levelOK = (levelFilter == "all") || entry.type.lowercased().hasPrefix(levelFilter)
            guard levelOK else { continue }
            if !q.isEmpty {
                guard entry.payload.lowercased().contains(q) || entry.type.lowercased().contains(q) else { continue }
            }
            out.append(entry)
        }
        cachedLogs = out
    }

    var body: some View {
        VStack(spacing: 0) {
            AetherGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField("过滤域名、规则命中或错误…", text: $searchText)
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

                    Picker("级别", selection: $levelFilter) {
                        Text("全部").tag("all")
                        Text("INFO").tag("info")
                        Text("WARN").tag("warning")
                        Text("ERR").tag("error")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 196)

                    Button {
                        store.toggleLogsPaused()
                    } label: {
                        Label(store.isLogsPaused ? "继续" : "暂停", systemImage: store.isLogsPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(store.isLogsPaused ? AetherTheme.amber : .secondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .aetherGlassControl(in: Capsule(), tint: store.isLogsPaused ? AetherTheme.amber : nil, interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.clearLogs()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .aetherGlassControl(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("清空日志")
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            if cachedLogs.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text(store.isConnected ? (store.isLogsPaused ? "日志已暂停" : "等待内核日志流…") : "内核未连接")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(cachedLogs) { entry in
                            LogEntryRow(entry: entry)
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 20)
                    .padding(.bottom, 22)
                }
            }
        }
        .onAppear { recomputeFilteredLogs() }
        .onChange(of: store.logEntries.count) { _, _ in recomputeFilteredLogs() }
        .onChange(of: store.logEntries.last?.id) { _, _ in recomputeFilteredLogs() }
        .onChange(of: searchText) { _, _ in recomputeFilteredLogs() }
        .onChange(of: levelFilter) { _, _ in recomputeFilteredLogs() }
    }
}

private struct LogEntryRow: View {
    let entry: MihomoLogEntry

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var badgeColor: Color {
        switch entry.type.lowercased() {
        case "error": return AetherTheme.coral
        case "warning", "warn": return AetherTheme.amber
        default: return AetherTheme.sky
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.timeFormatter.string(from: entry.timestamp))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)

            Text(entry.type.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(badgeColor)
                .frame(width: 44, alignment: .leading)

            Text(entry.payload)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
    }
}
