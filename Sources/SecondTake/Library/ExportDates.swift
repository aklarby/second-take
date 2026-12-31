import Foundation

/// Only extract timing and optional location. Never retain conversations,
/// participants, caption text, download URLs or other account data.
struct ExportDates {
    struct Entry: Hashable {
        let date: DateEvidence
        let place: Place?
    }
    private var byID: [String: Set<Entry>] = [:]
    private var byDay: [String: [Entry]] = [:]
    private static let uuid = try! NSRegularExpression(
        pattern: #"[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}"#)
    private static let day = try! NSRegularExpression(pattern: #"^\d{4}[-_]\d{2}[-_]\d{2}"#)

    static func recognizes(_ url: URL) -> Bool {
        ["memories_history.json", "chat_history.json", "snap_history.json"].contains(url.lastPathComponent.lowercased())
    }

    static func datePrefix(_ name: String) -> String? {
        let range = NSRange(name.startIndex..., in: name)
        guard day.firstMatch(in: name, range: range) != nil else { return nil }
        return name.prefix(10).replacingOccurrences(of: "_", with: "-")
    }

    static func filenameDate(_ name: String) -> DateEvidence? {
        guard let day = datePrefix(name) else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let calendar = Calendar(identifier: .gregorian)
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]),
            let date = calendar.date(
                from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)),
            calendar.component(.day, from: date) == parts[2]
        else { return nil }
        return DateEvidence(value: date, source: .filename)
    }

    private static func identifiers(_ name: String) -> Set<String> {
        let ns = name as NSString
        let ids = uuid.matches(in: name, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range).lowercased() }
        var result = Set(ids)
        if let start = name.range(of: "b~")?.lowerBound ?? name.range(of: "media~")?.lowerBound {
            let token = String(name[start...]).split(separator: ".").first.map(String.init) ?? ""
            let clean = token.replacingOccurrences(of: #"__\d+$"#, with: "", options: .regularExpression)
            if clean.count > 8 {
                result.insert(clean)
                if let body = clean.split(separator: "~").last { result.insert(String(body)) }
            }
        }
        return result
    }

    mutating func read(_ url: URL) throws {
        let memory = url.lastPathComponent.lowercased() == "memories_history.json"
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url, options: .mappedIfSafe))
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let iso = ISO8601DateFormatter()
        var stack = [root]
        while let next = stack.popLast() {
            try Task.checkCancellation()
            if let records = next as? [Any] {
                stack.append(contentsOf: records)
                continue
            }
            guard let row = next as? [String: Any] else { continue }
            let fields = Dictionary(
                row.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
            guard let raw = (fields["date"] ?? fields["created"]) as? String,
                let date = parser.date(from: raw.replacingOccurrences(of: " UTC", with: "")) ?? iso.date(from: raw)
            else {
                stack.append(contentsOf: row.values.filter { $0 is [Any] || $0 is [String: Any] })
                continue
            }
            var ids = Set<String>()
            if memory {
                for value in fields.values.compactMap({ $0 as? String }) { ids.formUnion(Self.identifiers(value)) }
            }
            for key in ["media ids", "media id", "media_id", "memory id"] {
                if let field = fields[key] {
                    let strings = (field as? [String]) ?? [(field as? String) ?? ""]
                    for token in strings.flatMap({ $0.components(separatedBy: CharacterSet(charactersIn: "|, \n")) })
                    where token.count >= 6 {
                        ids.insert(token)
                        ids.formUnion(Self.identifiers(token))
                    }
                }
            }
            let point = (fields["location"] as? String).flatMap(Self.location)
            let record = Entry(date: .init(value: date, source: memory ? .memory : .message), place: point)
            for id in ids { byID[id, default: []].insert(record) }
            if memory, ids.isEmpty, let day = Self.datePrefix(raw), let kind = fields["media type"] as? String {
                let type = kind.lowercased()
                guard ["image", "photo", "video"].contains(type) else { continue }
                byDay[day + (type == "video" ? "video" : "photo"), default: []].append(record)
            }
        }
    }

    private static func location(_ value: String) -> Place? {
        let numbers = value.split(whereSeparator: { !($0.isNumber || $0 == "-" || $0 == ".") })
            .compactMap { Double($0) }
        guard numbers.count == 2 else { return nil }
        let place = Place(latitude: numbers[0], longitude: numbers[1])
        return place.valid && numbers != [0, 0] ? place : nil
    }

    /// Some exports have no ID. Infer a timestamp only for a one-to-one
    /// day/type match. Repeated days must not be assigned by directory order.
    func apply(to items: inout [Media]) {
        guard !byID.isEmpty || !byDay.isEmpty else { return }
        var dayCandidates = [String: [Int]]()
        for i in items.indices {
            let name = items[i].name
            let ids = Self.identifiers(name)
            var records = Set<Entry>()
            for key in ids { if let values = byID[key] { records.formUnion(values) } }
            if !records.isEmpty {
                // A sent time and an original capture can both be correct.
                // Never let chat timing replace the camera's capture time.
                for source in [DateSource.memory, .message] {
                    let matching = records.filter { $0.date.source == source }
                    if matching.count == 1, let one = matching.first {
                        apply(one, to: &items[i])
                    } else if matching.count > 1 {
                        items[i].traits.insert(.ambiguousDate)
                    }
                }
            } else if let day = Self.datePrefix(name), name.lowercased().contains("-main") {
                dayCandidates[day + items[i].kind.rawValue, default: []].append(i)
            }
        }
        for (key, indices) in dayCandidates {
            guard let records = byDay[key] else { continue }
            if indices.count == 1, records.count == 1, let row = records.first {
                let hint = Entry(date: .init(value: row.date.value, source: .inferred), place: nil)
                apply(hint, to: &items[indices[0]])
            } else {
                for i in indices { items[i].traits.insert(.ambiguousDate) }
            }
        }
    }

    private func apply(_ entry: Entry, to item: inout Media) {
        if !item.dates.contains(entry.date) {
            if item.isPhotoLibrary || entry.date.source != .memory {
                item.dates.append(entry.date)
            } else {
                item.dates.insert(entry.date, at: 0)
            }
        }
        if item.place == nil, !item.isPhotoLibrary, entry.date.source == .memory { item.place = entry.place }
    }
}
