import SwiftUI

struct FolderSettingsPage: View {
    @EnvironmentObject var model: UsageModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Folders for project suggestions").font(.headline)
                    Text("Choose folders that contain your Work or Personal projects. A more specific folder takes priority over its parent.")
                        .font(.callout).foregroundColor(.secondary)
                    HStack(spacing: 10) {
                        Button { model.chooseFolders(category: "work") } label: { Label("Add Work folder…", systemImage: "folder.badge.plus") }
                        Button { model.chooseFolders(category: "personal") } label: { Label("Add Personal folder…", systemImage: "folder.badge.plus") }
                    }.disabled(model.savingFolderRules)
                    if model.folderRules.isEmpty {
                        Text("No folders configured. Suggestions use local folder-name clues and previous project choices.")
                            .font(.callout).foregroundColor(.secondary).padding(.vertical, 8)
                    } else {
                        Divider()
                        ForEach(model.folderRules) { rule in
                            HStack(spacing: 12) {
                                Image(systemName: "folder").foregroundColor(.secondary)
                                Text(rule.path).font(.callout).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading).help(rule.path)
                                Picker("Category for \(rule.path)", selection: Binding(
                                    get: { rule.category }, set: { model.changeFolder(rule, category: $0) }
                                )) {
                                    Text("Work").tag("work")
                                    Text("Personal").tag("personal")
                                }.pickerStyle(.segmented).labelsHidden().frame(width: 165)
                                    .accessibilityLabel("Category for \(rule.path)")
                                Button("Remove") { model.removeFolder(rule) }
                                    .accessibilityLabel("Remove folder \(rule.path)")
                            }.disabled(model.savingFolderRules)
                            Divider()
                        }
                        Text("Unmatched folders are not automatically marked Personal. Existing project choices are never changed.")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Private and local").font(.headline)
                    Text("Folder rules stay on this Mac. Usage Lens checks available local session metadata in the background; it does not send paths or conversation content anywhere.")
                        .font(.callout).foregroundColor(.secondary)
                    if model.scanning { Text("Updating suggestions from local history…").font(.caption).foregroundColor(.secondary) }
                }
            }
        }
    }
}
