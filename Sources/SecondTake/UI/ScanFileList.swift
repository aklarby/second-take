import SwiftUI

/// Large optimized libraries can have tens of thousands of skipped originals.
/// Only build accessibility elements and selectable text for the visible page.
struct ScanFileList<Element, Row: View>: View {
    let entries: [Element]
    let name: (Element) -> String
    @ViewBuilder let row: (Element) -> Row
    @State private var query = ""
    @State private var start = 0
    private let size = 50

    private var filtered: [Element] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return entries }
        return entries.filter { name($0).localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        let matches = filtered
        let lower = start < matches.count ? start : 0
        let upper = min(lower + size, matches.count)
        VStack(spacing: 6) {
            if entries.count > size {
                HStack {
                    TextField("Find by Filename", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: query) { _, _ in start = 0 }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Label("Clear Search", systemImage: "xmark.circle.fill")
                        }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    if !matches.isEmpty {
                        Text("\((lower + 1).formatted())–\(upper.formatted()) of \(matches.count.formatted())")
                            .monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    }
                    ControlGroup {
                        Button {
                            start = max(0, lower - size)
                        } label: {
                            Label("Previous Files", systemImage: "chevron.left")
                        }.disabled(lower == 0)
                        Button {
                            start = upper
                        } label: {
                            Label("Next Files", systemImage: "chevron.right")
                        }.disabled(upper == matches.count)
                    }.labelStyle(.iconOnly)
                }
            }
            if matches.isEmpty {
                Text("No Matching Filenames").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(lower..<upper, id: \.self) { index in
                            row(matches[index])
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }.padding(8)
                }
                .id("\(lower)-\(query)")
                .background(.background, in: .rect(cornerRadius: 6))
            }
        }
    }
}
