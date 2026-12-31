import SwiftUI

/// Check Dates is a comparison in its own right. Keep the values and their
/// sources visible even when the inspector is closed or the item is protected.
struct DateChoices: View {
    @EnvironmentObject private var model: Workspace
    let item: Media
    @Binding var draft: Decision
    let readOnly: Bool
    @State private var editing: DateEdit?
    private var dates: DateComparison { DateComparison(item: item) }
    private var queued: DateEvidence? { model.staged[draft.id]?.changes([item])?.date }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    if let current = dates.current {
                        dateBlock(
                            current,
                            title: item.isPhotoLibrary ? "Current in Photos" : "\(current.sourceTitle) (Current)")
                    } else {
                        Text(item.isPhotoLibrary ? "Current in Photos" : "Current Capture Date")
                            .font(.headline).foregroundStyle(.secondary)
                        Text("No date recorded").font(.title3.weight(.medium))
                    }
                    if !readOnly {
                        Button(dates.current == nil ? "Leave Undated" : "Keep Current Date") {
                            model.dismiss(draft.match)
                        }
                        .help("Leave this item unchanged and move it to Dismissed.")
                    }
                }
                ForEach(dates.alternatives, id: \.self) { choice in
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        dateBlock(choice, title: choice.sourceTitle)
                        if !readOnly {
                            if choice.source == .filename {
                                Button(inReview(choice) ? "Edit Time…" : "Use This Day…") {
                                    editing = DateEdit(
                                        candidate: choice, current: inReview(choice) ? queued : dates.current)
                                }
                                .help("The filename has no time. Check the time before using this day.")
                            } else if !inReview(choice) {
                                Button("Use This Date") { use(choice) }
                                    .accessibilityLabel("Use \(choice.display) from \(choice.sourceTitle)")
                            }
                        }
                    }
                }
                if let queued, !dates.alternatives.contains(where: inReview) {
                    Divider()
                    dateBlock(queued, title: queued.sourceTitle)
                }
                if !readOnly {
                    Divider()
                    if let file = dates.fileDate, !inReview(file) {
                        DisclosureGroup("File Creation Date") {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(file.display)
                                Button("Use File Date") { use(file) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 7)
                        }.font(.callout)
                    }
                    Button("Set Custom Date…") {
                        editing = DateEdit(current: queued ?? dates.current ?? dates.alternatives.first)
                    }
                    .buttonStyle(.link)
                    Text(
                        item.isPhotoLibrary
                            ? "Review the new date before it changes in Photos."
                            : "The new date goes in an XMP file beside the original after you confirm."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 310)
        .background(.bar)
        .popover(item: $editing) { edit in
            DateEditor(edit: edit, choose: use)
        }
    }

    private func dateBlock(_ date: DateEvidence, title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.headline).foregroundStyle(.secondary)
                if inReview(date) {
                    Spacer()
                    Label("In Review", systemImage: "checkmark.circle.fill").font(.callout)
                }
            }
            Text(date.dayText).font(.title2.weight(.semibold))
            Text(date.timeText ?? (inReview(date) ? queued?.timeText : nil) ?? "The filename has no time.")
                .font(.body).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
    }

    private func inReview(_ choice: DateEvidence) -> Bool {
        guard let queued else { return false }
        return choice == queued || queued.confirmsDay(of: choice)
    }

    private func use(_ value: DateEvidence) {
        var choice = draft
        choice.selectDate(value)
        if choice.changes([item]) == nil {
            model.status("That’s already the current date.")
            return
        }
        model.stage(choice)
    }
}

struct DateEdit: Identifiable {
    let id = UUID()
    let value: Date
    let zone: TimeZone
    let fromFilename: Bool

    init(candidate: DateEvidence? = nil, current: DateEvidence?) {
        let initial = candidate?.suggestedTime(from: current) ?? current
        value = initial?.value ?? .now
        zone = initial?.timeZone ?? .current
        fromFilename = candidate?.source == .filename
    }
}

struct DateEditor: View {
    @Environment(\.dismiss) private var dismiss
    let edit: DateEdit
    let choose: (DateEvidence) -> Void
    @State private var date: Date

    init(edit: DateEdit, choose: @escaping (DateEvidence) -> Void) {
        self.edit = edit
        self.choose = choose
        _date = State(initialValue: edit.value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(edit.fromFilename ? "Confirm the Time" : "Custom Date").font(.headline)
            if edit.fromFilename {
                Text("The filename gives only the day. Check the time or enter a new one.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            TimestampField(date: $date, timeZone: edit.zone).fixedSize()
            Text(edit.zone.localizedName(for: .generic, locale: .current) ?? edit.zone.identifier)
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Date") {
                    dismiss()
                    choose(.init(value: date, source: .manual, zone: edit.zone.identifier))
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(minWidth: 310, idealWidth: 335)
    }
}

/// A merge can keep the image from one copy and the timestamp from another.
struct CaptureDateControl: View {
    let items: [Media]
    @Binding var draft: Decision
    @State private var editing: DateEdit?
    private var keeper: Media? { items.first { $0.id == draft.keeper } }
    private var date: DateEvidence? { draft.selectedDate ?? keeper?.recordedEvidence }
    var compact = false

    private func source(_ candidate: DateEvidence) -> String {
        guard items.count == 2, let i = items.firstIndex(where: { $0.dates.contains(candidate) }) else {
            return candidate.sourceTitle
        }
        let side = items[1 - i].dates.contains(candidate) ? "Both" : (i == 0 ? "Left" : "Right")
        return "\(candidate.sourceTitle) (\(side))"
    }

    private func choose(_ candidate: DateEvidence) {
        if candidate.source == .filename {
            editing = DateEdit(candidate: candidate, current: date)
        } else {
            draft.selectDate(candidate)
        }
    }

    var body: some View {
        let choices = DateEvidence.choices(items)
        let dates = DateEvidence.captureChoices(items)
        let showChoices = !compact && (dates.count > 1 || draft.needsDate)
        HStack(spacing: 12) {
            if showChoices {
                Text(draft.needsDate ? "Choose a Date" : "Date to Keep")
                    .font(.headline).fixedSize()
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(dates, id: \.self) { option($0) }
                        if let date, date.source == .manual, !dates.contains(where: date.confirmsDay) { option(date) }
                    }.padding(.vertical, 4)
                }.fixedSize(horizontal: false, vertical: true)
            }
            Menu {
                ForEach(choices, id: \.self) { candidate in
                    Button("\(candidate.display) (\(source(candidate)))") { choose(candidate) }
                }
                if !choices.isEmpty { Divider() }
                Button("Use Kept Copy’s Date") { draft.selectDate(nil) }
                Button("Custom Date…") { editing = DateEdit(current: date) }
            } label: {
                if showChoices {
                    Label("More Dates", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                } else {
                    Label(date.map { $0.display } ?? "Set Date…", systemImage: "calendar")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose the date for \(keeper?.name ?? "the kept copy"), or set a custom date.")
        }
        .popover(item: $editing) { edit in
            DateEditor(edit: edit) { draft.selectDate($0) }
        }
    }

    private func option(_ candidate: DateEvidence) -> some View {
        let confirmed = date?.confirmsDay(of: candidate) == true
        let selected =
            !draft.needsDate && (confirmed || abs(date?.value.timeIntervalSince(candidate.value) ?? 999) < 0.5)
        return Button {
            choose(candidate)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: selected ? "circle.inset.filled" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source(candidate)).foregroundStyle(.secondary).font(.caption)
                    Text(confirmed ? (date?.display ?? candidate.display) : candidate.display)
                        .fontWeight(selected ? .medium : .regular)
                }
            }.padding(2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
