import SwiftUI

struct SourceBar: View {
    let codex: Int64
    let claude: Int64
    var body: some View {
        GeometryReader { geometry in
            let total = max(codex + claude, 1)
            HStack(spacing: 0) {
                codexColor.frame(width: geometry.size.width * CGFloat(codex) / CGFloat(total))
                claudeColor.frame(width: geometry.size.width * CGFloat(claude) / CGFloat(total))
            }.clipShape(Capsule())
        }.frame(height: 7)
    }
}
struct DailyChart: View {
    let days: [UsageDay]
    var body: some View {
        GeometryReader { geometry in
            let peak = max(days.map(\.tokens).max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(days) { day in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(day.id == days.last?.id ? codexColor : codexColor.opacity(0.28))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(day.tokens > 0 ? 3 : 1, geometry.size.height * CGFloat(day.tokens) / CGFloat(peak)))
                        .help("\(day.date): \(number(day.tokens)) tokens")
                        .accessibilityLabel("\(day.date), \(number(day.tokens)) tokens")
                }
            }.frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}
struct DailyCard: View {
    let data: Dashboard
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Daily tokens").font(.headline)
                        Text("Up to 14 local days within the selected period").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    let peak = data.days.map(\.tokens).max() ?? 0
                    let avg = data.days.isEmpty ? 0 : data.days.reduce(Int64(0)) { $0 + $1.tokens } / Int64(data.days.count)
                    ForEach([("PEAK",peak),("AVERAGE",avg),("TODAY",data.days.last?.tokens ?? 0)], id: \.0) { label, value in
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(label).font(.caption2.bold()).foregroundColor(.secondary)
                            Text(compact(value)).font(.headline.monospacedDigit())
                        }.frame(width: 75, alignment: .trailing)
                    }
                }
                DailyChart(days: data.days).frame(height: 130)
                HStack {
                    Text(data.days.first?.date ?? "")
                    Spacer()
                    Text(data.days.last?.date ?? "")
                }.font(.caption2).foregroundColor(.secondary)
            }
        }
    }
}
struct TokenMixCard: View {
    let data: Dashboard
    var values: [(String, Int64, Color)] {
        [("Uncached input",data.uncached,codexColor),("Cache reads",data.cacheRead,codexColor.opacity(0.48)),
         ("Cache writes",data.cacheWrite,.orange),("Output",data.output,.purple)]
    }
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 18) {
                Text("Token mix").font(.headline)
                HStack(spacing: 25) {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.13), lineWidth: 15)
                        ForEach(Array(values.enumerated()), id: \.offset) { index, item in
                            let total = max(data.tokens, 1)
                            let before = values.prefix(index).reduce(Int64(0)) { $0 + $1.1 }
                            Circle().trim(from: CGFloat(before) / CGFloat(total), to: CGFloat(before + item.1) / CGFloat(total))
                                .stroke(item.2, style: StrokeStyle(lineWidth: 15)).rotationEffect(.degrees(-90))
                        }
                        VStack(spacing: 3) { Text(compact(data.tokens)).font(.headline.monospacedDigit()); Text("total tokens").font(.caption2).foregroundColor(.secondary) }
                    }.frame(width: 132, height: 132)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(values, id: \.0) { title, value, color in
                            HStack(alignment: .top, spacing: 7) {
                                Circle().fill(color).frame(width: 7, height: 7).padding(.top, 5)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title).font(.caption.bold())
                                    Text("\(compact(value)) · \(percent(value, data.tokens))").font(.caption2).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
struct TopModelsCard: View {
    let data: Dashboard
    var rows: [(String, String, Int64)] {
        var values: [String: (String, String, Int64)] = [:]
        for item in data.models {
            let key = item.source + "\u{1f}" + item.label
            values[key] = (item.label, item.source, (values[key]?.2 ?? 0) + item.total)
        }
        return values.values.sorted { $0.2 > $1.2 }.prefix(5).map { $0 }
    }
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 13) {
                Text("Top models").font(.headline)
                if rows.isEmpty { Text("No usage for this selection.").foregroundColor(.secondary).font(.caption) }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(spacing: 5) {
                        HStack {
                            Text(row.0).font(.caption.bold()).lineLimit(1)
                            Spacer()
                            Text("\(sourceName(row.1)) · \(compact(row.2))").font(.caption).foregroundColor(.secondary)
                        }
                        GeometryReader { geometry in
                            Capsule().fill(sourceColor(row.1)).frame(width: geometry.size.width * CGFloat(row.2) / CGFloat(max(rows.first?.2 ?? 1,1)))
                        }.frame(height: 5)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct OverviewPage: View {
    let data: Dashboard
    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Total tokens").font(.caption).foregroundColor(.secondary)
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(compact(data.tokens)).font(.system(size: 35, weight: .bold)).monospacedDigit()
                                Text("\(number(data.tokens)) tokens").font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .leading) { Text("Threads").font(.caption2); Text(number(data.threads)).font(.headline) }
                            VStack(alignment: .leading) { Text("Records").font(.caption2); Text(number(data.events)).font(.headline) }.padding(.leading, 12)
                        }
                        SourceBar(codex: data.sourceTotals["codex"] ?? 0, claude: data.sourceTotals["claude"] ?? 0)
                        HStack {
                            Label("Codex \(compact(data.sourceTotals["codex"] ?? 0))", systemImage: "circle.fill").foregroundColor(codexColor)
                            Spacer()
                            Label("Claude \(compact(data.sourceTotals["claude"] ?? 0))", systemImage: "circle.fill").foregroundColor(claudeColor)
                        }.font(.caption2)
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("API-equivalent estimate").font(.caption).foregroundColor(.secondary)
                        Text(data.events == 0 || data.unpriced == data.events ? "—" : money(data.estimate))
                            .font(.system(size: 35, weight: .bold)).monospacedDigit()
                        Text(data.unpriced > 0 ? "Partial estimate · not a bill" : "From your rates · not a bill").font(.caption).foregroundColor(.secondary)
                        let work = data.split.first { $0.category == "work" }?.tokens ?? 0
                        let personal = data.split.first { $0.category == "personal" }?.tokens ?? 0
                        SourceBar(codex: work, claude: personal)
                        Text("Work \(compact(work))   ·   Personal \(compact(personal))").font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
            DailyCard(data: data)
            HStack(alignment: .top, spacing: 14) { TokenMixCard(data: data); TopModelsCard(data: data) }
            Diagnostics(data: data)
        }
    }
}
struct Diagnostics: View {
    let data: Dashboard
    var notes: [String] {
        var n: [String] = []
        if data.incomplete > 0 { n.append("\(number(data.incomplete)) incomplete") }
        if data.excluded > 0 { n.append("\(number(data.excluded)) excluded") }
        if data.conflictingTurns > 0 { n.append("\(number(data.conflictingTurns)) conflicting turns") }
        if data.undated > 0 { n.append("\(number(data.undated)) undated") }
        if data.reasoning > 0 { n.append("\(compact(data.reasoning)) reasoning tokens included in output") }
        return n
    }
    var body: some View {
        if !notes.isEmpty { Text(notes.joined(separator: " · ")).font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
    }
}
struct InsightsPage: View {
    let data: Dashboard
    var body: some View {
        VStack(spacing: 14) {
            DailyCard(data: data)
            HStack(alignment: .top, spacing: 14) { TokenMixCard(data: data); TopModelsCard(data: data) }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Work and Personal").font(.headline)
                    Text("Based on your project categories; unassigned projects follow your default.").font(.caption).foregroundColor(.secondary)
                    ForEach(data.split) { row in
                        HStack { Text(row.category.capitalized); Spacer(); Text("\(compact(row.tokens)) tokens · \(number(row.threads)) threads").monospacedDigit() }.font(.callout)
                    }
                }
            }
            Diagnostics(data: data)
        }
    }
}
struct ModelsPage: View {
    let data: Dashboard
    @Binding var search: String
    var models: [UsageGroup] { data.models.filter { search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) || $0.effort.localizedCaseInsensitiveContains(search) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
          TextField("Search models and effort", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
          Card {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("MODEL / EFFORT").frame(maxWidth: .infinity, alignment: .leading)
                    Text("RECORDS").frame(width: 85, alignment: .trailing)
                    Text("INPUT").frame(width: 100, alignment: .trailing)
                    Text("CACHED").frame(width: 100, alignment: .trailing)
                    Text("OUTPUT").frame(width: 100, alignment: .trailing)
                }.font(.caption2.bold()).foregroundColor(.secondary).padding(.vertical, 10)
                Divider()
                LazyVStack(spacing: 0) {
                    ForEach(models) { row in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.label).fontWeight(.medium).lineLimit(1)
                                Text("\(sourceName(row.source)) · \(row.effort.isEmpty ? "Unknown effort" : row.effort.capitalized)").font(.caption).foregroundColor(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(number(row.events)).frame(width: 85, alignment: .trailing)
                            Text(compact(row.uncached)).frame(width: 100, alignment: .trailing)
                            Text(compact(row.cacheRead + row.cacheWrite)).frame(width: 100, alignment: .trailing)
                            Text(compact(row.output)).frame(width: 100, alignment: .trailing)
                        }.font(.callout.monospacedDigit()).padding(.vertical, 10)
                        Divider()
                    }
                }
                if models.isEmpty { Text("No models for this selection.").foregroundColor(.secondary).padding(.vertical, 20) }
            }
          }
        }
    }
}
