import SwiftUI

@main
struct SecondTakeApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) var delegate
    @StateObject private var model = Workspace()
    #if SPARKLE
        @StateObject private var updates = AppUpdates()
    #endif
    var body: some Scene {
        Window("Second Take", id: "main") {
            RootView()
                .frame(minWidth: 860, minHeight: 580)
                .environmentObject(model)
                .onAppear {
                    #if SPARKLE
                        updates.workspace = model
                    #endif
                    delegate.workspace = model
                    if CommandLine.arguments.contains("--sample"), model.sources == nil {
                        model.start(Sources(demo: true))
                    }
                }
        }
        .defaultSize(width: 1200, height: 790)
        .commands {
            #if SPARKLE
                UpdateCommands(updates: updates, busy: model.busy)
            #endif
            SidebarCommands()
            ApplicationCommands(model: model)
        }
    }
}

@MainActor final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if workspace?.isApplying == true {
            NSSound.beep()
            return .terminateCancel
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) { workspace?.shutdown() }
}

enum PhotosSettings {
    @MainActor static func open() {
        let settings = NSWorkspace.shared
        if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos"),
            settings.open(pane)
        {
            return
        }
        if let app = settings.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            settings.open(app)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        Group {
            if let progress = model.progress, !model.inPlace {
                ProgressScreen(note: progress)
            } else if model.scan != nil {
                Library()
                    .safeAreaInset(edge: .bottom) {
                        if let progress = model.progress { BackgroundProgress(note: progress) }
                    }
            } else {
                Welcome()
            }
        }
        .sheet(
            item: $model.modal,
            onDismiss: { model.report = nil }
        ) { modal in AppSheet(modal: modal).environmentObject(model) }
        .modifier(Confirmation())
        .alert(item: $model.notice) { problem in
            if problem.opensPhotosSettings {
                return Alert(
                    title: Text(problem.title), message: Text(problem.message),
                    primaryButton: .default(Text("Open System Settings")) { PhotosSettings.open() },
                    secondaryButton: .cancel())
            }
            return Alert(
                title: Text(problem.title), message: Text(problem.message), dismissButton: .default(Text("OK")))
        }
        .onExitCommand {
            if model.focused?.kind == .dates && model.showInfo {
                model.showInfo = false
            } else if model.focused != nil {
                model.focused = nil
            }
        }
    }
}

struct ApplicationCommands: Commands {
    @ObservedObject var model: Workspace
    var inactive: Bool { model.busy || unavailable }
    var unavailable: Bool { model.modal != nil || model.confirmApply || (model.busy && !model.inPlace) }
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.modal = .settings }.keyboardShortcut(",").disabled(inactive)
        }
        CommandGroup(replacing: .newItem) {
            Button("Choose Sources…") { model.modal = .sources }.keyboardShortcut("o").disabled(inactive)
            Button("Check Shared Albums…") { model.modal = .shared }
                .keyboardShortcut("a", modifiers: [.command, .shift]).disabled(inactive)
            Button(model.demo ? "Reset Sample Library" : "Scan Again") {
                if let sources = model.sources { model.start(sources) }
            }.keyboardShortcut("r").disabled(inactive || model.sources == nil)
            Button("Back to Welcome") { model.returnHome() }.disabled(inactive || model.sources == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") { NotificationCenter.default.post(name: .focusSearch, object: nil) }
                .keyboardShortcut("f").disabled(
                    unavailable || model.scan == nil || model.focused != nil || model.selected == .review)
        }
        CommandMenu("Compare") {
            Button("Previous Group") { model.navigate(-1) }
                .keyboardShortcut(.upArrow, modifiers: []).disabled(unavailable || !model.canGoBack)
            Button("Next Group") { model.navigate(1) }
                .keyboardShortcut(.downArrow, modifiers: []).disabled(unavailable || !model.canGoForward)
            Button(model.showInfo ? "Hide Inspector" : "Show Inspector") { model.showInfo.toggle() }
                .keyboardShortcut("i").disabled(unavailable || model.focused == nil)
            Divider()
            Button("Review Changes") { model.openReview() }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(unavailable || model.scan == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.modal = .shortcuts }.disabled(inactive)
            Button("Explore Sample Library") { model.start(Sources(demo: true)) }.disabled(inactive)
        }
    }
}

private struct BackgroundProgress: View {
    @EnvironmentObject private var model: Workspace
    let note: ProgressNote
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(model.paused ? "Paused" : note.label)
            if note.total > 0 {
                Text("\(note.done.formatted()) of \(note.total.formatted())").foregroundStyle(.secondary)
            }
            Spacer()
            if !model.isApplying {
                if note.label != "Comparing matches" {
                    Button(model.paused ? "Resume" : "Pause") { model.togglePause() }
                }
                Button("Cancel") { model.cancel() }
            }
        }
        .font(.callout).padding(.horizontal, 18).padding(.vertical, 9)
        .background(.bar)
    }
}
