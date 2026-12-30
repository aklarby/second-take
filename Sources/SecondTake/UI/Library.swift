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
                if let focus = model.focused {
                    ToolbarItemGroup(placement: .navigation) {
                        Button {
                            model.focused = nil
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                        .keyboardShortcut(.cancelAction)
                        .help("Back to \(model.selected.title) (Esc)")
                        ControlGroup {
                            Button {
                                model.navigate(-1)
                            } label: {
                                Label("Previous", systemImage: "chevron.up")
                            }
                            .disabled(model.visible.first?.id == focus.id)
                            Button {
                                model.navigate(1)
                            } label: {
                                Label("Next", systemImage: "chevron.down")
                            }
                            .disabled(model.visible.last?.id == focus.id)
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
                            model.section = .review
                        } label: {
                            Label(
                                "Review\(model.plan.entries.isEmpty ? "" : " (\(model.plan.entries.count))")",
                                systemImage: "checklist")
                        }
                        .help("Review proposed changes")
                    }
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
        .overlay(alignment: .top) {
            if let status = model.message {
                Text(status).font(.callout).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                    .padding(.top, 10).allowsHitTesting(false)
            }
        }
    }

    private var comparisonTitle: String {
        guard let match = model.focused else { return model.selected.title }
        if model.selected == .dismissed || model.isBlocked(match)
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
        if let focus = model.focused, let i = model.visible.firstIndex(where: { $0.id == focus.id }) {
            if model.visible.count < 2 { return comparisonTitle == focus.kind.rawValue ? "" : focus.kind.rawValue }
            let unit = focus.ids.count == 1 ? "Item" : "Group"
            return "\(unit) \(i+1) of \(model.visible.count)"
        }
        let n = model.visible.count
        if model.selected == .review { return "" }
        let plural = model.selected.category.map { CollectionKind.cleanup.contains($0) } ?? false
        return "\(n.formatted()) " + (plural ? (n == 1 ? "Item" : "Items") : (n == 1 ? "Group" : "Groups"))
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
                }.buttonStyle(.plain).help("Check Shared Albums (⇧⌘A)")
                Label("Dismissed", systemImage: "eye.slash").badge(model.hidden.count).tag(Destination.dismissed)
                Label("Review Changes", systemImage: "checklist").badge(model.plan.entries.count).tag(
                    Destination.review)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 7) {
                Menu {
                    Button("Choose Sources…") { model.modal = .sources }
                    Button("Scan Details…") { model.modal = .details }
                    Button("Settings…") { model.modal = .settings }
                    Divider()
                    Button("Back to Welcome") { model.returnHome() }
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
    private var canSelect: Bool { single && model.selected.category != .dates && !model.visible.isEmpty }
    var body: some View {
        VStack(spacing: 0) {
            tools
            if model.visible.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [
                            .init(.adaptive(minimum: single ? tile : tile * 2, maximum: tile * (single ? 1.75 : 3)))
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
                .id(model.selected)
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
                    .buttonStyle(.borderedProminent).disabled(selection.isEmpty)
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
            }.help("Review identical files that don’t need a manual choice. Nothing is removed until you confirm.")
        } else if canSelect {
            Button("Select") { selecting = true }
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
            }.fixedSize()
        } else if model.selected == .dismissed && !model.hidden.isEmpty {
            Button("Restore All") { model.restoreAll() }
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
            Button("Settings…") { model.modal = .settings }
        } label: {
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease.circle")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
        .fixedSize().help("Sort and filter")
    }

    private var empty: some View {
        let filtered = model.filter != nil || !model.search.isEmpty
        let partial = model.scan?.hasWarnings == true && model.selected.category != nil
        return ContentUnavailableView {
            Label(
                filtered ? "No Results" : (partial ? "No Results in Scanned Items" : "No \(model.selected.title)"),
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

private struct GroupTile: View {
    @EnvironmentObject private var model: Workspace
    let match: Match
    let members: [Media]
    let selecting: Bool
    let marked: Bool
    let toggle: () -> Void
    @State private var hovering = false
    private var single: Bool { members.count == 1 }
    private var staged: Bool { model.staged[match.id] != nil }
    private var blocked: Bool { model.isBlocked(match) }
    private var selectable: Bool { !blocked && !staged && members.first?.canRemove == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                if selecting { toggle() } else { model.show(match) }
            } label: {
                Color.clear.aspectRatio(single ? 1 : 2, contentMode: .fit)
                    .overlay {
                        HStack(spacing: 2) {
                            ForEach(Array(members.prefix(2))) { item in
                                Thumbnail(item: item)
                            }
                        }
                    }
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) {
                        if members.count > 2 {
                            Text("+\(members.count-2)").font(.headline).foregroundStyle(.white)
                                .padding(.horizontal, 9).padding(.vertical, 5).background(
                                    .black.opacity(0.52), in: Capsule()
                                )
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if selecting && selectable {
                            Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                                .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                                .font(.title2).shadow(radius: 2).padding(8)
                        } else if staged || blocked {
                            Image(systemName: staged ? "checkmark.circle.fill" : "link.circle.fill")
                                .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                                .font(.title2).shadow(radius: 2).padding(8)
                        }
                    }
                    .overlay {
                        if hovering || staged || marked {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(
                                Color.accentColor.opacity(staged || marked ? 1 : 0.6), lineWidth: 2)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel(single ? title : "\(title), \(members.count) items. \(match.reason)")
            .accessibilityAddTraits(marked ? .isSelected : [])
            .disabled(selecting && !selectable)
            .opacity(selecting && !selectable ? 0.55 : 1)
            .contextMenu { if !selecting { options } }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !selecting {
                    Menu {
                        options
                    } label: {
                        Image(systemName: "ellipsis.circle").imageScale(.large)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions")
                }
            }.padding(.horizontal, 2)
        }
    }
    private var title: String {
        if single { return members.first?.name ?? match.kind.rawValue }
        if let date = members.compactMap(\.date).min() { return date.formatted(date: .abbreviated, time: .omitted) }
        return members.first?.name ?? match.kind.rawValue
    }
    private var detail: String {
        if selecting && marked { return "Selected for Removal" }
        if selecting && !selectable && !staged && !blocked { return "Protected" }
        if staged { return "Choice Saved" }
        if blocked { return "Included in Another Change" }
        if single { return match.kind == .dates ? match.reason : "\(members[0].dimensions), \(members[0].sizeText)" }
        let count = members.count
        let label = members[0].isVideo ? "videos" : "photos"
        return "\(count) \(label), \(model.total(match).storage) total"
    }
    @ViewBuilder private var options: some View {
        Button(single ? "Inspect" : "Compare") { model.show(match) }
        if model.selected == .dismissed {
            Button("Restore") { model.restore(match) }
        } else {
            if staged {
                Button("Undo Choice") { model.unstage(match) }
            } else if !blocked && match.kind == .duplicates {
                let draft = Decision(match, members: members, settings: model.settings)
                if draft.readyForBatch(members) {
                    Button("Review Changes…") { model.stage(draft) }
                }
            }
            Button("Dismiss") { model.dismiss(match) }
        }
        if let url = members.first?.file, !model.demo {
            Divider()
            Button("Show First in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}
