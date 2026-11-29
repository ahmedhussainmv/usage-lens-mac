import SwiftUI
import AppKit

struct RatesPage: View {
    let data: Dashboard
    @EnvironmentObject var model: UsageModel
    @Binding var search: String
    @State private var source = "codex"
    @State private var name = ""
    @State private var input = ""
    @State private var read = ""
    @State private var write = ""
    @State private var output = ""
    var matchingRates: [UsageRate] { data.rates.filter { search.isEmpty || $0.model.localizedCaseInsensitiveContains(search) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Search saved rates", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                Spacer()
                Button { model.refreshRates() } label: { Label(model.updatingRates ? "Updating…" : "Update default rates", systemImage: "arrow.clockwise") }
                    .disabled(model.updatingRates)
            }
            if !model.rateNote.isEmpty { Text(model.rateNote).font(.caption).foregroundColor(.secondary) }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Add or update a rate").font(.headline)
                    Text("USD per million tokens for an exact recorded model name. Custom rates are kept when defaults update.")
                        .font(.caption).foregroundColor(.secondary)
                    HStack {
                        Picker("Source", selection: $source) { Text("Codex").tag("codex"); Text("Claude").tag("claude") }
                            .labelsHidden().frame(width: 130)
                        TextField("Exact recorded model name", text: $name).textFieldStyle(.roundedBorder)
                    }
                    HStack(alignment: .bottom, spacing: 10) {
                        rateField("INPUT", value: $input)
                        rateField("CACHE READ", value: $read)
                        rateField("CACHE WRITE", value: $write)
                        rateField("OUTPUT", value: $output)
                        Button("Save rate") { model.saveRate(source: source, model: name, input: input, read: read, write: write, output: output) }
                            .buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 0) {
                    HStack { Text("Saved rates").font(.headline); Spacer(); Text("USD / 1M tokens").font(.caption).foregroundColor(.secondary) }.padding(.bottom, 12)
                    HStack {
                        Text("MODEL").frame(maxWidth: .infinity, alignment: .leading)
                        Text("INPUT").frame(width: 75, alignment: .trailing)
                        Text("CACHE READ").frame(width: 85, alignment: .trailing)
                        Text("CACHE WRITE").frame(width: 85, alignment: .trailing)
                        Text("OUTPUT").frame(width: 75, alignment: .trailing)
                    }.font(.caption2.bold()).foregroundColor(.secondary).padding(.bottom, 8)
                    Divider()
                    LazyVStack(spacing: 0) {
                        ForEach(matchingRates) { rate in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(rate.model).fontWeight(.medium).lineLimit(1)
                                    Text("\(sourceName(rate.source)) · \(rate.managed ? "Default" : "Custom")").font(.caption).foregroundColor(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text(formatRate(rate.input)).frame(width: 75, alignment: .trailing)
                                Text(formatRate(rate.cacheRead)).frame(width: 85, alignment: .trailing)
                                Text(formatRate(rate.cacheWrite)).frame(width: 85, alignment: .trailing)
                                Text(formatRate(rate.output)).frame(width: 75, alignment: .trailing)
                            }.font(.callout.monospacedDigit()).padding(.vertical, 9)
                            Divider()
                        }
                    }
                    if matchingRates.isEmpty {
                        Text(data.rates.isEmpty ? "No rates saved. All usage is currently unpriced." : "No rates match your search.")
                            .foregroundColor(.secondary).padding(.vertical, 20)
                    }
                }
            }
        }
    }
    func rateField(_ title: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2.bold()).foregroundColor(.secondary)
            TextField("0.00", text: value).textFieldStyle(.roundedBorder)
        }
    }
    func formatRate(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0"), let dot = text.firstIndex(of: "."), text.distance(from: dot, to: text.endIndex) > 3 { text.removeLast() }
        return text
    }
}

struct AboutPage: View {
    let data: Dashboard
    @EnvironmentObject var model: UsageModel
    var body: some View {
        VStack(spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Usage Lens").font(.title2.bold())
                            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") · open source (MIT)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(model.updateNote).font(.caption).foregroundColor(.secondary)
                    }
                    Text("A private, local view of your Codex and Claude Code usage.").foregroundColor(.secondary)
                    HStack {
                        Button(model.checkingUpdate ? "Checking…" : "Check for updates") { model.checkUpdate() }.disabled(model.checkingUpdate)
                        if let release = model.availableRelease, let url = URL(string: release.url) {
                            Button("Download update") { NSWorkspace.shared.open(url) }.buttonStyle(.borderedProminent)
                        }
                        Button("Send feedback…") { openFeedback() }
                        Button("View on GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/ahmedhussainmv/usage-lens-mac")!) }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Updates").font(.headline)
                    Toggle("Check for updates automatically when Usage Lens opens", isOn: Binding(
                        get: { data.autoUpdate }, set: { model.setting("auto_update", $0 ? "1" : "0") }))
                    Text("Off by default. An update check contacts the project's download page and sends the app version.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Privacy").font(.headline)
                    Text("Usage is read from local history and summarised in a local database. Prompts and responses are not stored.")
                    Text("Project suggestions use folder clues and your previous choices. They do not send usage data anywhere.")
                    Text("Rate and update checks use the network only when requested or enabled. There is no analytics account.")
                }.font(.callout).foregroundColor(.secondary)
            }
        }
    }
    func openFeedback() {
        var components = URLComponents(string: "https://github.com/ahmedhussainmv/usage-lens-mac/issues/new")!
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        components.queryItems = [URLQueryItem(name:"title", value:"Feedback: "), URLQueryItem(name:"body", value:"Usage Lens \(version) on macOS. Please do not include prompts, code or private project names.")]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }
}
