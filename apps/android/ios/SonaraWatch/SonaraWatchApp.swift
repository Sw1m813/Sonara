import SwiftUI

@main
struct SonaraWatchApp: App {
    @State private var remote = WatchRemote()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            PlayerView(remote: remote)
                .onChange(of: phase, initial: true) { _, value in
                    remote.setVisible(value == .active)
                }
                .task(id: phase) {
                    guard phase == .active else { return }
                    // Recover missed pushes and resync progress after a phone seek.
                    var retry = 2
                    while !Task.isCancelled {
                        let online = remote.status == .live
                        let delay = online ? (remote.usingDirectMac ? 4 : 12) : retry
                        retry = online ? 2 : min(12, retry * 2)
                        try? await Task.sleep(for: .seconds(delay))
                        if !Task.isCancelled { remote.refresh() }
                    }
                }
        }
        .backgroundTask(.watchConnectivity) {
            await remote.finishBackgroundTransfers()
        }
    }
}
