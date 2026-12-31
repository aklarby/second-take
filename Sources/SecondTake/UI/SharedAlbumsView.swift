import SwiftUI

@MainActor
private final class AlbumSession: ObservableObject {
    @Published var note = ProgressNote(label: "Reading Shared Albums")
    @Published var report: SharedReport?
    @Published var problem: Notice?
    @Published var attempt = UUID()
    private let previews = SharedPreviewCache()

    func check(items: [String: Media], sample: Bool) async {
        let token = attempt
        let worker = SharedCheck { [weak self] note in
            await self?.update(note, token: token)
        }
        do {
            let result: SharedReport
            if sample {
                result = try await worker.sample(Array(items.values))
            } else {
                result = try await worker.run(previous: items, previews: previews)
            }
            try Task.checkCancellation()
            if token == attempt { report = result }
        } catch {
            if !Task.isCancelled && token == attempt {
                problem = .forError(error, title: "Couldn’t Check Shared Albums")
            }
        }
    }

    private func update(_ note: ProgressNote, token: UUID) {
        if token == attempt { self.note = note }
    }

    func retry() {
        report = nil
        problem = nil
        note = ProgressNote(label: "Reading Shared Albums")
        attempt = UUID()
    }
}

struct SharedAlbumsView: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = AlbumSession()
    @State private var album: String?
    @State private var status: SharedStatus = .noMatch
    @State private var selection: Int?
    @State private var lastViewed: Int?
    @State private var query = ""
    @State private var help = false

    private var running: Bool { session.report == nil && session.problem == nil }
    private var positions: [Int] { session.report?.group(album)[status] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let report = session.report {
                if report.rows.isEmpty {
                    empty(report)
                } else if let selection, positions.indices.contains(selection) {
                    SharedDetail(row: report.rows[positions[selection]])
                        .id(report.rows[positions[selection]].id)
                } else {
                    SharedBrowser(
                        report: report, album: $album, status: $status, selection: $selection,
                        query: $query, lastViewed: lastViewed)
                }
            } else if let problem = session.problem {
                ContentUnavailableView {
                    Label(problem.title, systemImage: "person.2.crop.square.stack")
                } description: {
                    Text(problem.message)
                } actions: {
                    if problem.opensPhotosSettings {
                        Button("Open System Settings") { PhotosSettings.open() }
                    }
                }
            } else {
                loading
            }
            if let report = session.report, !report.rows.isEmpty {
                Divider()
                footer(report)
            }
        }
        .frame(width: 850, height: 540)
        .onChange(of: album) { _, _ in lastViewed = nil }
        .onChange(of: status) { _, _ in lastViewed = nil }
        .task(id: session.attempt) {
            lastViewed = nil
            await session.check(items: model.items, sample: model.demo)
            guard !Task.isCancelled, let report = session.report else { return }
            if !report.albums.contains(where: { $0.id == album }) { album = nil }
            status = report.group(album).first
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let selection {
                Button {
                    lastViewed = selection
                    self.selection = nil
                } label: {
                    Label("Back", systemImage: "chevron.backward")
                }
                .keyboardShortcut(.cancelAction)
                Text(status == .possible ? "Possible Match" : status.rawValue).font(.title3.bold())
                Spacer()
                if positions.count > 1 {
                    Text("\((selection + 1).formatted()) of \(positions.count.formatted())")
                        .monospacedDigit().foregroundStyle(.secondary)
                    ControlGroup {
                        Button {
                            self.selection = selection - 1
                        } label: {
                            Label("Previous", systemImage: "chevron.left")
                        }.disabled(selection == 0).keyboardShortcut(.leftArrow, modifiers: [])
                        Button {
                            self.selection = selection + 1
                        } label: {
                            Label("Next", systemImage: "chevron.right")
                        }.disabled(selection + 1 >= positions.count).keyboardShortcut(.rightArrow, modifiers: [])
                    }.labelStyle(.iconOnly)
                }
            } else {
                Text(model.demo ? "Sample Shared Albums" : "Shared Albums")
                    .font(.title2.weight(.semibold))
                Spacer()
                if !running {
                    Button("Check Again") { session.retry() }
                        .keyboardShortcut("r")
                }
            }
            if running {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            } else {
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(.horizontal, 20).frame(height: 58)
    }

    private func footer(_ report: SharedReport) -> some View {
        HStack(spacing: 12) {
            if model.demo {
                Text("This example uses sample photos and videos.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        "Checked \(report.checked.formatted()) of \(report.total.formatted()) library previews on this Mac."
                    )
                    if report.limited {
                        Text("Photos access is limited. Some albums and items may be missing.")
                    } else if report.checked < report.total {
                        Text("Some previews were unavailable. Hidden items are excluded.")
                    } else {
                        Text("Hidden items are excluded. No iCloud downloads or library changes.")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("How to Save") { help.toggle() }
                .popover(isPresented: $help) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Save a Copy in Photos").font(.headline)
                        Text("Open the shared album in Photos and select the photos or videos you want to keep.")
                        Text(
                            "Control-click your selection and choose **Save to Library** or **Import**. Then come back and click **Check Again**."
                        )
                        Text("Shared copies may have a lower resolution or different dates.")
                            .foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true).padding(18).frame(width: 324)
                }
            if !model.demo, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
                Button("Open Photos") { NSWorkspace.shared.open(url) }
            }
        }.padding(.horizontal, 20).frame(height: 58)
    }

    private var loading: some View {
        VStack(spacing: 14) {
            if let fraction = session.note.fraction {
                ProgressView(value: fraction).frame(width: 300)
            } else {
                ProgressView()
            }
            Text(session.note.label).font(.title3.weight(.semibold))
            if session.note.total > 0 {
                Text("\(session.note.done.formatted()) of \(session.note.total.formatted())")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Text("Uses local previews and originals only. Your library won’t change.")
                .foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func empty(_ report: SharedReport) -> some View {
        ContentUnavailableView {
            Label(
                report.albums.isEmpty ? "No Shared Albums Visible" : "No Shared Items Visible",
                systemImage: "person.2.crop.square.stack")
        } description: {
            if report.limited {
                Text(
                    "Photos access is limited. Check Second Take’s access in System Settings → Privacy & Security → Photos."
                )
            } else {
                Text(
                    "Check that Shared Albums is turned on in Photos → Settings → iCloud and your albums have synced. iCloud Shared Photo Library is a separate feature."
                )
            }
        }
    }
}
