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
            if let progress = model.progress {
                ProgressScreen(note: progress)
            } else if model.scan != nil {
                Library()
            } else {
                Welcome()
            }
        }
        .sheet(
            item: $model.modal,
            onDismiss: {
                if model.report != nil { model.reportClosed() }
            }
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
        .onExitCommand { if model.focused != nil { model.focused = nil } }
    }
}

struct ApplicationCommands: Commands {
    @ObservedObject var model: Workspace
    var inactive: Bool { model.busy || model.modal != nil || model.confirmApply }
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
                    inactive || model.scan == nil || model.focused != nil || model.selected == .review)
        }
        CommandMenu("Compare") {
            Button("Previous Group") { model.navigate(-1) }
                .keyboardShortcut(.upArrow, modifiers: []).disabled(inactive || model.focused == nil)
            Button("Next Group") { model.navigate(1) }
                .keyboardShortcut(.downArrow, modifiers: []).disabled(inactive || model.focused == nil)
            Button(model.showInfo ? "Hide Inspector" : "Show Inspector") { model.showInfo.toggle() }
                .keyboardShortcut("i").disabled(inactive || model.focused == nil)
            Divider()
            Button("Review Changes") {
                model.focused = nil
                model.section = .review
            }
            .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(inactive || model.scan == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.modal = .shortcuts }.disabled(inactive)
            Button("Explore Sample Library") { model.start(Sources(demo: true)) }.disabled(inactive)
        }
    }
}
