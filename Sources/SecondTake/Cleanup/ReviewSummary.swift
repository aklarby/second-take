import Foundation

struct ReviewSummary {
    private var toTrash = 0
    private var toRecentlyDeleted = 0
    private var sidecars = 0
    private var edits = 0
    private var bytes: Int64 = 0

    init(_ plan: ReviewPlan = ReviewPlan(), items: [String: Media] = [:]) {
        for entry in plan.entries {
            for id in entry.remove {
                guard let item = items[id] else { continue }
                if item.isPhotoLibrary { toRecentlyDeleted += 1 } else { toTrash += 1 }
                bytes += item.bytes
            }
            if let keeper = items[entry.keeper], entry.changes(entry.match.ids.compactMap { items[$0] }) != nil {
                if keeper.isPhotoLibrary { edits += 1 } else { sidecars += 1 }
            }
        }
    }

    var removed: Int { toTrash + toRecentlyDeleted }
    var headline: String {
        if removed == 0 { return "Update Details Only" }
        let count = removed == 1 ? "1 item" : "\(removed.formatted()) items"
        return "\(count) to remove (\(bytes.storage))"
    }

    var detail: String {
        if removed == 0 { return "All originals will be kept." }
        if toTrash == 0 { return "Recover removed items in Recently Deleted in Photos." }
        if toRecentlyDeleted == 0 { return "Recover removed files from the Finder Trash." }
        return "Recover items from Trash or Recently Deleted in Photos."
    }

    var confirmation: String {
        var lines = [String]()
        if toRecentlyDeleted > 0 {
            let count = toRecentlyDeleted == 1 ? "1 item" : "\(toRecentlyDeleted.formatted()) items"
            lines.append("Move \(count) to Recently Deleted in Photos.")
        }
        if toTrash > 0 {
            let count = toTrash == 1 ? "1 file" : "\(toTrash.formatted()) files"
            lines.append("Move \(count) to the Finder Trash.")
        }
        if edits > 0 {
            let count = edits == 1 ? "1 item" : "\(edits.formatted()) items"
            lines.append("Update details for \(count) in Photos.")
        }
        if sidecars > 0 {
            let count = sidecars == 1 ? "1 new XMP file" : "\(sidecars.formatted()) new XMP files"
            lines.append("Save details in \(count) beside the originals.")
        }
        if edits + toRecentlyDeleted > 0 {
            lines.append("If you use iCloud Photos, these changes sync to your other devices.")
        }
        if (toTrash + sidecars > 0) && (edits + toRecentlyDeleted > 0) {
            lines.append("Photos and Finder apply changes separately. If one fails, the other can still change.")
        }
        return lines.joined(separator: "\n\n")
    }
}
