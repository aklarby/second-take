import Foundation

/// The date that will be replaced is independent of the order in which
/// embedded and export dates were discovered.
struct DateComparison {
    let current: DateEvidence?
    let alternatives: [DateEvidence]
    let fileDate: DateEvidence?

    init(item: Media) {
        let recorded = item.recordedEvidence
        current = recorded
        let choices = DateEvidence.choices([item]).filter { candidate in
            guard let recorded else { return true }
            return abs(recorded.value.timeIntervalSince(candidate.value)) >= 0.5
        }
        let capture = choices.filter { $0.source != .filesystem }
        alternatives = capture.isEmpty ? choices : capture
        fileDate = capture.isEmpty ? nil : choices.first { $0.source == .filesystem }
    }
}

extension DateEvidence {
    static func choices(_ members: [Media]) -> [DateEvidence] {
        distinct(members.flatMap(\.dates))
    }

    /// The file creation date is useful for a copy without capture evidence,
    /// even when the other copy has a camera date.
    static func captureChoices(_ members: [Media]) -> [DateEvidence] {
        distinct(
            members.flatMap { item in
                let capture = item.dates.filter { $0.source != .filesystem }
                return capture.isEmpty ? item.dates : capture
            })
    }

    private var day: DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone ?? .current
        return calendar.dateComponents([.year, .month, .day], from: value)
    }

    func confirmsDay(of candidate: DateEvidence) -> Bool {
        source == .manual && candidate.source == .filename && day == candidate.day
    }

    private static func distinct(_ values: [DateEvidence]) -> [DateEvidence] {
        let captureDays = Set(values.filter { $0.source.reliable }.map(\.day))
        let ordered = values.sorted { a, b in
            if a.source.reliable != b.source.reliable { return a.source.reliable }
            if (a.source == .filesystem) != (b.source == .filesystem) { return b.source == .filesystem }
            if a.value == b.value {
                if (a.source == .library) != (b.source == .library) { return a.source == .library }
                return a.source.rawValue < b.source.rawValue
            }
            return a.value < b.value
        }
        var seconds = Set<Double>()
        return ordered.filter { time in
            if time.source == .filename && captureDays.contains(time.day) {
                return false
            }
            return seconds.insert(time.value.timeIntervalSince1970.rounded(.down)).inserted
        }
    }

    var sourceTitle: String {
        switch source {
        case .library: "Photos"
        case .filename: "Filename"
        case .camera: "Camera Metadata"
        case .movie: "Video Metadata"
        case .manual: "Custom Date"
        case .message: "Chat Sent Time"
        default: source.label
        }
    }

    var dayText: String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = timeZone ?? .current
        return value.formatted(style)
    }

    var timeText: String? {
        guard source != .filename else { return nil }
        let zone = timeZone ?? .current
        var style = Date.FormatStyle(date: .omitted, time: .standard)
        style.timeZone = zone
        return value.formatted(style) + " " + (zone.abbreviation(for: value) ?? zone.identifier)
    }

    /// A filename contains a calendar day. The noon used to parse that day is
    /// never treated as an observed capture time. The editor confirms the time.
    func suggestedTime(from current: DateEvidence?, local: TimeZone = .current) -> DateEvidence {
        guard source == .filename else { return self }
        let zone = current?.timeZone ?? local
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = local
        var components = calendar.dateComponents([.year, .month, .day], from: value)
        calendar.timeZone = zone
        if let current, current.source != .filename {
            let clock = calendar.dateComponents([.hour, .minute, .second], from: current.value)
            components.hour = clock.hour
            components.minute = clock.minute
            components.second = clock.second
        } else {
            components.hour = 12
        }
        return DateEvidence(value: calendar.date(from: components) ?? value, source: .manual, zone: zone.identifier)
    }
}
