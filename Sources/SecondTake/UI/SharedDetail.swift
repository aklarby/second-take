import AVFoundation
import SwiftUI

struct SharedDetail: View {
    let row: SharedFinding
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @StateObject private var playback = Playback()
    @State private var tracks: [Media] = []

    private var items: [Media] { [row.shared] + [row.library].compactMap { $0 } }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                pane(row.shared, index: 0, label: row.shared.albums.map(\.name).joined(separator: ", "))
                if let library = row.library {
                    pane(library, index: 1, label: "Photos Library")
                }
            }
            if row.shared.isVideo {
                if playback.problem != nil {
                    Text("Video playback is unavailable on this Mac.").foregroundStyle(.secondary)
                } else if !playback.players.isEmpty {
                    Transport(playback: playback, items: tracks)
                }
            }
            Text(row.explanation).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 15).padding(.horizontal, 20)
        .task {
            guard row.shared.isVideo else { return }
            await playback.load(items, offsets: [:], allowCloud: false)
            var media = items
            for (i, player) in playback.players.enumerated() where media.indices.contains(i) {
                if let asset = player.currentItem?.asset,
                    let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty
                {
                    media[i].traits.insert(.audio)
                }
            }
            if !Task.isCancelled { tracks = media }
        }
        .onDisappear { playback.reset() }
    }

    private func pane(_ item: Media, index: Int, label: String) -> some View {
        VStack(spacing: 7) {
            Text(label).font(.headline).lineLimit(1).help(label).textSelection(.enabled)
            ZStack {
                Color.secondary.opacity(0.05)
                if item.isVideo {
                    if playback.players.indices.contains(index) {
                        MoviePane(player: playback.players[index])
                    } else {
                        MediaImage(item: item, fit: true, localOnly: true)
                    }
                } else {
                    StillPane(item: item, zoom: $zoom, offset: $offset, localOnly: true)
                }
            }
            .clipShape(.rect(cornerRadius: 7))
            VStack(spacing: 3) {
                Text(item.name).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(item.name)
                Text(metadata(item)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    .multilineTextAlignment(.center).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity)
    }

    private func metadata(_ item: Media) -> String {
        var parts = [item.dimensions]
        if item.isVideo { parts.append(item.duration.clockTime) }
        if item.traits.contains(.live) { parts.append("Live Photo") }
        if let date = item.dates.first { parts.append(date.display) }
        return parts.joined(separator: ", ")
    }
}
