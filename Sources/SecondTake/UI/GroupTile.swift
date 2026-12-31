import SwiftUI

struct GroupTile: View {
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
    private var decision: Decision? { model.staged[match.id] }
    private var combines: Bool { match.kind == .duplicates || match.kind == .versions }
    private var isPair: Bool { combines && members.count == 2 }
    private var dismissTitle: String { single ? "Keep" : (members.count == 2 ? "Keep Both" : "Keep All") }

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
                                    .overlay(alignment: .topLeading) {
                                        if let decision, !single {
                                            Text(decision.remove.contains(item.id) ? "Remove" : "Keep")
                                                .font(.callout.weight(.medium)).foregroundStyle(.white)
                                                .padding(.horizontal, 7).padding(.vertical, 4)
                                                .background(.black.opacity(0.65), in: .rect(cornerRadius: 6))
                                                .padding(7)
                                        }
                                    }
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
            if isPair && !staged && !blocked && model.selected != .dismissed {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(members) { item in
                        copyDetails(item)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                        if match.kind == .dates, let item = members.first, !staged && !blocked {
                            dateSummary(item)
                        } else {
                            Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if !selecting { more }
                }.padding(.horizontal, 2)
            }
            if !selecting {
                quickActions.disabled(model.isApplying)
            }
        }
    }
    private var more: some View {
        Menu {
            options
        } label: {
            Image(systemName: "ellipsis.circle").imageScale(.large)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions")
    }

    private func copyDetails(_ item: Media) -> some View {
        let distinguishSource = members[0].origin != members[1].origin
        let name = distinguishSource ? item.origin : item.name
        let day = item.recordedDate?.formatted(date: .abbreviated, time: .omitted)
        return VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.headline).truncationMode(.middle)
            ViewThatFits(in: .horizontal) {
                if match.kind == .duplicates, let day {
                    Text("\(day), \(item.sizeText)")
                }
                Text("\(item.dimensions), \(item.sizeText)")
                Text(item.sizeText)
            }.foregroundStyle(.secondary).font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
        .help(
            [item.name, item.origin, item.dimensions, item.sizeText, item.recordedEvidence?.display].compactMap { $0 }
                .joined(separator: "\n"))
    }
    private var title: String {
        if single { return members.first?.name ?? match.kind.rawValue }
        if let date = members.compactMap(\.date).min() { return date.formatted(date: .abbreviated, time: .omitted) }
        return members.first?.name ?? match.kind.rawValue
    }
    private var detail: String {
        if selecting && marked { return "Selected for Removal" }
        if selecting && !selectable && !staged && !blocked { return "Protected" }
        if let decision {
            if decision.singleRemoval { return "Marked for Removal" }
            if match.kind == .dates, let date = decision.selectedDate { return date.display }
            return "Keep \(decision.retained.count), Remove \(decision.remove.count)"
        }
        if blocked { return "Included in Another Change" }
        if single { return match.kind == .dates ? match.reason : "\(members[0].dimensions), \(members[0].sizeText)" }
        let count = members.count
        let label = members[0].isVideo ? "videos" : "photos"
        return "\(count) \(label), \(model.total(match).storage) total"
    }

    private func dateSummary(_ item: Media) -> some View {
        let choices = DateComparison(item: item)
        let sameDay = choices.current?.dayText == choices.alternatives.first?.dayText
        func row(_ date: DateEvidence) -> some View {
            HStack(spacing: 6) {
                Text(date.sourceTitle)
                Text(sameDay ? date.timeText ?? date.dayText : date.dayText).layoutPriority(1)
            }
            .help("\(date.sourceTitle)   \(date.display)")
        }
        return VStack(alignment: .leading, spacing: 3) {
            if let current = choices.current {
                row(current)
            } else {
                Text("No capture date")
            }
            if let alternative = choices.alternatives.first {
                row(alternative)
            } else {
                Text(match.reason)
            }
        }.font(.callout).foregroundStyle(.secondary).lineLimit(1)
    }

    @ViewBuilder private var quickActions: some View {
        if model.selected == .dismissed {
            Button("Restore") { model.restore(match) }
        } else if staged {
            Button(decision?.singleRemoval == true ? "Undo Removal" : "Undo Choice") { model.unstage(match) }
        } else if blocked {
            Button("View in Review") { model.openReview() }.buttonStyle(.link)
        } else if single && match.kind != .dates {
            if selectable {
                Button("Mark for Removal") { model.stageRemoval(match) }
                    .help("Add to Review. Nothing is removed until you confirm.")
            } else {
                Label("Protected", systemImage: "lock").foregroundStyle(.secondary)
            }
        } else if combines {
            let draft = Decision(match, members: members, settings: model.settings)
            HStack(spacing: 7) {
                if isPair && !draft.needsDate && Decision.protection(members, kind: match.kind) == nil {
                    keep(0, draft: draft)
                    keep(1, draft: draft)
                    keepAll
                } else {
                    if draft.readyForBatch(members) {
                        Button("Merge \(members.count) Copies") { model.stage(draft) }
                            .help("Keep \(members[0].name) and mark the other copies for removal in Review.")
                    } else {
                        Button(draft.needsDate ? "Choose Date…" : "Compare…") { model.show(match) }
                    }
                    keepAll
                }
                if isPair {
                    Spacer(minLength: 0)
                    more
                }
            }
        }
    }

    private func keep(_ index: Int, draft: Decision) -> some View {
        let item = members[index]
        let other = members[1 - index]
        return Button(index == 0 ? "Keep Left" : "Keep Right") {
            var choice = draft
            if let issue = choice.toggle(item, members: members, settings: model.settings) {
                model.status(issue)
            } else {
                model.stage(choice)
            }
        }
        .disabled(!other.canRemove)
        .help("Keep \(item.name) (\(item.dimensions), \(item.sizeText)). Review removal of \(other.name).")
        .accessibilityHint("Keep \(item.name) from \(item.origin) and mark \(other.name) for removal.")
    }

    private var keepAll: some View {
        Button(dismissTitle) { model.dismiss(match) }
            .help("Keep everything. This match won’t appear again unless you restore it from Dismissed.")
    }
    @ViewBuilder private var options: some View {
        Button(single ? "Inspect" : "Compare") { model.show(match) }
        if model.selected == .dismissed {
            Button("Restore") { model.restore(match) }
        } else {
            if staged {
                Button("Undo Choice") { model.unstage(match) }
            }
            if !blocked {
                Button(match.kind == .dates ? "Keep Current Date" : dismissTitle) { model.dismiss(match) }
            }
        }
        if let url = members.first?.file, !model.demo {
            Divider()
            Button("Show First in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}
