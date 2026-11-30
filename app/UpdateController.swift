import Combine
import Foundation
import Sparkle
import SwiftUI

// Sparkle handles the update UI, archive verification, installation and relaunch.
final class UpdateController: ObservableObject {
    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false

    init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticallyChecksForUpdates)
    }

    func checkForUpdates() { controller.checkForUpdates(nil) }

    func setAutomaticChecks(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    // Preserve the opt-in made in earlier versions, once the local database has loaded.
    func migrateLegacyPreference(_ enabled: Bool) {
        let key = "UsageLensSparklePreferenceMigrated"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        if enabled { setAutomaticChecks(true) }
        UserDefaults.standard.set(true, forKey: key)
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject var updates: UpdateController
    var body: some View {
        Button("Check for Updates…") { updates.checkForUpdates() }
            .disabled(!updates.canCheckForUpdates)
    }
}
