import SwiftUI

struct Review: View {
    @EnvironmentObject private var model: Workspace
    @State private var clearing = false

    var body: some View {
        if model.plan.entries.isEmpty {
            ContentUnavailableView {
                Label("Nothing to Review", systemImage: "checklist")
            } description: {
                Text("Choose the photos or videos you want to keep. You’ll see the proposed changes here.")
            } actions: {
                Button("Continue Browsing") { model.resumeBrowsing() }
            }
        } else {
            VStack(spacing: 0) {
                HStack {
                    Button("Continue Browsing") { model.resumeBrowsing() }
                    Text(
                        model.demo
                            ? "This is a sample. Your library won’t change." : "Nothing changes until you confirm."
                    )
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Review…") { clearing = true }
                        .disabled(model.isApplying)
                        .confirmationDialog(
                            "Discard all saved choices?", isPresented: $clearing, titleVisibility: .visible
                        ) {
                            Button("Clear Review", role: .destructive) { model.clearPlan() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("All your photos and videos will stay where they are.")
                        }
                }.padding(.horizontal, 20).padding(.vertical, 12)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(model.plan.entries) { entry in
                            ReviewRow(entry: entry, items: model.members(entry.match))
                            Divider()
                        }
                    }.padding(20)
                }
                Divider()
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.summary.headline).font(.headline)
                        Text(model.summary.detail).foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    Button(model.demo ? "Try Changes…" : "Apply Changes…") { model.confirmApply = true }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(model.busy)
                }.padding(18)
            }
        }
    }
}

private struct ReviewRow: View {
    @EnvironmentObject private var model: Workspace
    let entry: Decision
    let items: [Media]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(entry.match.kind.rawValue).font(.headline)
                Spacer()
                if !entry.singleRemoval {
                    Button("Change Choice") { model.show(entry.match) }
                }
                Button("Undo") { model.unstage(entry.match) }.help("Remove this change from Review")
                    .disabled(model.isApplying)
            }
            let keep = items.filter { !entry.remove.contains($0.id) }
            let remove = items.filter { entry.remove.contains($0.id) }
            let ordered = keep.filter { $0.id == entry.keeper } + keep.filter { $0.id != entry.keeper }
            ForEach(Array(ordered.prefix(expanded ? keep.count : 2))) { item in
                row(item, keeping: true)
                if item.id == entry.keeper, let changes = entry.changes(items) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(changes.descriptions, id: \.self) { line in
                            Text(line).font(.callout.weight(.medium)).textSelection(.enabled)
                        }
                    }.padding(.leading, 71)
                }
            }
            ForEach(Array(remove.prefix(expanded ? remove.count : 2))) { item in row(item, keeping: false) }
            if keep.count > 2 || remove.count > 2 {
                Button(expanded ? "Show Less" : "Show All \(items.count) Items") { expanded.toggle() }
                    .buttonStyle(.link)
            }
            ForEach(entry.warnings(items), id: \.self) { text in
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).font(.callout)
            }
        }
    }

    private func row(_ item: Media, keeping: Bool) -> some View {
        let destination = item.isPhotoLibrary ? "Recently Deleted" : "Move to Trash"
        return HStack(spacing: 12) {
            Thumbnail(item: item, compact: true).frame(width: 59, height: 48).clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                MediaSummary(item: item)
                if let file = item.file, !model.demo {
                    Text(file.deletingLastPathComponent().path(percentEncoded: false))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(file.path)
                }
            }
            Spacer(minLength: 4)
            if let date = item.recordedEvidence {
                Text(date.display).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 163, alignment: .trailing)
            }
            Label(keeping ? "Keep" : destination, systemImage: keeping ? "checkmark.circle" : "trash")
                .foregroundStyle(keeping ? Color.green : Color.red)
                .frame(width: 145, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(keeping ? "Keep" : destination), \(item.name), \(item.origin), \(item.dimensions), \(item.recordedEvidence?.display ?? "No date")"
        )
    }
}

struct Confirmation: ViewModifier {
    @EnvironmentObject private var model: Workspace

    func body(content: Content) -> some View {
        content.confirmationDialog(
            model.demo ? "Try these changes?" : "Apply the reviewed changes?",
            isPresented: $model.confirmApply, titleVisibility: .visible
        ) {
            if model.demo {
                Button("Try Changes") { model.apply() }
            } else {
                Button("Apply Changes", role: model.summary.removed > 0 ? .destructive : nil) { model.apply() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                model.demo
                    ? "Try the reviewed changes on the sample library. Your own files and Photos library are never touched."
                    : model.summary.confirmation)
        }
    }
}
