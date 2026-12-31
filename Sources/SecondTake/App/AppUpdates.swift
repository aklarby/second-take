#if SPARKLE
    import Combine
    import Sparkle
    import SwiftUI

    /// Only build-macos.sh creates a bundle that can be updated in place.
    @MainActor
    final class AppUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
        private lazy var controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        @Published private(set) var canCheck = false
        @Published private(set) var automatic = false
        weak var workspace: Workspace?
        private var pendingInstall: AnyCancellable?

        override init() {
            super.init()
            controller.startUpdater()
            controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
            controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
        }

        func check() { controller.updater.checkForUpdates() }
        func setAutomatic(_ enabled: Bool) { controller.updater.automaticallyChecksForUpdates = enabled }

        // An automatic check can finish while a new operation is in flight.
        func updater(
            _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
            untilInvokingBlock installHandler: @escaping () -> Void
        ) -> Bool {
            guard let workspace, workspace.busy else { return false }
            pendingInstall = workspace.$progress.first(where: { $0 == nil })
                .receive(on: RunLoop.main).sink { _ in installHandler() }
            return true
        }
    }

    struct UpdateCommands: Commands {
        @ObservedObject var updates: AppUpdates
        let busy: Bool

        var body: some Commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.check() }.disabled(busy || !updates.canCheck)
                Toggle(
                    "Automatically Check for Updates",
                    isOn: Binding(get: { updates.automatic }, set: { updates.setAutomatic($0) }))
            }
        }
    }
#endif
