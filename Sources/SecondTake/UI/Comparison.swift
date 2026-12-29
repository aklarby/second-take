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
    private var readOnly: Bool { model.selected == .dismissed || blocked || protection != nil }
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
                Divider()
                actions
            }
            if model.showInfo {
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
        .onDisappear { playback.reset() }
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
                    StillPane(item: item, zoom: $zoom, offset: $offset)
                }
            }
            .clipShape(.rect(cornerRadius: 9))
            .overlay {
                if !single && selected && !readOnly {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 2.5)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !single && !readOnly { choose(item) } }
            if single || readOnly {
                details(item)
            } else {
                Button {
                    choose(item)
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(
                            systemName: pair
                                ? (selected ? "circle.inset.filled" : "circle")
                                : (selected ? "checkmark.square.fill" : "square")
                        )
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        .font(.system(size: 17, weight: .medium)).padding(.top, 1)
                        details(item)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pair ? "Keep \(item.name)" : (selected ? "Uncheck to remove this item" : "Keep \(item.name)"))
                .accessibilityLabel("Keep \(item.name) from \(item.origin)")
                .accessibilityValue("\(item.dimensions), \(item.sizeText), \(item.dates.first?.display ?? "No date")")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(maxWidth: .infinity)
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
            HStack {
                Text(item.dates.first?.display ?? "No capture date").lineLimit(1)
                Spacer()
                if let start = match.offsets[item.id] {
                    Text("Starts at \(start.clockTime)")
                } else if item.isVideo {
                    Text(item.duration.clockTime)
                }
            }.font(.callout).foregroundStyle(.secondary)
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
        if let problem = draft.toggle(item, members: items, settings: model.settings) {
            model.status(problem)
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

    private var actions: some View {
        Group {
            if model.selected == .dismissed {
                HStack {
                    Text("Dismissed").foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore") { model.restore(match) }
                }
            } else if blocked {
                HStack {
                    Text("One of these items is already in another change.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Review Changes…") { model.section = .review }
                }
            } else if let protection {
                HStack {
                    Label(protection, systemImage: "lock").foregroundStyle(.secondary)
                    Spacer()
                    dismissButton
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        dismissButton
                        Spacer(minLength: 0)
                        detailsControl
                        Spacer(minLength: 0)
                        reviewButtons
                    }
                    VStack(spacing: 12) {
                        detailsControl
                        HStack(spacing: 8) {
                            dismissButton
                            Spacer()
                            reviewButtons
                        }
                    }.padding(.vertical, 12)
                }
            }
        }.padding(.horizontal, 18).frame(minHeight: 60)
    }

    private var dismissButton: some View {
        Button(single ? "Dismiss" : (items.count == 2 ? "Keep Both" : "Keep All")) {
            model.dismiss(match)
        }.help("Dismiss without deleting. Restore this group from Dismissed at any time.")
    }

    @ViewBuilder private var detailsControl: some View {
        if draft.combines || match.kind == .dates {
            if let keeper = items.first(where: { $0.id == draft.keeper }), keeper.traits.contains(.companion) {
                Label("Related files are protected", systemImage: "lock").foregroundStyle(.secondary)
            } else {
                CaptureDateControl(items: items, draft: $draft)
            }
        } else if !single {
            if draft.remove.isEmpty {
                Text(isVideo ? "Uncheck a video to remove it." : "Uncheck a photo to remove it.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Keeping \(draft.retained.count) of \(items.count)").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var reviewButtons: some View {
        if single && match.kind != .dates, let item = items.first {
            Button("Review Removal…") {
                draft.remove = [item.id]
                model.stage(draft)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!item.canRemove)
        } else {
            let issue = draft.problem(items)
            if model.selected != .review && model.visible.last?.id != match.id {
                Button("Save & Next") { model.stage(draft, thenReview: false) }
                    .disabled(issue != nil).help(issue ?? "Save this choice and continue. No files are changed.")
            }
            Button(model.selected == .review ? "Update Review" : "Review Changes…") { model.stage(draft) }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(issue != nil)
                .help(issue ?? "See what will be kept and removed before you confirm.")
        }
    }
}
