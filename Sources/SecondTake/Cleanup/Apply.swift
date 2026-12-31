import Foundation

struct ChangeReport: Sendable {
    // Only record a write after its transaction or individual file operation
    // succeeds. A later failure must not hide a file that is still present.
    var removedIDs = Set<String>()
    var updatedItems = [String: Media]()
    var sidecars = [String]()
    var failure: String?
    var removed: Int { removedIDs.count }
    var updated: Int { updatedItems.count }
    var changedIDs: Set<String> { removedIDs.union(updatedItems.keys) }
    var hasWrites: Bool { removed > 0 || updated > 0 }

    var summary: String {
        var parts = [String]()
        if removed > 0 { parts.append("\(removed.formatted()) \(removed == 1 ? "item" : "items") removed") }
        if updated > 0 { parts.append("\(updated.formatted()) updated") }
        return parts.joined(separator: ", ")
    }
}

struct Changes {
    var metadata: [String: MetadataChange] = [:]
    var removals: Set<String> = []
    var affected: Set<String> = []

    init(_ plan: ReviewPlan, items: [String: Media]) throws {
        try plan.validate(items)
        removals = plan.removals
        affected = plan.touched
        for entry in plan.entries {
            metadata[entry.keeper] = entry.changes(entry.match.ids.compactMap { items[$0] })
        }
    }
}

/// Both originals and proposed removals must still exist and match the review.
/// Never use a file name or an old cache hit as authority to remove anything.
struct ApplyChanges {
    let sources: Sources
    let items: [String: Media]
    let plan: ReviewPlan
    var allowCloud = false
    var progress: @Sendable (ProgressNote) -> Void = { _ in }
    var trash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    func run() async -> ChangeReport {
        var report = ChangeReport()
        do {
            let changes = try Changes(plan, items: items)
            if sources.demo {
                report.removedIDs = changes.removals
                for (id, edit) in changes.metadata {
                    report.updatedItems[id] = items[id]?.simulating(edit)
                }
                return report
            }
            let resolved = changes.affected.compactMap { items[$0] }
            let files = resolved.filter { $0.file != nil }
            let library = resolved.filter(\.isPhotoLibrary)
            guard library.count + files.count == resolved.count, library.isEmpty || sources.photos else {
                throw AppIssue("The selected sources changed. Scan again.")
            }
            var processed = 0
            func advance() {
                processed += 1
                if processed < 10 || processed % 8 == 0 || processed == resolved.count {
                    progress(.init(label: "Verifying originals", done: processed, total: resolved.count))
                }
            }
            let folderChanges = try FolderChanges(files: files, roots: sources.folders, changes: changes)
            for file in files {
                try Task.checkCancellation()
                try folderChanges.verify(file)
                advance()
            }
            let photos = try await PhotosChanges.prepare(
                library, changes: changes, allowCloud: allowCloud, advance: advance)
            try Task.checkCancellation()
            try Companions.verify(files, changes: changes)
            for file in files { try folderChanges.revalidate(file) }
            try Task.checkCancellation()
            progress(.init(label: "Applying reviewed changes"))
            // A Photos transaction cannot include the filesystem. Save new
            // sidecars first, then commit Photos, then move loose files to Trash.
            for sidecar in folderChanges.sidecars {
                try folderChanges.revalidate(sidecar.target)
                try sidecar.write()
                report.sidecars.append(sidecar.url.path)
                var item = sidecar.target
                item.traits.insert(.companion)
                Sidecar.read(into: &item)
                report.updatedItems[item.id] = item
            }
            if let photos {
                try await photos.commit()
                report.removedIDs = Set(photos.removals.map { "photos:" + $0.localIdentifier })
                for (asset, _) in photos.updates {
                    let id = "photos:" + asset.localIdentifier
                    guard var item = items[id] else { continue }
                    do {
                        item = try PhotosAccess.refreshMetadata(for: item)
                    } catch {
                        // Photos committed, but without a fresh revision this item
                        // cannot safely participate in another cleanup.
                        item.traits.insert(.incomplete)
                        report.failure =
                            "Photos saved the changes, but some details couldn’t be read. Scan again before changing those items."
                    }
                    report.updatedItems[id] = item
                }
                if report.failure != nil { return report }
            }
            for entry in plan.entries {
                for survivor in entry.retained.compactMap({ items[$0] }) {
                    if survivor.file != nil { try folderChanges.revalidate(survivor) }
                    if let id = survivor.assetID { _ = try PhotosAccess.fetch(id) }
                }
                for id in entry.remove.sorted() {
                    guard let item = items[id], let url = item.file else { continue }
                    try folderChanges.revalidate(item)
                    guard !Folder.hasSidecar(url) else {
                        throw AppIssue("A companion appeared beside \(item.name). Scan again.")
                    }
                    try trash(url)
                    report.removedIDs.insert(id)
                }
            }
        } catch {
            report.failure = error.localizedDescription
        }
        return report
    }
}

extension Media {
    fileprivate func simulating(_ edit: MetadataChange) -> Media {
        var item = self
        if var date = edit.date {
            date.source = isPhotoLibrary ? .library : .sidecar
            item.dates.removeAll { $0.source == date.source }
            item.dates.insert(date, at: 0)
            if !isPhotoLibrary { item.traits.insert(.companion) }
        }
        if let favorite = edit.favorite {
            if favorite { item.traits.insert(.favorite) } else { item.traits.remove(.favorite) }
        }
        item.albums += edit.albums
        item.keywords += edit.keywords
        item.caption = edit.caption ?? caption
        item.place = edit.location ?? place
        return item
    }
}

private struct FolderChanges {
    let roots: [URL]
    let sidecars: [Sidecar]

    init(files: [Media], roots: [URL], changes: Changes) throws {
        self.roots = roots.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        var reserved = Set<String>()
        var planned = [Sidecar]()
        for item in files {
            guard let change = changes.metadata[item.id], let url = item.file else { continue }
            let xmp = Sidecar(
                url: url.deletingPathExtension().appendingPathExtension("xmp"), target: item, change: change)
            guard reserved.insert(xmp.url.path.lowercased()).inserted, !Folder.hasSidecar(url) else {
                throw AppIssue("An XMP or companion file for \(item.name) already exists. Nothing was overwritten.")
            }
            planned.append(xmp)
        }
        sidecars = planned
    }

    func revalidate(_ item: Media) throws {
        guard let file = item.file,
            roots.contains(where: { file.path.hasPrefix($0.path == "/" ? "/" : $0.path + "/") }),
            try Folder.snapshot(file).stamp == item.stamp
        else {
            throw AppIssue("\(item.name) changed or moved. Scan again before cleanup.")
        }
    }

    func verify(_ item: Media) throws {
        try revalidate(item)
        guard let file = item.file, let expected = item.digest, try Folder.digest(file) == expected else {
            throw AppIssue("The contents of \(item.name) changed. Scan again.")
        }
    }
}

/// Loose files are never rewritten. Standard XMP readers can import the
/// requested capture date and GPS. Photos edits go through PhotoKit instead.
struct Sidecar {
    let url: URL
    let target: Media
    let change: MetadataChange

    func write() throws {
        var fields = ""
        if let when = change.date {
            let date = ISO8601DateFormatter().string(from: when.value)
            fields += " exif:DateTimeOriginal=\"\(date)\" xmp:CreateDate=\"\(date)\""
        }
        if let place = change.location {
            let latitude = coordinate(place.latitude, negative: "S", positive: "N")
            let longitude = coordinate(place.longitude, negative: "W", positive: "E")
            fields += " exif:GPSLatitude=\"\(latitude)\" exif:GPSLongitude=\"\(longitude)\""
        }
        let packet = """
            <?xpacket begin="﻿" id="W5M0MpCehiHzreSzNTczkc9d"?>
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
              <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
                <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="Second Take"
                  xmlns:exif="http://ns.adobe.com/exif/1.0/"\(fields)/>
              </rdf:RDF>
            </x:xmpmeta>
            <?xpacket end="w"?>
            """
        try Data(packet.utf8).write(to: url, options: .withoutOverwriting)
    }

    private func coordinate(_ n: Double, negative: String, positive: String) -> String {
        let degrees = Int(abs(n))
        return String(
            format: "%d,%.6f", locale: Locale(identifier: "en_US_POSIX"), degrees, (abs(n) - Double(degrees)) * 60)
            + (n < 0 ? negative : positive)
    }
}
