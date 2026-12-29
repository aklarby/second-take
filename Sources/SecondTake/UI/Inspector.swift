import SwiftUI

/// Show one choice per actual time. File creation timestamps are fallback
/// evidence and stay out of the way when capture dates exist.
struct CaptureDateControl: View {
    let items: [Media]
    @Binding var draft: Decision
    @State private var editing = false
    @State private var custom = Date.now

    private var current: Media? { items.first { $0.id == draft.keeper } }
    private var date: DateEvidence? {
        if let chosen = draft.selectedDate { return chosen }
        guard let current else { return nil }
        return current.dates.first { $0.value == current.recordedDate } ?? current.dates.first
    }
    private var choices: [DateEvidence] {
        draft.dateChoices(items)
    }
    private func source(_ candidate: DateEvidence) -> String {
        let file = items.first { $0.dates.contains(candidate) }
        switch candidate.source {
        case .camera, .movie, .library:
            guard let file else { return candidate.source.label }
            if items.filter({ $0.name == file.name }).count > 1 { return file.origin }
            return file.name
        case .filename: return "Filename"
        default: return candidate.source.label
        }
    }
    private func choose(_ option: DateEvidence?) {
        draft.selectDate(option)
    }
    private var title: String {
        if draft.needsDate { return "Choose a Date" }
        if let choice = date, draft.selectedDate != nil || current?.recordedDate != nil { return choice.display }
        return "Set Date…"
    }

    var body: some View {
        HStack(spacing: 7) {
            if draft.retained.count > 1, let current {
                Text("Date for \(current.name)").foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
            } else {
                Text("Date to Keep").foregroundStyle(.secondary).fixedSize()
            }
            Menu {
                let capture = choices.filter { $0.source != .filesystem }
                let file = choices.filter { $0.source == .filesystem }
                ForEach(capture, id: \.self) { candidate in option(candidate) }
                if !file.isEmpty {
                    if !capture.isEmpty {
                        Menu("File Creation Dates") { ForEach(file, id: \.self) { candidate in option(candidate) } }
                    } else {
                        ForEach(file, id: \.self) { candidate in option(candidate) }
                    }
                }
                Divider()
                if current?.recordedDate == nil && (draft.selectedDate != nil || draft.needsDate) {
                    Button("Leave Date Unchanged") { choose(nil) }
                }
                Button("Custom Date…") {
                    custom = date?.value ?? Date.now
                    editing = true
                }
            } label: {
                Label(title, systemImage: "calendar")
            }
            .fixedSize()
            .help("Use a date from any copy or set one yourself.")
            .popover(isPresented: $editing) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Custom Date").font(.headline)
                    TimestampField(date: $custom).fixedSize()
                    Text(TimeZone.current.localizedName(for: .generic, locale: .current) ?? TimeZone.current.identifier)
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                        Button("Use Date") {
                            choose(.init(value: custom, source: .manual, zone: TimeZone.current.identifier))
                            editing = false
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }.padding(18).frame(minWidth: 290)
            }
        }
    }

    private func option(_ candidate: DateEvidence) -> some View {
        let selected = !draft.needsDate && abs(date?.value.timeIntervalSince(candidate.value) ?? 999) < 1
        return Button {
            if candidate.source == .filename {
                // A date-only filename gives no evidence of the time of day.
                // Ask the user to confirm the time before recording a timestamp.
                let time = Calendar.current.dateComponents(
                    [.hour, .minute, .second], from: date?.value ?? candidate.value)
                custom =
                    Calendar.current.date(
                        bySettingHour: time.hour ?? 12, minute: time.minute ?? 0,
                        second: time.second ?? 0, of: candidate.value) ?? candidate.value
                editing = true
            } else {
                choose(candidate)
            }
        } label: {
            if selected {
                Label("\(candidate.display) (\(source(candidate)))", systemImage: "checkmark")
            } else {
                Text("\(candidate.display) (\(source(candidate)))")
            }
        }
    }
}

struct Inspector: View {
    let items: [Media]
    @Binding var draft: Decision
    @EnvironmentObject private var model: Workspace
    private var target: Media? { items.first { $0.id == draft.keeper } }
    private var sources: [Media] { draft.contributors(items) }
    private var places: [Place] { Array(Set(sources.compactMap(\.place))).sorted { $0.display < $1.display } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if draft.match.ids.count > 1 {
                    section(draft.match.kind.rawValue) {
                        Text(draft.match.kind.detail).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let target, draft.combines || draft.match.kind == .dates {
                    if draft.retained.count > 1 && draft.combines {
                        section("Apply Details To") {
                            Picker(
                                "Apply Details To",
                                selection: Binding(
                                    get: { draft.keeper },
                                    set: {
                                        draft.chooseKeeper($0, members: items, settings: model.settings)
                                    })
                            ) {
                                ForEach(items.filter { !draft.remove.contains($0.id) }) { item in
                                    Text(item.name).tag(item.id)
                                }
                            }.labelsHidden()
                        }
                    }
                    if target.isPhotoLibrary {
                        section("Preserve") {
                            Toggle("Favorite", isOn: $draft.favorite)
                            if draft.combines {
                                Toggle("Combine Editable Albums", isOn: $draft.albums)
                                if !target.traits.contains(.limitedMetadata) {
                                    Toggle(
                                        "Caption and Keywords",
                                        isOn: Binding(
                                            get: { draft.text },
                                            set: { enabled in
                                                draft.text = enabled
                                                if enabled && draft.caption == nil {
                                                    draft.caption = sources.compactMap(\.caption).first
                                                }
                                            }))
                                    let captions = Array(Set(sources.compactMap(\.caption))).sorted()
                                    if draft.text && captions.count > 1 {
                                        Picker("Caption", selection: $draft.caption) {
                                            ForEach(captions, id: \.self) { text in Text(text).tag(Optional(text)) }
                                        }.labelsHidden()
                                    }
                                }
                            }
                        }
                    }
                    if !places.isEmpty {
                        section("Location") {
                            Picker("Location", selection: $draft.location) {
                                if target.place == nil { Text("No Location").tag(Place?.none) }
                                ForEach(places, id: \.self) { place in Text(place.display).tag(Optional(place)) }
                            }.labelsHidden()
                        }
                    }
                    if let change = draft.changes(items) {
                        section("Changes to \(target.name)") {
                            ForEach(change.descriptions, id: \.self) { description in
                                Text(description).font(.callout).textSelection(.enabled)
                            }
                        }
                    }
                }
                ForEach(draft.warnings(items), id: \.self) { text in
                    Label(text, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    section(item.name) { info(item) }
                    Divider()
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline).textSelection(.enabled)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func info(_ item: Media) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(model.demo ? item.origin : item.file?.path ?? "Photos Library").textSelection(.enabled)
            Text("\(item.dimensions), \(item.sizeText)")
            if item.isVideo {
                Text(
                    "\(item.duration.clockTime), \(item.frameRate.formatted(.number.precision(.fractionLength(1)))) fps"
                )
            }
            if !item.traits.isEmpty { Text(item.traits.map(\.label).sorted().joined(separator: ", ")) }
            ForEach(item.dates, id: \.self) { date in
                VStack(alignment: .leading) {
                    Text(date.source.label).fontWeight(.medium).foregroundStyle(.primary)
                    Text(date.display)
                }.padding(.top, 3)
            }
            if let place = item.place { Text(place.display).textSelection(.enabled) }
            if let caption = item.caption { Text(caption).textSelection(.enabled) }
            if !item.keywords.isEmpty { Text(item.keywords.joined(separator: ", ")) }
            if !item.albums.isEmpty { Text(item.albums.map(\.name).joined(separator: ", ")) }
            if let url = item.file, !model.demo {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }.foregroundStyle(.secondary).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
    }
}
