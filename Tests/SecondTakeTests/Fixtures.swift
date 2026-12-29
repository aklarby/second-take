import Foundation
import XCTest

@testable import SecondTake

/// All tests use generated media and synthetic identifiers. Tests must never
/// request Photos access or call the system's Trash implementation.
enum Fixture {
    static let date = Date(timeIntervalSince1970: 1_620_000_000)

    static func media(
        _ name: String, at seconds: Double = 0, hash: String? = nil,
        traits: Set<Trait> = [], library: Bool = false
    ) -> Media {
        let id = (library ? "photos:" : "file:/fixture/") + name
        var item = Media(id: id, stamp: "original", name: name, kind: .photo)
        item.bytes = 4096
        item.width = 1200
        item.height = 900
        item.digest = hash ?? fingerprint(name)
        item.traits = traits
        item.dates = [.init(value: date.addingTimeInterval(seconds), source: library ? .library : .camera)]
        item.analysis = Analysis(frames: [frame(0)])
        return item
    }

    static func frame(_ index: Int, color: UInt8 = 128) -> Frame {
        let pattern = UInt64(truncatingIfNeeded: index + 1) &* 0x9e37_79b9_7f4a_7c15
        return Frame(
            time: Double(index) + 0.5, edges: pattern, light: pattern ^ 0x1F1F_1F1F,
            rgb: Data(repeating: color, count: 192), contrast: 0.21, brightness: 0.6, detail: 0.11)
    }

    static func movie(_ name: String, _ frames: Range<Int>) -> Media {
        var item = media(name)
        item.kind = .video
        item.duration = Double(frames.count)
        item.analysis.frames = frames.enumerated().map { offset, index in
            var frame = frame(index)
            frame.time = Double(offset) + 0.5
            return frame
        }
        return item
    }

    static func decision(
        _ members: [Media], _ kind: CollectionKind = .duplicates,
        settings: Settings = Settings()
    ) -> Decision {
        Decision(Match(kind, members, "Fixture"), members: members, settings: settings)
    }

    static func items(_ members: [Media]) -> [String: Media] {
        Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })
    }

    static func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("SecondTake-Test-" + UUID().uuidString, isDirectory: true)
        try LocalStorage.create(root)
        return root
    }
}
