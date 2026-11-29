import SwiftUI

struct ProjectsPage: View {
    let data: Dashboard
    @EnvironmentObject var model: UsageModel
    @State private var selected = Set<String>()
    @State private var categoryChoices: [String: String] = [:]
    @Binding var search: String
    @State private var showSuggestions = true
    var suggestions: [ProjectSuggestion] {
        data.suggestions.filter { item in
            (model.source == "both" || item.source == model.source) &&
            (search.isEmpty || item.project.localizedCaseInsensitiveContains(search))
        }
    }
    var projects: [UsageGroup] {
        data.projects.filter { search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) }
    }
    var selectedSuggestions: [ProjectSuggestion] { suggestions.filter { selected.contains($0.id) } }
    func chosenCategory(_ suggestion: ProjectSuggestion) -> String { categoryChoices[suggestion.id] ?? suggestion.category }
    func save(_ items: [ProjectSuggestion]) {
        model.review(items, selections: categoryChoices) {
            for item in items {
                selected.remove(item.id)
                categoryChoices.removeValue(forKey: item.id)
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Search projects", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                Spacer()
                Button { model.exportReport() } label: { HStack(spacing: 5) { Image(systemName: "square.and.arrow.up"); Text("Export CSV") } }.buttonStyle(ToolbarButtonStyle())
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Suggested categories").font(.headline)
                            Text("\(suggestions.count) to review · based on local folder clues and your previous choices")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(showSuggestions ? "Hide" : "Show") { showSuggestions.toggle() }.buttonStyle(.borderless)
                    }
                    if showSuggestions {
                        Text("Suggestions do not determine the purpose of a task. Nothing changes until you accept or choose a category.")
                            .font(.caption).foregroundColor(.secondary)
                        if suggestions.isEmpty {
                            Text("No unambiguous suggestions for this selection. You can still set categories below.")
                                .font(.callout).foregroundColor(.secondary).padding(.vertical, 8)
                        } else {
                            HStack(spacing: 10) {
                                Button("Select all") { selected.formUnion(suggestions.map(\.id)) }
                                Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty)
                                Spacer()
                                Button("\(selectedSuggestions.contains { chosenCategory($0) != $0.category } ? "Save" : "Accept") selected (\(selectedSuggestions.count))") {
                                    save(selectedSuggestions)
                                }.buttonStyle(.borderedProminent).disabled(selectedSuggestions.isEmpty)
                            }
                            Divider()
                            LazyVStack(spacing: 0) {
                                ForEach(suggestions) { suggestion in
                                    HStack(spacing: 12) {
                                        Toggle("Select \(suggestion.project)", isOn: Binding(
                                            get: { selected.contains(suggestion.id) },
                                            set: { if $0 { selected.insert(suggestion.id) } else { selected.remove(suggestion.id) } }
                                        )).labelsHidden().accessibilityLabel("Select \(suggestion.project)")
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(suggestion.project).fontWeight(.medium).lineLimit(1)
                                                Text(sourceName(suggestion.source)).font(.caption2).foregroundColor(.secondary)
                                            }
                                            Text(suggestion.reason).font(.caption).foregroundColor(.secondary).lineLimit(2)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Picker("Category for \(suggestion.project)", selection: Binding(
                                            get: { chosenCategory(suggestion) },
                                            set: { categoryChoices[suggestion.id] = $0 }
                                        )) {
                                            Text("Work").tag("work")
                                            Text("Personal").tag("personal")
                                        }.pickerStyle(.segmented).labelsHidden().frame(width: 165)
                                            .accessibilityLabel("Category for \(suggestion.project)")
                                        Button(chosenCategory(suggestion) == suggestion.category ? "Accept" : "Save") {
                                            save([suggestion])
                                        }.frame(width: 68)
                                    }.padding(.vertical, 9)
                                    Divider()
                                }
                            }
                            Text("Suggestions cover all available history; the source and search controls apply here.")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Projects").font(.headline)
                            Text("Unassigned projects follow your default; thread assignments can override a project.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("New projects:").font(.caption).foregroundColor(.secondary)
                        Picker("Default category", selection: Binding(get: { data.defaultCategory }, set: { model.setDefault($0) })) {
                            Text("Work").tag("work"); Text("Personal").tag("personal")
                        }.labelsHidden().frame(width: 115)
                    }
                    Divider()
                    HStack {
                        Text("PROJECT").frame(maxWidth: .infinity, alignment: .leading)
                        Text("TOKENS").frame(width: 100, alignment: .trailing)
                        Text("CATEGORY").frame(width: 150, alignment: .trailing)
                    }.font(.caption2.bold()).foregroundColor(.secondary)
                    LazyVStack(spacing: 0) {
                        ForEach(projects) { project in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(project.label).fontWeight(.medium).lineLimit(1)
                                    Text(sourceName(project.source)).font(.caption).foregroundColor(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text(compact(project.total)).monospacedDigit().frame(width: 100, alignment: .trailing)
                                Menu {
                                    Button("Work") { model.assign(project, category: "work") }
                                    Button("Personal") { model.assign(project, category: "personal") }
                                    Divider()
                                    Button("Use default (\(data.defaultCategory.capitalized))") { model.assign(project, category: "default") }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text((project.category ?? data.defaultCategory).capitalized)
                                        if project.explicit != true { Text("· Default").foregroundColor(.secondary) }
                                    }.frame(width: 150, alignment: .trailing)
                                }.menuStyle(.borderlessButton)
                            }.font(.callout).padding(.vertical, 9)
                            Divider()
                        }
                    }
                    if projects.isEmpty { Text("No projects for this selection.").foregroundColor(.secondary).padding(.vertical, 12) }
                }
            }
        }
    }
}
