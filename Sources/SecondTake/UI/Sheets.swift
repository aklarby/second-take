import SwiftUI

struct AppSheet: View {
    let modal: Modal
    @State private var showCloud = false
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch modal {
        case .sources:
            SourcePicker(initial: model.sources?.demo == false ? model.sources ?? Sources() : model.previous)
        case .settings: SettingsPanel(initial: model.settings)
        case .details: details
        case .shared: SharedAlbumsView()
        case .shortcuts: shortcuts
        case .report: report
        }
    }

    private var details: some View {
        let scan = model.scan
        let cloud = scan?.needsCloud ?? []
        return VStack(alignment: .leading, spacing: 14) {
            Text("Scan Details").font(.title2.bold())
            Text(model.sources?.title ?? "No sources").foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                GridRow {
                    Text("Analyzed")
                    Text("\(model.items.count.formatted()) \(model.items.count == 1 ? "item" : "items")").bold()
                }
                if let scan, scan.reused > 0 {
                    GridRow {
                        Text("From a previous scan")
                        Text(scan.reused.formatted())
                    }
                }
                if let scan, scan.visualFallbacks > 0 {
                    GridRow {
                        Text("Basic image comparison")
                        Text(scan.visualFallbacks.formatted())
                    }
                }
            }.monospacedDigit()
            if !cloud.isEmpty {
                Divider()
                DisclosureGroup(isExpanded: $showCloud) {
                    ScanFileList(entries: cloud, name: { $0 }) { name in
                        Text(name).lineLimit(1).truncationMode(.middle).help(name)
                    }.frame(height: 130).padding(.top, 6)
                } label: {
                    Label(
                        "Skipped \(cloud.count.formatted()) \(cloud.count == 1 ? "item" : "items") requiring iCloud",
                        systemImage: "icloud.and.arrow.down"
                    ).font(.headline)
                }
                Text("Photos couldn’t provide these originals from this Mac. They’re excluded from the results.")
                    .fixedSize(horizontal: false, vertical: true)
                StorageGuidance()
            }
            if let scan, !scan.problems.isEmpty {
                HStack {
                    Text(
                        "\(cloud.isEmpty ? "Scan Problems" : "Other Scan Problems") (\(scan.problems.count.formatted()))"
                    ).font(.headline)
                    if showCloud { Button("Show Problems") { showCloud = false } }
                }
                if !showCloud {
                    ScanFileList(entries: scan.problems, name: { $0.name }) { problem in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(problem.name).font(.headline)
                            Text(problem.message).foregroundStyle(.secondary)
                        }
                    }.frame(height: cloud.isEmpty ? 172 : 130)
                }
            } else if model.items.isEmpty && cloud.isEmpty {
                Text("No supported photos or videos were found. Choose another folder or check Photos access.")
            }
            if model.sources?.photos == true {
                Text("Hidden items are excluded. Check Shared Albums separately from the sidebar.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Choose Sources…") { model.modal = .sources }.disabled(model.busy)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 500)
    }

    private var report: some View {
        let result = model.report ?? ChangeReport()
        return VStack(alignment: .leading, spacing: 16) {
            Label(
                result.failure == nil
                    ? (model.demo ? "Sample Changes Applied" : "Changes Applied")
                    : (result.hasWrites ? "Cleanup Stopped" : "No Changes Made"),
                systemImage: result.failure == nil ? "checkmark.circle" : "exclamationmark.triangle"
            )
            .font(.title2.bold())
            if let error = result.failure { Text(error).textSelection(.enabled) }
            if result.hasWrites {
                Text("\(result.removed) removed, \(result.updated) updated").font(.headline)
                if !result.sidecars.isEmpty {
                    Text("Saved \(result.sidecars.count) XMP sidecars next to the original files.")
                    ScrollView {
                        Text(result.sidecars.joined(separator: "\n")).font(.caption).textSelection(.enabled)
                    }.frame(maxHeight: 100)
                }
                Text(
                    model.demo
                        ? "Your own library was untouched. Reset the sample at any time."
                        : "Removed files are in Finder Trash or Recently Deleted in Photos. Check the results before emptying either."
                )
                .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 470)
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keyboard Shortcuts").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 64, verticalSpacing: 12) {
                GridRow {
                    Text("Choose sources")
                    Text("⌘O")
                }
                GridRow {
                    Text("Check shared albums")
                    Text("⇧⌘A")
                }
                GridRow {
                    Text("Scan again")
                    Text("⌘R")
                }
                GridRow {
                    Text("Search")
                    Text("⌘F")
                }
                GridRow {
                    Text("Previous or next group")
                    Text("←  →  or  ↑  ↓")
                }
                GridRow {
                    Text("Show or hide inspector")
                    Text("⌘I")
                }
                GridRow {
                    Text("Play or pause")
                    Text("Space")
                }
                GridRow {
                    Text("Keep the left or right copy")
                    Text("1  or  2")
                }
                GridRow {
                    Text("Skip for now")
                    Text("S")
                }
                GridRow {
                    Text("Keep and dismiss")
                    Text("K")
                }
                GridRow {
                    Text("Mark for removal in Clean Up")
                    Text("Delete")
                }
                GridRow {
                    Text("View saved choices")
                    Text("⇧⌘R")
                }
                GridRow {
                    Text("Back to grid")
                    Text("Esc")
                }
                GridRow {
                    Text("Settings")
                    Text("⌘,")
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 380)
    }
}

struct StorageGuidance: View {
    var body: some View {
        Text(
            "For a full offline scan, turn off **Optimize Mac Storage** by choosing **Download Originals to this Mac** in Photos → Settings → iCloud. Check free space first and let downloads finish before scanning again."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct SourcePicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Sources
    @State private var cloud: Bool?
    @State private var error: String?
    init(initial: Sources) { _selection = State(initialValue: initial) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose Sources").font(.title2.bold())
            Text("Compare files within and across sources. Scanning doesn’t change your originals.")
                .foregroundStyle(.secondary)
            Toggle("Photos Library", isOn: $selection.photos).font(.headline)
            if selection.photos {
                Toggle(
                    "Allow originals to download from iCloud",
                    isOn: Binding(
                        get: { cloud ?? model.settings.allowCloud }, set: { cloud = $0 })
                )
                .padding(.leading, 22)
                if cloud ?? model.settings.allowCloud {
                    Text("Photos may download your entire library. This uses storage and network data.")
                        .font(.callout).foregroundStyle(.secondary).padding(.leading, 22)
                } else {
                    StorageGuidance().padding(.leading, 22)
                }
            }
            Divider()
            HStack {
                Text("Folders").font(.headline)
                Spacer()
                Button("Add Folders…") { choose() }
            }
            if !selection.folders.isEmpty {
                List(selection.folders, id: \.self) { folder in
                    HStack {
                        Label(folder.path(percentEncoded: false), systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle).help(folder.path)
                        Spacer()
                        Button {
                            selection.folders.removeAll { $0 == folder }
                        } label: {
                            Image(systemName: "minus.circle").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help("Remove folder")
                    }
                }.frame(height: 130)
            }
            Text(
                "Include a Snapchat export folder to match Memory and chat dates from its history files. No conversations are saved."
            )
            .font(.callout).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
            if model.sources != nil {
                Text("Each set of sources has its own saved choices.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Use Sample Library") { model.start(Sources(demo: true)) }.buttonStyle(.link)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Scan") {
                    if let cloud {
                        model.settings.allowCloud = cloud
                        model.settings.save()
                    }
                    model.start(selection)
                }.keyboardShortcut(.defaultAction).disabled(selection.isEmpty)
            }.padding(.top, 8)
        }.padding(24).frame(width: 510)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        error = nil
        for path in panel.urls {
            let folder = path.standardizedFileURL.resolvingSymlinksInPath()
            guard Folder.allowed(folder) else {
                error = "Use Photos Library to scan Photos. Library packages are protected."
                continue
            }
            if !selection.folders.contains(folder) { selection.folders.append(folder) }
        }
    }
}

struct SettingsPanel: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Settings
    @State private var cacheState = ""
    @State private var confirmClear = false
    @State private var confirmForget = false
    init(initial: Settings) { _draft = State(initialValue: initial) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Search", selection: $draft.scope) {
                        ForEach(Scope.allCases) { value in Text(value.rawValue).tag(value) }
                    }
                    if draft.scope == .moment {
                        Picker("Time between shots", selection: $draft.seconds) {
                            Text("15 seconds").tag(15.0)
                            Text("90 seconds").tag(90.0)
                            Text("5 minutes").tag(300.0)
                            Text("1 hour").tag(3600.0)
                            Text("1 day").tag(86400.0)
                        }
                    }
                    Picker("Similarity", selection: $draft.sensitivity) {
                        ForEach(Sensitivity.allCases) { value in Text(value.rawValue).tag(value) }
                    }
                } header: {
                    Text("Similar Shots")
                } footer: {
                    Text(
                        "Exact copies and versions are compared across all dates. Similar shots always need your selection."
                    )
                }
                Section {
                    Picker("Date to Keep", selection: $draft.dateRule) {
                        ForEach(DateRule.allCases) { rule in Text(rule.rawValue).tag(rule) }
                    }
                    Toggle("Keep favorites", isOn: $draft.carryFavorite)
                    Toggle("Combine editable albums", isOn: $draft.carryAlbums)
                    Toggle("Fill missing locations", isOn: $draft.carryLocation)
                    Toggle("Preserve captions and keywords when available", isOn: $draft.carryText)
                } header: {
                    Text("New Comparisons")
                } footer: {
                    Text(
                        "File and chat dates are available to choose manually. Your existing Review choices stay as you left them."
                    )
                }
                Section {
                    Picker("Large Videos Start At", selection: $draft.largeMB) {
                        ForEach([10, 50, 100, 250, 500, 1000, 2000, 5000], id: \.self) { mb in
                            Text((Int64(mb) * 1_000_000).storage).tag(mb)
                        }
                    }
                    Toggle("Allow Photos to download originals from iCloud", isOn: $draft.allowCloud)
                } header: {
                    Text("Scanning")
                } footer: {
                    if draft.allowCloud {
                        Text("A scan may download your entire library. Shared Albums always uses local copies.")
                    } else {
                        StorageGuidance()
                    }
                }
                Section {
                    HStack {
                        Button("Clear Scan Cache…") { confirmClear = true }
                        Button("Forget Sources and Choices…") { confirmForget = true }
                    }
                    if !cacheState.isEmpty { Text(cacheState).foregroundStyle(.secondary).font(.callout) }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text(
                        "Analysis and review choices stay on this Mac. Clearing the scan cache makes the next scan start from scratch."
                    )
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Button("Restore Defaults") { draft = Settings() }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    let old = model.settings
                    model.settings = draft
                    draft.save()
                    dismiss()
                    if old.scope != draft.scope || old.seconds != draft.seconds || old.largeMB != draft.largeMB
                        || old.sensitivity != draft.sensitivity
                    {
                        model.recompare()
                    } else {
                        model.refresh()
                    }
                    if old.allowCloud != draft.allowCloud { model.status("Scan again to update iCloud coverage.") }
                }.keyboardShortcut(.defaultAction)
            }.padding(16)
        }
        .frame(width: 520, height: 560)
        .confirmationDialog("Clear locally saved analysis?", isPresented: $confirmClear) {
            Button("Clear Scan Cache", role: .destructive) {
                do {
                    try AnalysisCache.clear()
                    Task { await PreviewLoader.shared.clear() }
                    cacheState = "Scan cache cleared."
                } catch { cacheState = error.localizedDescription }
            }
        } message: {
            Text("Your originals and review choices won’t be changed.")
        }
        .confirmationDialog(
            "Forget all sources and saved choices?", isPresented: $confirmForget, titleVisibility: .visible
        ) {
            Button("Forget Sources and Choices", role: .destructive) {
                do {
                    try model.forgetHistory()
                    cacheState = "Sources and saved choices cleared."
                } catch { cacheState = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This clears recent sources, dismissed groups and pending reviews for every scan. Your originals won’t change."
            )
        }
    }
}
