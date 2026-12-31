import SwiftUI

struct Library: View {
    @EnvironmentObject private var model: Workspace
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var wantsSidebar = true

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 188, ideal: 221, max: 310)
        } detail: {
            Group {
                if let match = model.focused {
                    Comparison(
                        match: match, items: model.members(match),
                        draft: model.staged[match.id]
                            ?? Decision(match, members: model.members(match), settings: model.settings)
                    )
                    .id(match.id)
                } else if model.selected == .review {
                    Review()
                } else {
                    GridBrowser().id(model.selected)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(comparisonTitle)
            .navigationSubtitle(subtitle)
            .toolbar {
                if model.selected != .review && !model.plan.entries.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Review (\(model.plan.entries.count))") { model.openReview() }
                            .help("Review the changes you’ve marked. This doesn’t add a new choice.")
                    }
                }
                if model.focused != nil {
                    ToolbarItemGroup(placement: .navigation) {
                        Button {
                            model.focused = nil
                        } label: {
                            Label("Back to Grid", systemImage: "square.grid.2x2")
                        }
                        .help("Back to \(model.selected.title) (Esc)")
                        ControlGroup {
                            Button {
                                model.navigate(-1)
                            } label: {
                                Label("Previous", systemImage: "chevron.backward")
                            }
                            .keyboardShortcut(.leftArrow, modifiers: [])
                            .help("Previous item (←)").disabled(!model.canGoBack)
                            Button {
                                model.navigate(1)
                            } label: {
                                Label("Next", systemImage: "chevron.forward")
                            }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                            .help("Next item (→)").disabled(!model.canGoForward)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.showInfo.toggle()
                        } label: {
                            Label("File Information", systemImage: "info.circle")
                        }
                        .help("Show or hide file information and options (⌘I)")
                    }
                } else if model.selected != .review {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.modal = .details
                        } label: {
                            Label("Scan Details", systemImage: "info.circle")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        SearchField()
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: model.focused != nil) { _, focused in
            if focused {
                wantsSidebar = columns != .detailOnly
                columns = .detailOnly
            } else if wantsSidebar {
                columns = .all
            }
        }
        .overlay(alignment: .bottom) {
            if model.focused == nil && model.message != nil && model.selected != .review {
                ReviewStatus().padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                    .padding(.bottom, 12)
            }
        }
    }

    private var comparisonTitle: String {
        guard let match = model.focused else { return model.selected.title }
        if model.isDismissed(match) || model.isBlocked(match)
            || Decision.protection(model.members(match), kind: match.kind) != nil
        {
            return match.kind.rawValue
        }
        if match.kind == .dates { return "Choose the Correct Date" }
        guard match.ids.count > 1 else { return match.kind.rawValue }
        let video = match.ids.first.flatMap { model.items[$0] }?.isVideo == true
        if match.ids.count == 2 && (match.kind == .duplicates || match.kind == .versions) {
            return video ? "Choose a Video to Keep" : "Choose a Photo to Keep"
        }
        return video ? "Choose Videos to Keep" : "Choose Photos to Keep"
    }

    private var subtitle: String {
        if let focus = model.focused, let i = model.position {
            if model.sequence.count < 2 { return comparisonTitle == focus.kind.rawValue ? "" : focus.kind.rawValue }
            let unit = focus.ids.count == 1 ? "Item" : "Group"
            return "\(unit) \(i+1) of \(model.sequence.count)"
        }
        let n = model.visible.count
        if model.selected == .review { return "" }
        let plural = model.selected.category.map { CollectionKind.cleanup.contains($0) } ?? false
        return "\(n.formatted()) " + (plural ? (n == 1 ? "Item" : "Items") : (n == 1 ? "Group" : "Groups"))
    }
}

struct ReviewStatus: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        HStack(spacing: 10) {
            if let message = model.message {
                Text(message).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if model.canUndo {
                    Button("Undo") { model.undoChoice() }.buttonStyle(.link).fixedSize()
                }
            }
        }.font(.callout)
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        List(selection: $model.section) {
            Section("Compare") {
                ForEach(CollectionKind.matches) { kind in link(kind) }
            }
            Section("Clean Up") {
                ForEach(CollectionKind.cleanup) { kind in link(kind) }
            }
            Section {
                Button {
                    model.modal = .shared
                } label: {
                    Label("Shared Albums…", systemImage: "person.2.crop.square.stack")
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.disabled(model.busy).buttonStyle(.plain).help("Check Shared Albums (⇧⌘A)")
                Label("Dismissed", systemImage: "eye.slash").badge(model.hidden.count).tag(Destination.dismissed)
                Label("Review Changes", systemImage: "checklist").badge(model.plan.entries.count).tag(
                    Destination.review)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 7) {
                Menu {
                    Button("Choose Sources…") { model.modal = .sources }.disabled(model.busy)
                    Button("Scan Details…") { model.modal = .details }
                    Button("Settings…") { model.modal = .settings }.disabled(model.busy)
                    Divider()
                    Button("Back to Welcome") { model.returnHome() }.disabled(model.busy)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.sources?.title ?? "Sources").font(.headline).lineLimit(1)
                        Text("\(model.items.count.formatted()) items").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let scan = model.scan, scan.hasWarnings {
                    Button {
                        model.modal = .details
                    } label: {
                        if scan.problems.isEmpty {
                            Image(systemName: "icloud.and.arrow.down")
                        } else {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    .help(
                        scan.problems.isEmpty
                            ? "\(scan.needsCloud.count.formatted()) skipped for iCloud. Show scan details."
                            : "Some items couldn’t be scanned. Show scan details.")
                }
                Button {
                    if let current = model.sources { model.start(current) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.busy)
                .help(model.demo ? "Reset Sample Library" : "Scan Again (⌘R)")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .accessibilityElement(children: .contain)
        }
        .toolbar {
            if model.focused == nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.modal = .sources
                    } label: {
                        Label("Sources", systemImage: "plus")
                    }
                    .disabled(model.busy)
                    .help("Choose sources (⌘O)")
                }
            }
        }
    }

    private func link(_ kind: CollectionKind) -> some View {
        Label(kind.rawValue, systemImage: kind.symbol).badge(model.counts[kind] ?? 0).tag(Destination.collection(kind))
    }
}

private struct SearchField: View {
    @EnvironmentObject private var model: Workspace
    @FocusState private var active: Bool
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $model.search).textFieldStyle(.plain).focused($active)
            if !model.search.isEmpty {
                Button {
                    model.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).help("Clear search")
            }
        }
        .padding(.horizontal, 9).frame(width: 166, height: 26)
        .background(.quaternary.opacity(0.65), in: .rect(cornerRadius: 8))
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in active = true }
        .help("Search filenames, folders or albums")
    }
}

extension Notification.Name { static let focusSearch = Notification.Name("FocusSecondTakeSearch") }

struct GridBrowser: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage("tileWidth") private var tile: Double = 168
    @State private var selection = Set<String>()
    @State private var selecting = false
    private var single: Bool { model.selected.category.map(CollectionKind.cleanup.contains) ?? false }
    private var minimum: Double {
        if model.selected.category == .dates { return max(210, tile) }
        return single ? max(138, tile) : max(256, tile * 2)
    }
    private var canSelect: Bool { single && model.selected.category != .dates && !model.visible.isEmpty }
    var body: some View {
        VStack(spacing: 0) {
            tools
            if model.visible.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(
                            columns: [
                                .init(.adaptive(minimum: minimum, maximum: minimum * 1.6), spacing: 18)
                            ],
                            alignment: .leading, spacing: 23
                        ) {
                            ForEach(model.visible) { group in
                                GroupTile(
                                    match: group, members: model.members(group), selecting: selecting,
                                    marked: selection.contains(group.id)
                                ) {
                                    if !selection.insert(group.id).inserted { selection.remove(group.id) }
                                }
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.top, 5)
                        .padding(.bottom, 35)
                    }
                    .onAppear {
                        if let id = model.anchor { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
        }
        .onChange(of: model.search) { _, _ in endSelection() }
        .onChange(of: model.filter) { _, _ in endSelection() }
    }

    private func endSelection() {
        selection = []
        selecting = false
    }

    @ViewBuilder private var tools: some View {
        if selecting {
            HStack(spacing: 12) {
                Button("Cancel") { endSelection() }.keyboardShortcut(.cancelAction)
                Text(selection.isEmpty ? "Select items to remove" : "\(selection.count) selected for removal")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Review Removals…") { model.reviewRemovals(selection) }
                    .buttonStyle(.borderedProminent).disabled(selection.isEmpty || model.isApplying)
            }.padding(.horizontal, 22).padding(.vertical, 13)
        } else {
            browsingTools
        }
    }

    private var browsingTools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                typeFilter
                contextual
                Spacer()
                zoom
                sorting
            }
            HStack {
                typeFilter
                Spacer()
                contextual
                sorting
            }
        }.padding(.horizontal, 22).padding(.vertical, 13)
    }
    private var typeFilter: some View {
        Picker("Show", selection: $model.filter) {
            Text("All").tag(MediaKind?.none)
            ForEach(MediaKind.allCases, id: \.self) { kind in Text(kind.label).tag(Optional(kind)) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
    }

    @ViewBuilder private var contextual: some View {
        if model.selected == .collection(.duplicates) && !model.ready.isEmpty {
            let groups = model.ready.count
            Button(groups == 1 ? "Review 1 Exact Match…" : "Review \(groups.formatted()) Exact Matches…") {
                model.stageReady()
            }.disabled(model.isApplying).help(
                "Review identical files that don’t need a manual choice. Nothing is removed until you confirm.")
        } else if canSelect {
            Button("Select") { selecting = true }.disabled(model.isApplying)
                .help("Choose multiple items to review for removal")
        } else if model.selected == .collection(.similar) {
            Menu(model.settings.scope.rawValue) {
                ForEach(Scope.allCases) { value in
                    Button(value.rawValue) {
                        model.settings.scope = value
                        model.settings.save()
                        model.recompare()
                    }
                }
                Divider()
                Button("Adjust Similarity…") { model.modal = .settings }
            }.fixedSize().disabled(model.busy)
        } else if model.selected == .dismissed && !model.hidden.isEmpty {
            Button("Restore All") { model.restoreAll() }.disabled(model.isApplying)
        }
    }
    private var zoom: some View {
        HStack(spacing: 6) {
            Image(systemName: "minus")
            Slider(value: $tile, in: 102...260).frame(width: 94).accessibilityLabel("Thumbnail size")
            Image(systemName: "plus")
        }.foregroundStyle(.secondary).font(.caption)
    }
    private var sorting: some View {
        Menu {
            Picker("Sort by", selection: $model.sort) {
                ForEach(SortBy.allCases) { value in Text(value.rawValue).tag(value) }
            }
            Divider()
            Slider(value: $tile, in: 102...260, label: { Text("Thumbnail size") })
            Button("Settings…") { model.modal = .settings }.disabled(model.busy)
        } label: {
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease.circle")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
        .fixedSize().help("Sort and filter")
    }

    private var empty: some View {
        let filtered = model.filter != nil || !model.search.isEmpty
        let partial = model.scan?.hasWarnings == true && model.selected.category != nil
        let title =
            switch model.selected {
            case .collection(.dates): "No Dates to Check"
            case .dismissed: "No Dismissed Items"
            default: "No \(model.selected.title)"
            }
        return ContentUnavailableView {
            Label(
                filtered ? "No Results" : (partial ? "No Results in Scanned Items" : title),
                systemImage: filtered ? "magnifyingglass" : (partial ? "info.circle" : "checkmark.circle"))
        } description: {
            if filtered {
                Text("Try changing your search or media filter.")
            } else if partial {
                Text("These results only cover the items Second Take could analyze.")
            } else {
                Text(model.selected.category?.detail ?? "Groups you dismiss will appear here.")
            }
        } actions: {
            if partial && !filtered { Button("Scan Details…") { model.modal = .details } }
            if filtered {
                Button("Clear Filters") {
                    model.search = ""
                    model.filter = nil
                }
            } else if model.selected == .collection(.similar) {
                Button("Adjust Similarity…") { model.modal = .settings }
            } else if model.selected == .collection(.large) {
                Button("Change Size Threshold…") { model.modal = .settings }
            }
        }
    }
}
