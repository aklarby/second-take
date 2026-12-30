import SwiftUI

struct SharedBrowser: View {
    let report: SharedReport
    @Binding var album: String?
    @Binding var status: SharedStatus
    @Binding var selection: Int?
    @Binding var query: String
    let lastViewed: Int?

    private var group: SharedReport.Group { report.group(album) }
    private var filtered: [Album] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? report.albums : report.albums.filter { $0.name.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        HStack(spacing: 0) {
            albumList
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                if group.count == 0 {
                    ContentUnavailableView("No Items Visible", systemImage: "photo.on.rectangle")
                } else {
                    filter
                    if group[status].isEmpty {
                        ContentUnavailableView {
                            Label(
                                allSaved ? "All Items Are in Your Library" : "No Items in This View",
                                systemImage: allSaved ? "checkmark.circle" : "photo.on.rectangle")
                        } description: {
                            Text(
                                allSaved
                                    ? "Choose In Library to see the matching copies."
                                    : "Choose another category or album.")
                        }
                    } else {
                        grid
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var allSaved: Bool { group[.saved].count == group.count && group.count > 0 }

    private var albumList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if report.albums.count > 5 {
                TextField("Find an Album", text: $query).textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12).padding(.top, 8)
            }
            List(
                selection: Binding(
                    get: { album ?? "" },
                    set: { (value: String?) in
                        guard let value else { return }
                        album = value.isEmpty ? nil : value
                        if status == .unchecked && report.group(album)[.unchecked].isEmpty { status = .noMatch }
                    })
            ) {
                Label("All Albums", systemImage: "square.stack")
                    .badge(report.rows.count).tag("")
                ForEach(filtered) { entry in
                    Label(entry.name, systemImage: "rectangle.stack.person.crop")
                        .lineLimit(1).help(entry.name).badge(report.group(entry.id).count).tag(entry.id)
                }
                if filtered.isEmpty {
                    Text("No Matching Albums").foregroundStyle(.secondary)
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
        }
        .padding(.top, 6).frame(width: 203)
        .background(.quaternary.opacity(0.38))
    }

    private var filter: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Show", selection: $status) {
                ForEach(SharedStatus.allCases) { value in
                    let count = group[value].count
                    if count > 0 || value != .unchecked {
                        Text("\(value.rawValue) (\(count.formatted()))").tag(value)
                    }
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize(horizontal: false, vertical: true)
            .controlSize(!group[.unchecked].isEmpty && group.count >= 100 ? .small : .regular)
            Text(status.explanation).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 18).padding(.vertical, 14)
    }

    private var grid: some View {
        let positions = group[status]
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 134), spacing: 10)], alignment: .leading, spacing: 15) {
                    ForEach(positions.indices, id: \.self) { offset in
                        let item = report.rows[positions[offset]].shared
                        Button {
                            selection = offset
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Thumbnail(item: item, localOnly: true)
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(.rect(cornerRadius: 5))
                                Text(caption(item)).font(.callout).lineLimit(1).truncationMode(.tail)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(offset)
                        .help("View \(item.name)")
                        .accessibilityLabel("View \(item.name), \(caption(item))")
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 18)
            }.onAppear {
                if let lastViewed, positions.indices.contains(lastViewed) {
                    reader.scrollTo(lastViewed, anchor: .center)
                }
            }
        }.id((album ?? "") + status.rawValue)
    }

    private func caption(_ item: Media) -> String {
        if album == nil, let first = item.albums.first {
            return first.name + (item.albums.count > 1 ? " +\(item.albums.count - 1)" : "")
        }
        return item.date?.formatted(date: .abbreviated, time: .omitted) ?? item.name
    }
}
