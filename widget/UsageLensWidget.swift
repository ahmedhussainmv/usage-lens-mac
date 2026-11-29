import Foundation
import SwiftUI
import WidgetKit

// The containing app writes only local aggregate counters to this shared file.
struct UsageDay: Decodable, Identifiable {
    let date: String
    let tokens: Int64
    var id: String { date }
}
struct UsageGroup: Decodable, Identifiable {
    let name: String
    let source: String
    let tokens: Int64
    var id: String { source + ":" + name }
}
struct UsageSnapshot: Decodable {
    let version: Int
    let updatedAt: TimeInterval
    let tokens: Int64
    let todayTokens: Int64
    let todayDate: String
    let threads: Int64
    let records: Int64
    let codexTokens: Int64
    let claudeTokens: Int64
    let cacheRead: Int64
    let workTokens: Int64
    let personalTokens: Int64
    let estimate: Double?
    let estimatePartial: Bool
    let days: [UsageDay]
    let topModels: [UsageGroup]
    let topProjects: [UsageGroup]

    static func load() -> UsageSnapshot? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "UsageLensAppGroup") as? String,
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let data = try? Data(contentsOf: root.appendingPathComponent("usage-snapshot.json")) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let snapshot = try? decoder.decode(UsageSnapshot.self, from: data), snapshot.version == 1 else { return nil }
        return snapshot
    }

    var isToday: Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return todayDate == formatter.string(from: Date())
    }
}

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot?
}
struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { UsageEntry(date: Date(), snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(UsageEntry(date: Date(), snapshot: UsageSnapshot.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        completion(Timeline(entries: [UsageEntry(date: now, snapshot: UsageSnapshot.load())],
                            policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

private let codexColor = Color(red: 0.30, green: 0.37, blue: 0.86)
private let claudeColor = Color(red: 0.89, green: 0.43, blue: 0.18)
private func sourceColor(_ source: String) -> Color { source == "claude" ? claudeColor : codexColor }
private func compact(_ value: Int64) -> String {
    let amount = Double(value)
    if amount >= 1_000_000_000 { return String(format: "%.2fB", amount / 1_000_000_000) }
    if amount >= 1_000_000 { return String(format: "%.2fM", amount / 1_000_000) }
    if amount >= 1_000 { return String(format: "%.1fK", amount / 1_000) }
    return String(value)
}
private func percent(_ n: Int64, _ total: Int64) -> String {
    guard total > 0 else { return "—" }
    return String(format: "%.1f%%", 100 * Double(n) / Double(total))
}

struct Header: View {
    let title: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chart.bar.xaxis").foregroundStyle(codexColor)
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 0)
        }.font(.caption)
    }
}
struct Freshness: View {
    let snapshot: UsageSnapshot
    var body: some View {
        HStack(spacing: 3) {
            Text("Updated")
            Text(Date(timeIntervalSince1970: snapshot.updatedAt), style: .relative)
            Text("ago")
        }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }
}
struct EmptyUsage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Header(title: "Usage Lens")
            Spacer()
            Text("Open Usage Lens").font(.headline)
            Text("Your local usage will appear here after a refresh.").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
struct MiniBars: View {
    let days: [UsageDay]
    var body: some View {
        let maxValue = max(days.map(\.tokens).max() ?? 0, 1)
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(days.suffix(14).enumerated()), id: \.element.id) { index, day in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(index == min(days.count, 14) - 1 ? codexColor : codexColor.opacity(0.25))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(day.tokens > 0 ? 3 : 1, geometry.size.height * CGFloat(day.tokens) / CGFloat(maxValue)))
                        .accessibilityLabel("\(day.date): \(day.tokens) tokens")
                }
            }.frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}
struct SourceSplit: View {
    let snapshot: UsageSnapshot
    var body: some View {
        GeometryReader { geometry in
            let total = max(snapshot.codexTokens + snapshot.claudeTokens, 1)
            HStack(spacing: 2) {
                if snapshot.codexTokens > 0 { codexColor.frame(width: geometry.size.width * CGFloat(snapshot.codexTokens) / CGFloat(total)) }
                if snapshot.claudeTokens > 0 { claudeColor }
            }.clipShape(Capsule())
        }.frame(height: 6)
    }
}

struct OverviewView: View {
    @Environment(\.widgetFamily) var family
    let entry: UsageEntry
    var body: some View {
        Group {
            if let s = entry.snapshot {
                VStack(alignment: .leading, spacing: 9) {
                    HStack { Header(title: "Usage Lens"); Text("All time").font(.caption2).foregroundStyle(.secondary) }
                    HStack(alignment: .firstTextBaseline) {
                        Text(compact(s.tokens)).font(.system(size: family == .systemSmall ? 29 : 34, weight: .bold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
                        if family != .systemSmall { Spacer(); Text("\(s.threads) threads").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text("tokens recorded").font(.caption).foregroundStyle(.secondary)
                    SourceSplit(snapshot: s)
                    if family != .systemSmall {
                        HStack {
                            Label("Codex \(compact(s.codexTokens))", systemImage: "square.fill").foregroundStyle(codexColor)
                            Spacer()
                            Label("Claude \(compact(s.claudeTokens))", systemImage: "square.fill").foregroundStyle(claudeColor)
                        }.font(.caption2).lineLimit(1)
                        MiniBars(days: s.days).frame(maxHeight: family == .systemLarge ? 90 : 48)
                    }
                    if family == .systemLarge {
                        Divider()
                        ForEach(s.topProjects) { project in
                            HStack { Text(project.name).lineLimit(1); Spacer(); Text(compact(project.tokens)).foregroundStyle(.secondary) }.font(.caption)
                        }
                    }
                    Spacer(minLength: 0)
                    Freshness(snapshot: s)
                }
            } else { EmptyUsage() }
        }.containerBackground(.background, for: .widget)
    }
}
struct TodayView: View {
    @Environment(\.widgetFamily) var family
    let entry: UsageEntry
    var body: some View {
        Group {
            if let s = entry.snapshot {
                VStack(alignment: .leading, spacing: 7) {
                    Header(title: "Today")
                    if s.isToday {
                        Text(compact(s.todayTokens)).font(.system(size: 32, weight: .bold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
                        Text("tokens today").font(.caption).foregroundStyle(.secondary)
                        MiniBars(days: s.days).frame(maxHeight: family == .systemSmall ? 48 : 68)
                    } else {
                        Text("Open Usage Lens").font(.headline)
                        Text("Today’s usage needs a refresh.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Freshness(snapshot: s)
                }
            } else { EmptyUsage() }
        }.containerBackground(.background, for: .widget)
    }
}
struct CacheView: View {
    let entry: UsageEntry
    var body: some View {
        Group {
            if let s = entry.snapshot {
                VStack(alignment: .leading) {
                    Header(title: "Cache reads")
                    Spacer()
                    ZStack {
                        Circle().stroke(codexColor.opacity(0.16), lineWidth: 8)
                        Circle().trim(from: 0, to: s.tokens > 0 ? min(1, CGFloat(s.cacheRead) / CGFloat(s.tokens)) : 0)
                            .stroke(codexColor, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text(percent(s.cacheRead, s.tokens)).font(.headline).minimumScaleFactor(0.6)
                    }.frame(width: 74, height: 74).frame(maxWidth: .infinity)
                    Spacer()
                    Text("of all tokens").font(.caption).foregroundStyle(.secondary)
                    Freshness(snapshot: s)
                }
            } else { EmptyUsage() }
        }.containerBackground(.background, for: .widget)
    }
}
struct ModelsView: View {
    let entry: UsageEntry
    var body: some View {
        Group {
            if let s = entry.snapshot {
                VStack(alignment: .leading, spacing: 9) {
                    Header(title: "Top models")
                    if s.topModels.isEmpty { Text("No recorded usage").font(.caption).foregroundStyle(.secondary) }
                    ForEach(s.topModels) { model in
                        VStack(spacing: 3) {
                            HStack { Text(model.name).lineLimit(1); Spacer(); Text(compact(model.tokens)).foregroundStyle(.secondary) }.font(.caption)
                            GeometryReader { geometry in
                                let top = max(s.topModels.first?.tokens ?? 0, 1)
                                Capsule().fill(sourceColor(model.source)).frame(width: geometry.size.width * CGFloat(model.tokens) / CGFloat(top))
                            }.frame(height: 4)
                        }
                    }
                    Spacer(minLength: 0)
                    Freshness(snapshot: s)
                }
            } else { EmptyUsage() }
        }.containerBackground(.background, for: .widget)
    }
}
struct SplitView: View {
    let entry: UsageEntry
    var body: some View {
        Group {
            if let s = entry.snapshot {
                VStack(alignment: .leading, spacing: 9) {
                    Header(title: "Work · Personal")
                    Spacer()
                    HStack(alignment: .bottom, spacing: 16) {
                        VStack(alignment: .leading) { Text(percent(s.workTokens, s.workTokens+s.personalTokens)).font(.headline); Text("Work").font(.caption).foregroundStyle(.secondary) }
                        VStack(alignment: .leading) { Text(percent(s.personalTokens, s.workTokens+s.personalTokens)).font(.headline); Text("Personal").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Freshness(snapshot: s)
                }
            } else { EmptyUsage() }
        }.containerBackground(.background, for: .widget)
    }
}

struct OverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsageLensOverview", provider: UsageProvider()) { OverviewView(entry: $0) }
            .configurationDisplayName("Usage overview").description("Local Codex and Claude usage.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsageLensToday", provider: UsageProvider()) { TodayView(entry: $0) }
            .configurationDisplayName("Today’s usage").description("Today’s tokens and the last 14 days.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
struct CacheWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsageLensCache", provider: UsageProvider()) { CacheView(entry: $0) }
            .configurationDisplayName("Cache reads").description("Cached input as a share of recorded tokens.")
            .supportedFamilies([.systemSmall])
    }
}
struct ModelsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsageLensModels", provider: UsageProvider()) { ModelsView(entry: $0) }
            .configurationDisplayName("Top models").description("Your most-used models by tokens.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}
struct SplitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsageLensSplit", provider: UsageProvider()) { SplitView(entry: $0) }
            .configurationDisplayName("Work and Personal").description("The category split from your local usage.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main struct UsageLensWidgets: WidgetBundle {
    var body: some Widget { OverviewWidget(); TodayWidget(); CacheWidget(); ModelsWidget(); SplitWidget() }
}
