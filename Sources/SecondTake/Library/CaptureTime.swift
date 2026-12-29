import Foundation
import ImageIO

enum CaptureTime {
    /// PhotoKit already streams the original for hashing. Inspect the first
    /// part of that stream so a second full-resolution decode isn't needed.
    static func fromHeader(_ header: Data, complete: Bool) -> DateEvidence? {
        guard !header.isEmpty else { return nil }
        let source = CGImageSourceCreateIncremental(nil)
        CGImageSourceUpdateData(source, header as CFData, complete)
        guard CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        return fromProperties(properties)
    }

    static func fromProperties(_ properties: [CFString: Any]) -> DateEvidence? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let zone = (exif[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(timeZone)
        formatter.timeZone = zone ?? .current
        guard let value = formatter.date(from: raw) else { return nil }
        return DateEvidence(value: value, source: .camera, zone: zone?.identifier)
    }

    private static func timeZone(_ value: String) -> TimeZone? {
        let parts = value.dropFirst().split(separator: ":")
        guard value.first == "+" || value.first == "-", parts.count == 2,
            let h = Int(parts[0]), let m = Int(parts[1]), (0...14).contains(h), (0...59).contains(m)
        else { return nil }
        return TimeZone(secondsFromGMT: (value.first == "-" ? -1 : 1) * (3600 * h + 60 * m))
    }
}
