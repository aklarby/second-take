import SwiftUI

struct Comparison: View {
    @EnvironmentObject private var model: Workspace
    let match: Match
    let items: [Media]
    @State private var draft: Decision
    @State private var left = 0
    @State private var right = 1
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @StateObject private var playback = Playback()

    init(match: Match, items: [Media], draft: Decision) {
        self.match = match
        self.items = items
        _draft = State(initialValue: draft)
    }

    private var visibleItems: [Media] {
        guard items.count >= 2, items.indices.contains(right) else { return Array(items.prefix(1)) }
        if items.count == 3 && !isVideo && !model.showInfo { return items }
        return [items[left], items[right]]
    }
    private var single: Bool { items.count == 1 }
    private var pair: Bool { items.count == 2 && draft.combines }
    private var blocked: Bool { model.isBlocked(match) }
    private var protection: String? { Decision.protection(items, kind: match.kind) }
    private var readOnly: Bool { model.isDismissed(match) || blocked || protection != nil || model.isApplying }
    private var queued: Decision? { model.staged[match.id] }
    private var isDate: Bool { match.kind == .dates }
    private var isVideo: Bool { items.first?.isVideo == true }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                        pane(index, item: item)
                    }
                }.padding(.horizontal, 20).padding(.top, 15)
                if let problem = playback.problem {
                    Text(problem).foregroundStyle(.secondary).lineLimit(2).padding(4)
                }
                controls
                if items.count > visibleItems.count { strip }
                if showDateOptions {
                    CaptureDateControl(items: items, draft: $draft)
                        .padding(.horizontal, 20).padding(.bottom, 12)
                }
                Divider()
                actions
            }
            if isDate, let item = items.first {
                Divider()
                DateChoices(item: item, draft: $draft, readOnly: readOnly)
                    .popover(isPresented: $model.showInfo, arrowEdge: .leading) {
                        Inspector(items: items, draft: $draft).frame(width: 300, height: 420).disabled(readOnly)
                    }
            }
            if model.showInfo && !isDate {
                Divider()
                Inspector(items: items, draft: $draft)
                    .frame(width: 268)
                    .background(.bar)
                    .disabled(readOnly)
            }
        }
        .onChange(of: zoom) { _, value in
            let limit = (value - 1) / 2
            offset.width = max(-limit, min(limit, offset.width))
            offset.height = max(-limit, min(limit, offset.height))
        }
        .task(id: visibleItems.map(\.id)) {
            if isVideo {
                await playback.load(visibleItems, offsets: match.offsets, allowCloud: model.settings.allowCloud)
            }
        }
        .task(id: match.id, priority: .utility) {
            guard !model.settings.allowCloud, let next = model.nextUnreviewed else { return }
            // Warm only the next visible stills. Never request a cloud
            // download or load an entire video for a possible future choice.
            for item in model.members(next).prefix(2) where !item.isVideo {
                if Task.isCancelled { return }
                _ = try? await PreviewLoader.shared.image(item, pixels: 1600, network: false)
            }
        }
        .onDisappear { playback.reset() }
        .onChange(of: queued) { _, decision in
            draft = decision ?? Decision(match, members: items, settings: model.settings)
        }
    }

    private func pane(_ index: Int, item: Media) -> some View {
        let selected = !draft.remove.contains(item.id)
        return VStack(spacing: 12) {
            ZStack {
                Color.secondary.opacity(0.05)
                if isVideo {
                    if playback.players.indices.contains(index) {
                        MoviePane(player: playback.players[index])
                    } else {
                        MediaImage(item: item, fit: true)
                    }
                } else {
                    StillPane(item: item, zoom: $zoom, offset: $offset) {
                        if zoom == 1 { choose(item) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 9))
            .overlay {
                if !single && selected && !readOnly && (!pair || queued != nil) {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 2.5)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if isVideo { choose(item) } }
            if single || readOnly {
                details(item)
            } else if pair {
                HStack(spacing: 12) {
                    details(item)
                    keepButton(index: index, item: item)
                }
            } else {
                Button {
                    choose(item)
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(
                            systemName: selected ? "checkmark.square.fill" : "square"
                        )
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        .font(.system(size: 17, weight: .medium)).padding(.top, 1)
                        details(item)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(selected ? "Uncheck to remove this item" : "Keep \(item.name)")
                .accessibilityLabel("Keep \(item.name) from \(item.origin)")
                .accessibilityValue("\(item.dimensions), \(item.sizeText), \(item.dates.first?.display ?? "No date")")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(maxWidth: .infinity)
    }

    private func keepButton(index: Int, item: Media) -> some View {
        let keeping = queued?.keeper == item.id
        let canChoose = items.allSatisfy { $0.id == item.id || $0.canRemove }
        let label = isVideo ? "Keep This Video" : "Keep This Photo"
        return Button {
            choose(item)
        } label: {
            if keeping && draft != queued {
                Text("Update Review")
            } else if keeping {
                Label("Keeping This Copy", systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
        .fixedSize()
        .keyboardShortcut(index == 0 ? "1" : "2", modifiers: [])
        .disabled(!canChoose || draft.needsDate)
        .help(
            !canChoose
                ? "The other copy is protected."
                : "Keep \(item.name) and mark the other copy for removal. (\(index + 1))"
        )
        .accessibilityLabel("Keep \(item.name) from \(item.origin)")
        .accessibilityValue("\(item.dimensions), \(item.sizeText), \(item.recordedEvidence?.display ?? "No date")")
        .accessibilityAddTraits(keeping ? .isSelected : [])
    }

    private func details(_ item: Media) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.name).font(.headline).truncationMode(.middle).lineLimit(1).help(item.file?.path ?? item.name)
                Spacer(minLength: 4)
                if let note = advantage(item) {
                    Text(note).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(item.origin).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(item.dimensions)
                    Text(item.sizeText)
                }
                HStack {
                    Text(item.dimensions)
                    Spacer()
                    Text(item.sizeText)
                }
            }.foregroundStyle(.secondary).font(.callout)
            if !isDate {
                HStack {
                    Text(item.recordedEvidence?.display ?? "No capture date").lineLimit(1)
                    Spacer()
                    if let start = match.offsets[item.id] {
                        Text("Starts at \(start.clockTime)")
                    } else if item.isVideo {
                        Text(item.duration.clockTime)
                    }
                }.font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func advantage(_ item: Media) -> String? {
        if !item.canRemove { return "Protected" }
        if item.traits.contains(.favorite) { return "Favorite" }
        if item.traits.contains(.edited) { return "Edited" }
        if item.traits.contains(.live) { return "Live Photo" }
        guard item.id == items.first?.id && !single else { return nil }
        if match.kind == .duplicates { return nil }
        if match.kind == .excerpts { return "Full Video" }
        if let reason = Ranking.explanation(item, among: items) { return reason }
        return match.kind == .similar || match.kind == .bursts ? "Suggested" : nil
    }

    private func choose(_ item: Media) {
        guard !single, !readOnly, model.focused?.id == match.id else { return }
        if let problem = draft.toggle(item, members: items, settings: model.settings) {
            model.status(problem)
        } else if pair {
            if draft.needsDate {
                model.status("Choose a date, then click the copy to keep.")
            } else {
                model.stage(draft)
            }
        }
    }

    private var controls: some View {
        Group {
            if isVideo {
                Transport(playback: playback, items: visibleItems)
            } else {
                HStack(spacing: 9) {
                    Button {
                        zoom = 1
                        offset = .zero
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                    }
                    .buttonStyle(.plain).help("Fit to window")
                    Slider(value: $zoom, in: 1...6).frame(width: 146).accessibilityLabel("Linked zoom")
                    Text("\(Int(zoom*100))%").monospacedDigit().frame(width: 43)
                }.foregroundStyle(.secondary)
            }
        }.frame(height: 48).padding(.horizontal)
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button {
                        if index == left {
                            let previous = left
                            left = right
                            right = previous
                        } else {
                            right = index
                        }
                        zoom = 1
                        offset = .zero
                    } label: {
                        Thumbnail(item: item, compact: true).frame(width: 72, height: 54)
                            .clipShape(.rect(cornerRadius: 5))
                            .opacity(draft.remove.contains(item.id) ? 0.72 : 1)
                            .overlay(alignment: .topTrailing) {
                                if !draft.remove.contains(item.id) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green).padding(
                                        3)
                                }
                            }
                            .padding(2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7).strokeBorder(
                                    index == right ? Color.accentColor : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .help(index == left ? "Swap sides" : "Compare \(item.name)")
                    .accessibilityLabel(
                        "\(item.name), \(index == left ? "left" : index == right ? "right" : "compare")"
                    )
                    .contextMenu {
                        Button("Show on Left") {
                            if index == right { right = left }
                            left = index
                            zoom = 1
                            offset = .zero
                        }.disabled(index == left)
                    }
                }
            }.padding(.horizontal, 14)
        }.frame(height: 62).padding(.bottom, 12)
    }

    private var showDateOptions: Bool {
        guard draft.combines, !readOnly, let target = items.first(where: { $0.id == draft.keeper }),
            !target.traits.contains(.companion)
        else { return false }
        return DateEvidence.captureChoices(items).count > 1 || draft.needsDate
            || draft.explicitDate == true || target.recordedDate == nil
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if model.isApplying {
                Text("Applying changes…").foregroundStyle(.secondary)
                Spacer()
            } else if model.isDismissed(match) {
                Text("Dismissed").foregroundStyle(.secondary)
                Spacer()
                Button("Restore") { model.restore(match) }
            } else if blocked {
                Text("Already included in another change.").foregroundStyle(.secondary)
                Spacer()
                skipButton
                reviewButton
            } else if let protection {
                Label(protection, systemImage: "lock").foregroundStyle(.secondary)
                Spacer()
                skipButton
                dismissButton
            } else {
                if model.message != nil {
                    ReviewStatus()
                } else {
                    hint
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                skipButton
                if !isDate { dismissButton }
                if !pair && !isDate {
                    if single {
                        if queued != nil {
                            Button("Undo Removal") { model.unstage(match) }
                        } else {
                            Button("Mark for Removal") { model.stageRemoval(match) }
                                .keyboardShortcut(.delete, modifiers: [])
                        }
                    } else {
                        let issue = draft.problem(items)
                        Button("Keep \(draft.retained.count), Remove \(draft.remove.count)") { model.stage(draft) }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                            .disabled(issue != nil)
                            .help(issue ?? "Add this choice to Review and continue.")
                    }
                }
            }
        }.padding(.horizontal, 18).padding(.vertical, 10).frame(minHeight: 58)
    }

    @ViewBuilder private var hint: some View {
        if draft.needsDate {
            Text("Choose a date before picking a copy.")
        } else if isDate {
            Text("Skip to decide later.")
        } else if pair {
            if let queued, draft != queued {
                Text("Update Review to save your changes, or choose a different copy.")
            } else if queued != nil {
                Text("In Review. Choose either copy to change your decision.")
            } else if zoom > 1 {
                Text("Drag to compare. Use the buttons below each copy to choose.")
            } else {
                Text("Click the copy to keep. Review the other before removal.")
            }
        } else if single {
            Text(queued != nil ? "Marked for removal in Review." : "Review marked items before removing them.")
        } else {
            Text("Check each item you want to keep.")
        }
    }

    @ViewBuilder private var skipButton: some View {
        if model.selected == .review {
            Button("Back to Review") { model.focused = nil }
        } else {
            Button("Skip") { model.skip() }
                .keyboardShortcut("s", modifiers: [])
                .help("Move on without deciding. This item stays in the grid.")
        }
    }

    private var dismissButton: some View {
        Button(single ? "Keep" : (items.count == 2 ? "Keep Both" : "Keep All")) {
            model.dismiss(match)
        }
        .keyboardShortcut("k", modifiers: [])
        .help("Keep everything and hide this match on future scans. You can restore it from Dismissed.")
    }

    private var reviewButton: some View {
        Button("Review (\(model.plan.entries.count))") { model.openReview() }
            .help("See all pending changes. This doesn’t add a new choice.")
    }
}
