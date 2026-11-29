import SwiftUI

struct SearchResultsPage: View {
    let data: Dashboard
    let query: String
    let open: (Page) -> Void
    var projects: [UsageGroup] { data.projects.filter { $0.label.localizedCaseInsensitiveContains(query) } }
    var models: [UsageGroup] { data.models.filter { $0.label.localizedCaseInsensitiveContains(query) || $0.effort.localizedCaseInsensitiveContains(query) } }
    var rates: [UsageRate] { data.rates.filter { $0.model.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Projects and models use the selected filters; rates include all saved rates.")
                .font(.caption).foregroundColor(.secondary)
            if projects.isEmpty && models.isEmpty && rates.isEmpty {
                Card { Text("No matches for “\(query)”.").foregroundColor(.secondary) }
            }
            if !projects.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack { Text("Projects (\(projects.count))").font(.headline); Spacer(); Button("Review projects") { open(.projects) } }
                        ForEach(Array(projects.prefix(20))) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) { Text(item.label).fontWeight(.medium); Text(sourceName(item.source)).font(.caption).foregroundColor(.secondary) }
                                Spacer()
                                Text(compact(item.total)).monospacedDigit()
                                Text((item.category ?? data.defaultCategory).capitalized).foregroundColor(.secondary).frame(width: 80, alignment: .trailing)
                            }.font(.callout).padding(.vertical, 4)
                        }
                        if projects.count > 20 { Text("Showing the first 20 matches.").font(.caption).foregroundColor(.secondary) }
                    }
                }
            }
            if !models.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack { Text("Models and effort (\(models.count))").font(.headline); Spacer(); Button("View models") { open(.models) } }
                        ForEach(Array(models.prefix(20))) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label).fontWeight(.medium)
                                    Text("\(sourceName(item.source)) · \(item.effort.isEmpty ? "Unknown effort" : item.effort.capitalized)").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer(); Text(compact(item.total)).monospacedDigit()
                            }.font(.callout).padding(.vertical, 4)
                        }
                        if models.count > 20 { Text("Showing the first 20 matches.").font(.caption).foregroundColor(.secondary) }
                    }
                }
            }
            if !rates.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack { Text("Saved rates (\(rates.count))").font(.headline); Spacer(); Button("View rates") { open(.rates) } }
                        ForEach(Array(rates.prefix(20))) { item in
                            HStack { Text(item.model).fontWeight(.medium); Spacer(); Text("\(sourceName(item.source)) · \(item.managed ? "Default" : "Custom")").foregroundColor(.secondary) }
                                .font(.callout).padding(.vertical, 4)
                        }
                        if rates.count > 20 { Text("Showing the first 20 matches.").font(.caption).foregroundColor(.secondary) }
                    }
                }
            }
        }
    }
}
