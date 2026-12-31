import SwiftUI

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
                    if draft.combines && !target.traits.contains(.companion) {
                        section("Date to Keep") { CaptureDateControl(items: items, draft: $draft, compact: true) }
                    }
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
