import SwiftUI

struct Welcome: View {
    @EnvironmentObject private var model: Workspace
    @State private var showStorage = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            SampleStack().padding(.bottom, 23)
            Text("Second Take").font(.system(size: 34, weight: .bold)).tracking(-0.8)
            Text("Compare photos and videos, choose your favorites,\nand keep the dates that matter.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                .font(.title3).lineSpacing(3).padding(.top, 9)
            VStack(spacing: 12) {
                if !model.previous.isEmpty {
                    Button {
                        model.start(model.previous)
                    } label: {
                        Text("Rescan \(model.previous.title)").lineLimit(1).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                } else {
                    Button {
                        model.start(Sources(photos: true))
                    } label: {
                        Label("Scan Photos Library", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                }
                Button {
                    model.modal = .shared
                } label: {
                    Label("Check Shared Albums…", systemImage: "person.2.crop.square.stack")
                        .frame(maxWidth: .infinity)
                }
                Button {
                    model.modal = .sources
                } label: {
                    Label("Choose Sources…", systemImage: "folder").frame(maxWidth: .infinity)
                }
                Button("Explore Sample Library") { model.start(Sources(demo: true)) }
                    .buttonStyle(.link).font(.body).padding(.top, 6)
            }
            .controlSize(.large)
            .frame(width: 246).padding(.top, 23)
            if (model.previous.isEmpty || model.previous.photos) && !model.settings.allowCloud {
                Button {
                    showStorage.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Text("For a full offline scan, turn off Optimize Mac Storage.")
                        Image(systemName: "info.circle")
                    }
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout).padding(.top, 18)
                .popover(isPresented: $showStorage) { StorageGuidance().padding(16).frame(width: 324) }
            }
            Spacer()
            Label("Analyzed on your Mac. You review every change.", systemImage: "lock")
                .foregroundStyle(.secondary).font(.callout).padding(.bottom, 25)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SampleStack: View {
    private static let sheet: CGImage? = {
        guard let url = Bundle.main.url(forResource: "Summer", withExtension: "png"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()

    var body: some View {
        ZStack {
            if let image = Self.sheet {
                let unit = image.width / 3
                ForEach([3, 1, 0], id: \.self) { index in
                    if let photo = image.cropping(
                        to: CGRect(
                            x: (index % 3) * unit + 3, y: (index / 3) * unit + 3,
                            width: unit - 6, height: unit - 6))
                    {
                        Image(decorative: photo, scale: 1)
                            .resizable().frame(width: 126, height: 126)
                            .clipShape(.rect(cornerRadius: 14))
                            .padding(4)
                            .background(.white, in: .rect(cornerRadius: 17))
                            .shadow(color: .black.opacity(0.16), radius: 9, y: 5)
                            .rotationEffect(.degrees(index == 3 ? -13 : index == 1 ? 13 : -1))
                            .offset(x: index == 3 ? -85 : index == 1 ? 85 : 0, y: index == 0 ? -7 : 5)
                    }
                }
            } else {
                Image(systemName: "photo.stack").font(.system(size: 80)).foregroundStyle(.secondary)
            }
        }.frame(width: 330, height: 156).accessibilityHidden(true)
    }
}

struct ProgressScreen: View {
    @EnvironmentObject private var model: Workspace
    let note: ProgressNote
    var body: some View {
        VStack(spacing: 15) {
            if let progress = note.fraction {
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 42, weight: .medium, design: .rounded)).monospacedDigit()
                ProgressView(value: progress).frame(width: 320)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(model.paused ? "Scan paused" : note.label).font(.title2.weight(.semibold))
            if note.total > 0 {
                Text("\(note.done.formatted()) of \(note.total.formatted())")
                    .monospacedDigit().foregroundStyle(.secondary)
                if !note.summary.isEmpty {
                    Text(note.summary).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 435)
                }
            }
            if !model.isApplying {
                HStack {
                    Button("Cancel", role: .cancel) { model.cancel() }.keyboardShortcut(.cancelAction)
                    if note.label == "Analyzing photos and videos" || model.paused {
                        Button(model.paused ? "Resume" : "Pause") { model.togglePause() }
                    }
                }.padding(.top, 8)
                Text("You can pick up where you left off on your next scan.").font(.callout).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
