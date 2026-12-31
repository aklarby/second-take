import AVFoundation
import SwiftUI

@MainActor
final class Playback: ObservableObject {
    @Published private(set) var players: [AVPlayer] = []
    @Published private(set) var playing = false
    @Published private(set) var problem: String?
    @Published var audible = -1 { didSet { updateSound() } }
    @Published var position = 0.0
    @Published var duration = 0.0
    private var starts = [Double]()
    private var observer: Any?
    private var session = UUID()

    func load(_ items: [Media], offsets: [String: Double], allowCloud: Bool) async {
        reset()
        guard let first = items.first, first.isVideo else { return }
        let token = session
        let offsets = items.map { offsets[$0.id] ?? 0 }
        let available = zip(items, offsets).map { $0.duration - $1 }.min() ?? 0
        do {
            var loaded = [AVPlayer]()
            for item in items {
                let asset = try await PreviewLoader.video(item, network: allowCloud)
                try Task.checkCancellation()
                let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                player.automaticallyWaitsToMinimizeStalling = false
                player.actionAtItemEnd = .pause
                loaded.append(player)
            }
            guard session == token else { return }
            players = loaded
            starts = offsets
            duration = max(0, available)
            updateSound()
            seek(0)
            observer = loaded[0].addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 15), queue: .main) {
                [weak self] time in
                Task { @MainActor in
                    guard let self, self.session == token, self.playing, time.seconds.isFinite else { return }
                    self.position = max(0, min(self.duration, time.seconds - (self.starts.first ?? 0)))
                    if self.position >= self.duration - 0.04 || self.players.first?.currentItem?.status == .failed {
                        self.pause()
                        if let error = self.players.first?.currentItem?.error {
                            self.problem = error.localizedDescription
                        }
                    }
                }
            }
        } catch {
            if !Task.isCancelled && session == token { problem = error.localizedDescription }
        }
    }

    private func updateSound() {
        for (i, player) in players.enumerated() { player.isMuted = i != audible }
    }

    func toggle() {
        guard !players.isEmpty else { return }
        if playing {
            pause()
            return
        }
        if position >= duration - 0.05 { position = 0 }
        let start = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(value: 1, timescale: 8))
        for (i, player) in players.enumerated() {
            player.setRate(1, time: CMTime(seconds: position + starts[i], preferredTimescale: 600), atHostTime: start)
        }
        playing = true
    }

    func seek(_ t: Double) {
        pause()
        position = max(0, min(duration, t))
        for (i, player) in players.enumerated() {
            let when = CMTime(seconds: position + starts[i], preferredTimescale: 600)
            player.seek(to: when, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func pause() {
        for player in players { player.pause() }
        playing = false
    }

    func reset() {
        session = UUID()
        pause()
        if let observer { players.first?.removeTimeObserver(observer) }
        self.observer = nil
        players = []
        starts = []
        problem = nil
        position = 0
        duration = 0
        audible = -1
    }
}

struct MoviePane: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.wantsLayer = true
        view.layer = layer
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}

struct Transport: View {
    @ObservedObject var playback: Playback
    let items: [Media]
    var body: some View {
        HStack(spacing: 10) {
            Button {
                playback.toggle()
            } label: {
                Image(systemName: playback.playing ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.plain).help("Play or pause (Space)").keyboardShortcut(.space, modifiers: [])
            Text(playback.position.clockTime)
            Slider(
                value: .init(get: { playback.position }, set: { value in playback.seek(value) }),
                in: 0...max(0.01, playback.duration)
            ).accessibilityLabel("Playback position")
            Text(playback.duration.clockTime)
            if items.contains(where: { $0.traits.contains(.audio) }) {
                Menu {
                    Picker("Audio", selection: $playback.audible) {
                        Text("Muted").tag(-1)
                        if items.first?.traits.contains(.audio) == true {
                            Text(items.count > 1 ? "Left Video" : "Video Audio").tag(0)
                        }
                        if items.count > 1 && items[1].traits.contains(.audio) { Text("Right Video").tag(1) }
                    }
                } label: {
                    Image(systemName: playback.audible < 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }.menuStyle(.borderlessButton).fixedSize().help("Choose audio to compare")
            }
        }
        .monospacedDigit().frame(maxWidth: 620)
        .disabled(playback.players.isEmpty)
    }
}

struct StillPane: View {
    let item: Media
    @Binding var zoom: Double
    @Binding var offset: CGSize
    var localOnly = false
    var choose: (() -> Void)?
    @State private var dragOrigin: CGSize?
    @State private var pinch: Double?

    var body: some View {
        GeometryReader { proxy in
            MediaImage(item: item, pixels: zoom > 1.1 ? 4096 : 1600, fit: true, localOnly: localOnly)
                .scaleEffect(zoom)
                .offset(x: offset.width * proxy.size.width, y: offset.height * proxy.size.height)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2).onChanged { value in
                        let start = dragOrigin ?? offset
                        dragOrigin = start
                        let limit = (zoom - 1) / 2
                        offset.width = min(
                            limit, max(-limit, start.width + value.translation.width / max(1, proxy.size.width)))
                        offset.height = min(
                            limit, max(-limit, start.height + value.translation.height / max(1, proxy.size.height)))
                    }.onEnded { _ in dragOrigin = nil }
                )
                .simultaneousGesture(
                    MagnifyGesture().onChanged { value in
                        let initial = pinch ?? zoom
                        pinch = initial
                        zoom = min(6, max(1, initial * value.magnification))
                    }.onEnded { _ in pinch = nil }
                )
                .gesture(
                    TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { tap in
                        switch tap {
                        case .first:
                            zoom = zoom > 1 ? 1 : 2.5
                            offset = .zero
                        case .second:
                            choose?()
                        }
                    }
                )
        }
    }
}
