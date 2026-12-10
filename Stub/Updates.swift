import SwiftUI
import Sparkle

/// Sparkle 2. Feed URL and public EdDSA key live in Info.plist; releases are built by scripts/release.sh.
@MainActor
enum Updates {
    /// Never started under XCTest or `-demo`, so tests and screenshots stay offline.
    static let controller = SPUStandardUpdaterController(
        startingUpdater: NSClassFromString("XCTestCase") == nil && !CommandLine.arguments.contains("-demo"),
        updaterDelegate: nil, userDriverDelegate: nil)
    static var updater: SPUUpdater { controller.updater }

    nonisolated static var version: String {
        let i = Bundle.main.infoDictionary ?? [:]
        return "\(i["CFBundleShortVersionString"] as? String ?? "?") (\(i["CFBundleVersion"] as? String ?? "?"))"
    }
}

struct UpdateSection: View {
    private let updater = Updates.updater
    @State private var auto = Updates.updater.automaticallyChecksForUpdates
    @State private var canCheck = false

    var body: some View {
        Section("update.title") {
            Toggle("update.auto", isOn: $auto)
                .onChange(of: auto) { updater.automaticallyChecksForUpdates = auto }
            LabeledContent("update.version \(Updates.version)") {
                Button("update.check") { updater.checkForUpdates() }.disabled(!canCheck)
            }
        }
        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
