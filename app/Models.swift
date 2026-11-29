import Foundation
import AppKit
import WidgetKit

struct UsageGroup: Decodable, Identifiable {
    let label: String
    let source: String
    let effort: String
    let events: Int64
    let uncached: Int64
    let cacheRead: Int64
    let cacheWrite: Int64
    let output: Int64
    let category: String?
    let explicit: Bool?
    var total: Int64 { uncached + cacheRead + cacheWrite + output }
    var id: String { source + "\u{1f}" + label + "\u{1f}" + effort }
    var projectID: String { source + "\u{1f}" + label }
}
struct UsageDay: Decodable, Identifiable {
    let date: String
    let tokens: Int64
    var id: String { date }
}
struct CategorySplit: Decodable, Identifiable {
    let category: String
    let tokens: Int64
    let events: Int64
    let threads: Int64
    let estimate: Double
    let unpriced: Int64
    var id: String { category }
}
struct ProjectSuggestion: Decodable, Identifiable {
    let source: String
    let project: String
    let category: String
    let reason: String
    var id: String { source + "\u{1f}" + project }
}
struct UsageRate: Decodable, Identifiable {
    let source: String
    let model: String
    let input: Double
    let cacheRead: Double
    let cacheWrite: Double
    let output: Double
    let managed: Bool
    var id: String { source + "\u{1f}" + model }
}
struct Dashboard: Decodable {
    let events: Int64
    let threads: Int64
    let uncached: Int64
    let cacheRead: Int64
    let cacheWrite: Int64
    let output: Int64
    let reasoning: Int64
    let incomplete: Int64
    let undated: Int64
    let unpriced: Int64
    let excluded: Int64
    let conflictingTurns: Int64
    let estimate: Double
    let sourceTotals: [String: Int64]
    let models: [UsageGroup]
    let projects: [UsageGroup]
    let efforts: [UsageGroup]
    let days: [UsageDay]
    let split: [CategorySplit]
    let defaultCategory: String
    let onboarded: Bool
    let suggestions: [ProjectSuggestion]
    let rates: [UsageRate]
    let appearance: String
    let autoUpdate: Bool
    var tokens: Int64 { uncached + cacheRead + cacheWrite + output }
}
struct ScanInfo: Decodable {
    let codexPresent: Bool
    let archivePresent: Bool
    let claudePresent: Bool
    let filesRead: UInt64
    let bytesRead: UInt64
    let errors: UInt64
    let malformed: UInt64
    let partial: UInt64
}
struct ScanResult: Decodable { let scan: ScanInfo; let pricingOk: Bool; let widgetOk: Bool }
struct OperationResult: Decodable { let widgetOk: Bool?; let accepted: Int? }
struct FolderRule: Codable, Equatable, Identifiable {
    let path: String
    let category: String
    var id: String { path }
}
struct Preferences: Decodable { let appearance: String; let folderRules: [FolderRule] }
struct FolderRulesResult: Decodable { let folderRules: [FolderRule]; let revision: Int64 }
struct RateUpdateResult: Decodable {
    let added: Int
    let updated: Int
    let customPreserved: Int
    let newerAlreadyInstalled: Bool
}
struct ReleaseInfo: Decodable { let version: String; let url: String; let notes: String }
struct ReportRow: Decodable {
    let category: String; let source: String; let project: String; let model: String
    let events: Int64; let uncached: Int64; let cacheRead: Int64; let cacheWrite: Int64; let output: Int64
    let estimate: Double
}
private struct Reply<T: Decodable>: Decodable { let ok: Bool; let data: T?; let error: String? }
struct LocalError: LocalizedError { let message: String; var errorDescription: String? { message } }

struct LocalEngine {
    let home: String
    let database: String
    let demo: Bool
    let widgetDir: String?

    init(databaseOverride: String? = nil, useWidgets: Bool = true) {
        let environment = ProcessInfo.processInfo.environment
        home = NSHomeDirectory()
        demo = ProcessInfo.processInfo.arguments.contains("--demo")
        let directory: URL
        if demo {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("usage-lens-demo-" + UUID().uuidString)
        } else if let custom = environment["USAGE_LENS_DATA_DIR"], !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Library/Application Support/Usage Lens Mac", isDirectory: true)
        }
        database = databaseOverride ?? directory.appendingPathComponent("usage.sqlite").path
        let group = Bundle.main.object(forInfoDictionaryKey: "UsageLensAppGroup") as? String ?? "3DU8NHP73Z.io.github.ahmedhussainmv.usage-lens"
        widgetDir = demo || !useWidgets ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.path
    }

    func call<T: Decodable>(_ operation: String, _ arguments: [String: Any] = [:], as: T.Type) throws -> T? {
        var request: [String: Any] = ["operation": operation, "database": database, "home": home, "demo": demo]
        if let widgetDir { request["widget_dir"] = widgetDir }
        for (key, value) in arguments { request[key] = value }
        let data = try JSONSerialization.data(withJSONObject: request)
        guard let string = String(data: data, encoding: .utf8) else { throw LocalError(message: "Could not prepare the local request.") }
        let pointer = string.withCString { usage_lens_call($0) }
        guard let pointer else { throw LocalError(message: "The local engine returned no response.") }
        defer { usage_lens_free(pointer) }
        let response = Data(String(cString: pointer).utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let reply = try decoder.decode(Reply<T>.self, from: response)
        guard reply.ok else { throw LocalError(message: reply.error ?? "The local operation failed.") }
        return reply.data
    }
}

final class UsageModel: ObservableObject {
    let engine: LocalEngine
    @Published var dashboard: Dashboard?
    @Published private(set) var appearance = "auto"
    @Published private(set) var folderRules: [FolderRule] = []
    @Published private(set) var savingFolderRules = false
    @Published var source = "both"
    @Published var category = "all"
    @Published var period = "all"
    @Published var status = "Preparing local history…"
    @Published var error: String?
    @Published var scanning = false
    @Published var updatingRates = false
    @Published var checkingUpdate = false
    @Published var updateNote = ""
    @Published var availableRelease: ReleaseInfo?
    @Published var rateNote = ""
    private let reportQueue = DispatchQueue(label: "usage-lens.report", qos: .utility)
    private let settingsQueue = DispatchQueue(label: "usage-lens.settings", qos: .utility)
    private let generationLock = NSLock()
    private var generation = 0
    private var appearanceGeneration = 0
    private var savedAppearance = "auto"
    private var preferencesRequested = false
    private var savedFolderRules: [FolderRule] = []
    private var rescanAfterCurrent = false
    private var started = false
    private var checkedAutomaticUpdate = false

    init(engine: LocalEngine = LocalEngine()) { self.engine = engine }

    var filter: [String: Any] {
        var result: [String: Any] = ["source": source, "category": category]
        let seconds: Double? = ["day": 86400, "week": 604800, "month": 2592000][period]
        if let seconds { result["since"] = Int64(Date().timeIntervalSince1970 - seconds) }
        return result
    }

    func start() {
        guard !started else { return }
        started = true
        if !engine.demo && FileManager.default.fileExists(atPath: engine.database) {
            loadPreferences()
            reload()
        }
        refresh()
    }
    func reload() {
        generationLock.lock()
        generation += 1
        let current = generation
        generationLock.unlock()
        let filter = self.filter, engine = self.engine
        reportQueue.async {
            self.generationLock.lock()
            let needed = current == self.generation
            self.generationLock.unlock()
            guard needed else { return }
            let result = Result { try engine.call("summary", filter, as: Dashboard.self) }
            DispatchQueue.main.async {
                self.generationLock.lock()
                let stillNeeded = current == self.generation
                self.generationLock.unlock()
                guard stillNeeded else { return }
                switch result {
                case .success(let value):
                    self.dashboard = value
                    if let value, !self.checkedAutomaticUpdate {
                        self.checkedAutomaticUpdate = true
                        if value.autoUpdate { self.checkUpdate(manual: false) }
                    }
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }
    func refresh() {
        guard !scanning else { return }
        scanning = true
        status = engine.demo ? "Preparing demo data…" : "Scanning local histories in the background…"
        let engine = self.engine
        DispatchQueue.global(qos: .background).async {
            let result = Result { try engine.call("scan", as: ScanResult.self) }
            DispatchQueue.main.async {
                self.scanning = false
                switch result {
                case .success(let value):
                    guard let value else { self.error = "The scan returned no status."; return }
                    var notes: [String] = []
                    if !engine.demo {
                        if !value.scan.codexPresent && !value.scan.archivePresent { notes.append("Codex history unavailable") }
                        if !value.scan.claudePresent { notes.append("Claude history unavailable") }
                        if value.scan.errors > 0 { notes.append("\(value.scan.errors) unreadable files") }
                        if value.scan.malformed > 0 { notes.append("\(value.scan.malformed) malformed lines skipped") }
                        if !value.widgetOk { notes.append("Widget summary unavailable") }
                        if !value.pricingOk { notes.append("Default rates unavailable") }
                    }
                    self.error = nil
                    let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
                    self.status = engine.demo ? "Demo data · nothing is read from this Mac" : "Updated \(stamp) · " + (notes.isEmpty ? "Local only" : notes.joined(separator: " · "))
                    self.loadPreferences()
                    self.reloadWidgets()
                    self.reload()
                    if self.rescanAfterCurrent {
                        self.rescanAfterCurrent = false
                        self.refresh()
                    }
                case .failure(let error): self.error = error.localizedDescription; self.status = "Could not refresh local history"
                }
            }
        }
    }
    private func reloadWidgets() {
        if !engine.demo { WidgetCenter.shared.reloadAllTimelines() }
    }
    func action(_ operation: String, _ arguments: [String: Any], finished: (() -> Void)? = nil) {
        let engine = self.engine
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try engine.call(operation, arguments, as: OperationResult.self) }
            DispatchQueue.main.async {
                switch result {
                case .success: self.error = nil; self.reloadWidgets(); self.reload(); finished?()
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }
    func assign(_ project: UsageGroup, category: String) {
        action("assign", ["source": project.source, "project": project.label, "category": category])
    }
    func review(_ items: [ProjectSuggestion], selections: [String: String], finished: @escaping () -> Void) {
        guard !items.isEmpty else { return }
        let choices = items.map { item in
            ["source": item.source, "project": item.project, "suggested": item.category,
             "selected": selections[item.id] ?? item.category]
        }
        action("review_suggestions", ["choices": choices], finished: finished)
    }
    func setDefault(_ category: String) { action("set_default", ["category": category]) }
    private func applyAppearance(_ value: String) {
        appearance = value
        switch value {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    private func loadPreferences() {
        guard !preferencesRequested else { return }
        preferencesRequested = true
        let current = appearanceGeneration, engine = self.engine
        settingsQueue.async {
            let result = Result { try engine.call("preferences", as: Preferences.self) }
            DispatchQueue.main.async {
                switch result {
                case .success(let preferences):
                    guard let preferences else { return }
                    self.savedAppearance = preferences.appearance
                    self.savedFolderRules = preferences.folderRules
                    if !self.savingFolderRules { self.folderRules = preferences.folderRules }
                    if current == self.appearanceGeneration { self.applyAppearance(preferences.appearance) }
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }
    func setAppearance(_ value: String) {
        guard ["auto", "light", "dark"].contains(value), value != appearance else { return }
        appearanceGeneration += 1
        let current = appearanceGeneration, engine = self.engine
        applyAppearance(value)
        settingsQueue.async {
            let result = Result { try engine.call("set_setting", ["key": "appearance", "value": value], as: OperationResult.self) }
            DispatchQueue.main.async {
                switch result {
                case .success: self.savedAppearance = value
                case .failure(let error):
                    if current == self.appearanceGeneration { self.applyAppearance(self.savedAppearance) }
                    self.error = error.localizedDescription
                }
            }
        }
    }
    func setting(_ key: String, _ value: String) { action("set_setting", ["key": key, "value": value]) }
    func chooseFolders(category: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose folders containing \(category) projects."
        panel.begin { response in
            guard response == .OK else { return }
            var updated = self.folderRules
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                updated.removeAll { $0.path == path }
                updated.append(FolderRule(path: path, category: category))
            }
            self.saveFolderRules(updated)
        }
    }
    func changeFolder(_ rule: FolderRule, category: String) {
        saveFolderRules(folderRules.map { $0.path == rule.path ? FolderRule(path: rule.path, category: category) : $0 })
    }
    func removeFolder(_ rule: FolderRule) { saveFolderRules(folderRules.filter { $0.path != rule.path }) }
    private func saveFolderRules(_ rules: [FolderRule]) {
        guard !savingFolderRules else { return }
        savingFolderRules = true
        folderRules = rules
        let engine = self.engine
        let values = rules.map { ["path": $0.path, "category": $0.category] }
        settingsQueue.async {
            let result = Result { try engine.call("set_folder_rules", ["rules": values], as: FolderRulesResult.self) }
            DispatchQueue.main.async {
                self.savingFolderRules = false
                switch result {
                case .success(let value):
                    guard let value else { self.folderRules = self.savedFolderRules; self.error = "Could not save folder rules."; return }
                    self.savedFolderRules = value.folderRules
                    self.folderRules = value.folderRules
                    self.error = nil
                    self.reload()
                    if self.scanning { self.rescanAfterCurrent = true } else { self.refresh() }
                case .failure(let error): self.folderRules = self.savedFolderRules; self.error = error.localizedDescription
                }
            }
        }
    }
    func saveRate(source: String, model: String, input: String, read: String, write: String, output: String) {
        guard let i = Double(input), let r = Double(read), let w = Double(write), let o = Double(output),
              [i, r, w, o].allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            error = "Enter four non-negative rates."; return
        }
        action("save_rate", ["source":source,"model":model,"input":i,"cache_read":r,"cache_write":w,"output":o])
    }
    func refreshRates() {
        guard !updatingRates else { return }
        updatingRates = true; rateNote = "Fetching public provider prices; no usage data is sent."
        let engine = self.engine
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try engine.call("refresh_rates", as: RateUpdateResult.self) }
            DispatchQueue.main.async {
                self.updatingRates = false
                switch result {
                case .success(let value):
                    if let value { self.rateNote = "Rates updated. \(value.customPreserved) custom rates kept." }
                    self.error = nil; self.reloadWidgets(); self.reload()
                case .failure(let error): self.rateNote = "Rates not updated: \(error.localizedDescription)"
                }
            }
        }
    }
    func checkUpdate(manual: Bool = true) {
        guard !checkingUpdate else { return }
        checkingUpdate = true; updateNote = "Checking…"
        let engine = self.engine
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try engine.call("check_update", as: ReleaseInfo.self) }
            DispatchQueue.main.async {
                self.checkingUpdate = false
                switch result {
                case .success(let release): self.availableRelease = release; self.updateNote = release == nil ? "You are up to date." : "Version \(release!.version) is available."
                case .failure(let error): if manual { self.updateNote = error.localizedDescription }
                }
            }
        }
    }
    func exportReport() {
        let engine = self.engine, filter = self.filter
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try engine.call("report", filter, as: [ReportRow].self) }
            DispatchQueue.main.async {
                switch result {
                case .failure(let error): self.error = error.localizedDescription
                case .success(let rows):
                    guard let rows else { return }
                    let panel = NSSavePanel(); panel.nameFieldStringValue = "usage-lens-report.csv"
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    func csv(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                    var text = "category,source,project,model,records,uncached_input,cache_read,cache_write,output,total_tokens,estimate_usd\n"
                    for r in rows {
                        text += [csv(r.category),csv(r.source),csv(r.project),csv(r.model),String(r.events),String(r.uncached),String(r.cacheRead),String(r.cacheWrite),String(r.output),String(r.uncached+r.cacheRead+r.cacheWrite+r.output),String(format:"%.6f",r.estimate)].joined(separator:",") + "\n"
                    }
                    do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
}
