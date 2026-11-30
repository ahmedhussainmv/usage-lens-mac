import SwiftUI
import Combine
import AppKit

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", insights = "Insights", models = "Models & effort", projects = "Projects", folders = "Project folders", rates = "Rates", about = "About & updates"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .insights: return "chart.xyaxis.line"
        case .models: return "cpu"
        case .projects: return "folder"
        case .folders: return "folder.badge.plus"
        case .rates: return "dollarsign.circle"
        case .about: return "info.circle"
        }
    }
    var subtitle: String {
        switch self {
        case .overview: return "A first look at your local Codex and Claude Code usage"
        case .insights: return "Daily activity, token mix and your most-used models"
        case .models: return "Compare models and reasoning effort"
        case .projects: return "Review project usage and Work or Personal categories"
        case .folders: return "Choose local folders for Work and Personal suggestions"
        case .rates: return "API-equivalent estimates. These are not subscription charges."
        case .about: return "Version, updates, feedback and how your data is handled"
        }
    }
}

let codexColor = Color(red: 0.30, green: 0.37, blue: 0.86)
let claudeColor = Color(red: 0.89, green: 0.43, blue: 0.18)
func sourceColor(_ source: String) -> Color { source == "claude" ? claudeColor : codexColor }
func sourceName(_ source: String) -> String { source == "claude" ? "Claude" : "Codex" }
func compact(_ value: Int64) -> String {
    let n = Double(value)
    if n >= 1_000_000_000 { return String(format: "%.2fB", n / 1_000_000_000) }
    if n >= 1_000_000 { return String(format: "%.2fM", n / 1_000_000) }
    if n >= 1_000 { return String(format: "%.1fK", n / 1_000) }
    return String(value)
}
func number(_ value: Int64) -> String { value.formatted(.number) }
func percent(_ value: Int64, _ total: Int64) -> String {
    total > 0 ? String(format: "%.1f%%", 100 * Double(value) / Double(total)) : "—"
}
func money(_ value: Double) -> String { value.formatted(.currency(code: "USD")) }

struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45)))
    }
}
struct NativeSidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        // Apple's sidebar material respects macOS appearance and accessibility settings.
        // https://developer.apple.com/documentation/appkit/nsvisualeffectview
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
struct FilterMenu: View {
    let title: String
    let options: [(String, String)]
    @Binding var selection: String
    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.1) { label, value in Text(label).tag(value) }
        }.labelsHidden().pickerStyle(.menu).help(title).accessibilityLabel(title)
    }
}

struct Sidebar: View {
    @Binding var page: Page
    @Binding var collapsed: Bool
    @EnvironmentObject var model: UsageModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                if !collapsed {
                    Image(systemName: "chart.bar.fill").font(.headline).foregroundColor(.white)
                        .frame(width: 32, height: 32).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Usage Lens").font(.headline)
                        Text("Codex + Claude Code").font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                Button { collapsed.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain).help(collapsed ? "Expand sidebar" : "Collapse sidebar")
                    .accessibilityLabel(collapsed ? "Expand sidebar" : "Collapse sidebar")
                    .frame(width: 24, height: 32)
            }.padding(.horizontal, collapsed ? 17 : 14).padding(.top, 24).padding(.bottom, 26)
            if !collapsed { Text("BROWSE").font(.caption2.bold()).foregroundColor(.secondary).padding(.horizontal, 20).padding(.bottom, 9) }
            ForEach(Page.allCases) { item in
                Button { page = item } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol).frame(width: 18)
                            .foregroundColor(page == item ? .accentColor : .secondary)
                        if !collapsed { Text(item.rawValue).lineLimit(1) }
                    }.font(.system(size: 13, weight: page == item ? .semibold : .medium))
                        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading).padding(.vertical, 8).padding(.horizontal, collapsed ? 0 : 10)
                        .background(page == item ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).padding(.horizontal, 9).help(item.rawValue).accessibilityLabel(item.rawValue)
            }
            Spacer()
            if collapsed {
                Menu {
                    Button("Automatic") { model.setAppearance("auto") }
                    Button("Light") { model.setAppearance("light") }
                    Button("Dark") { model.setAppearance("dark") }
                } label: { Image(systemName: "circle.lefthalf.filled").frame(maxWidth: .infinity) }
                    .menuStyle(.borderlessButton).help("Appearance").padding(.bottom, 18)
            } else {
                Text("APPEARANCE").font(.caption2.bold()).foregroundColor(.secondary).padding(.horizontal, 20)
                Picker("Appearance", selection: Binding(get: { model.appearance }, set: { model.setAppearance($0) })) {
                    Text("Auto").tag("auto"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).padding(.top, 7)
                Label("Local to this Mac", systemImage: "circle.fill").font(.caption).foregroundColor(.secondary)
                    .labelStyle(StatusLabelStyle()).padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
            }
        }.frame(width: collapsed ? 58 : 218).background(NativeSidebarBackground())
    }
}
struct StatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) { configuration.icon.font(.system(size: 7)).foregroundColor(.green); configuration.title }
    }
}

struct FilterBar: View {
    @EnvironmentObject var model: UsageModel
    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            FilterMenu(title: "Category", options: [("All categories","all"),("Work","work"),("Personal","personal")], selection: $model.category).frame(width: 145)
            FilterMenu(title: "Source", options: [("Both sources","both"),("Codex","codex"),("Claude","claude")], selection: $model.source).frame(width: 140)
            FilterMenu(title: "Period", options: [("All time","all"),("Last 24 hours","day"),("Last 7 days","week"),("Last 30 days","month")], selection: $model.period).frame(width: 145)
            Button { model.refresh() } label: { HStack(spacing: 5) { Image(systemName: "arrow.clockwise"); Text(model.scanning ? "Refreshing…" : "Refresh") } }
                .buttonStyle(.bordered).disabled(model.scanning)
        }.onChange(of: model.source) { _ in model.reload() }
            .onChange(of: model.category) { _ in model.reload() }
            .onChange(of: model.period) { _ in model.reload() }
    }
}

struct MainView: View {
    @StateObject private var model: UsageModel
    @EnvironmentObject private var updates: UpdateController
    @State private var page: Page = .overview
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @State private var search = ""
    @State private var projectSearch = ""
    @State private var modelSearch = ""
    @State private var rateSearch = ""
    @FocusState private var searchFocused: Bool
    private let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    init(initialPage: Page = .overview, initialSearch: String = "", model: UsageModel = UsageModel()) {
        _model = StateObject(wrappedValue: model)
        _page = State(initialValue: initialPage)
        _search = State(initialValue: initialSearch)
    }
    var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(page: $page, collapsed: $sidebarCollapsed)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 15) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(searching ? "Search" : page.rawValue).font(.title2.weight(.semibold))
                            Text(searching ? "Find projects, models and saved rates" : page.subtitle).font(.subheadline).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 10)
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                            TextField("Search Usage Lens", text: $search).textFieldStyle(.plain).focused($searchFocused)
                            if searching { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }.buttonStyle(.plain).help("Clear search") }
                        }.padding(.horizontal, 9).padding(.vertical, 6).frame(width: 210)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor).opacity(0.45)))
                    }
                    if searching || (page != .rates && page != .about && page != .folders) { FilterBar().padding(.top, 10) }
                }.padding(.horizontal, 26).padding(.top, 24).padding(.bottom, 16)
                Divider()
                ScrollView {
                    Group {
                        if let data = model.dashboard {
                            if searching {
                                SearchResultsPage(data: data, query: search.trimmingCharacters(in: .whitespacesAndNewlines), open: { target in
                                    let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
                                    search = ""
                                    switch target { case .projects: projectSearch = term; case .models: modelSearch = term; case .rates: rateSearch = term; default: break }
                                    page = target
                                })
                            } else {
                                switch page {
                                case .overview: OverviewPage(data: data)
                                case .insights: InsightsPage(data: data)
                                case .models: ModelsPage(data: data, search: $modelSearch)
                                case .projects: ProjectsPage(data: data, search: $projectSearch)
                                case .folders: FolderSettingsPage()
                                case .rates: RatesPage(data: data, search: $rateSearch)
                                case .about: AboutPage(data: data)
                                }
                            }
                        } else {
                            VStack(spacing: 12) { ProgressView(); Text("Loading local usage…").foregroundColor(.secondary) }
                                .frame(maxWidth: .infinity, minHeight: 250)
                        }
                    }.padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
                }
                Divider()
                HStack(spacing: 8) {
                    Circle().fill(model.error == nil ? Color.green : Color.red).frame(width: 7, height: 7)
                    Text(model.error ?? model.status).lineLimit(1).font(.caption).foregroundColor(.secondary)
                    Spacer()
                }.padding(.horizontal, 26).padding(.vertical, 10)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        }.frame(minWidth: 860, minHeight: 620).environmentObject(model)
            .onAppear { model.start() }.onReceive(timer) { _ in model.refresh() }
            .onReceive(model.$dashboard) { dashboard in
                if let dashboard, !model.engine.demo { updates.migrateLegacyPreference(dashboard.autoUpdate) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .usageLensFocusSearch)) { _ in searchFocused = true }
            .sheet(isPresented: Binding(get: { model.dashboard.map { !$0.onboarded } ?? false }, set: { _ in })) {
                OnboardingView().environmentObject(model)
            }
    }
}
struct OnboardingView: View {
    @EnvironmentObject var model: UsageModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a default category").font(.title2.bold())
            Text("Projects start in the category you choose. You can review suggestions or change individual projects at any time.")
                .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Personal") { model.setDefault("personal") }; Button("Work") { model.setDefault("work") }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 430)
    }
}

struct UsageLensApp: App {
    @StateObject private var updates = UpdateController()
    var body: some Scene {
        WindowGroup("Usage Lens") { MainView().environmentObject(updates) }.commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesButton(updates: updates) }
            CommandGroup(after: .textEditing) {
                Button("Search Usage Lens") { NotificationCenter.default.post(name: .usageLensFocusSearch, object: nil) }
                    .keyboardShortcut("f", modifiers: .command)
            }
        }
    }
}
extension Notification.Name { static let usageLensFocusSearch = Notification.Name("UsageLensFocusSearch") }

#if !USAGE_LENS_PREVIEW
@main struct UsageLensEntrypoint {
    static func main() {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--collect") else { UsageLensApp.main(); return }
        let database: String?
        if let index = args.firstIndex(of: "--database"), args.indices.contains(index + 1) { database = args[index + 1] }
        else { database = nil }
        let engine = LocalEngine(databaseOverride: database, useWidgets: false)
        do {
            guard let scan = try engine.call("scan", as: ScanResult.self) else { throw LocalError(message: "No scan result.") }
            print("Scan: files_read=\(scan.scan.filesRead) bytes_read=\(scan.scan.bytesRead) errors=\(scan.scan.errors) malformed=\(scan.scan.malformed) partial=\(scan.scan.partial)")
            for source in ["codex", "claude"] {
                if let report = try engine.call("summary", ["source":source,"category":"all"], as: Dashboard.self) {
                    print("\(source): responses/events=\(report.events) threads=\(report.threads) uncached=\(report.uncached) cache_read=\(report.cacheRead) cache_write=\(report.cacheWrite) output=\(report.output) incomplete=\(report.incomplete) undated=\(report.undated) excluded=\(report.excluded) conflicting_turns=\(report.conflictingTurns)")
                }
            }
        } catch {
            fputs("Usage Lens: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
#endif
