import Foundation
import SQLite3

enum LocalStorage {
    static var support: URL {
        URL.applicationSupportDirectory.appending(path: "Second Take", directoryHint: .isDirectory)
    }
    static var cache: URL {
        URL.cachesDirectory.appending(path: "com.aklarby.SecondTake", directoryHint: .isDirectory)
    }
    static func create(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
    }
}

/// Only derived features belong in the cache. Current dates, permissions, album
/// membership, favorites and export matches come from a fresh inventory.
private struct CachedAnalysis: Codable {
    let name: String?
    let width: Int
    let height: Int
    let bytes: Int64
    let duration: Double
    let frameRate: Double
    let digest: String
    let traits: Set<Trait>
    let embedded: [DateEvidence]
    let location: Place?
    let analysis: Analysis

    init?(item: Media) {
        guard let digest = item.digest, !item.traits.contains(.incomplete) else { return nil }
        name = item.isPhotoLibrary ? item.name : nil
        width = item.width
        height = item.height
        bytes = item.bytes
        duration = item.duration
        frameRate = item.frameRate
        self.digest = digest
        traits = item.traits.intersection([.animated, .raw, .audio])
        embedded = item.dates.filter { $0.source == .movie || $0.source == .camera }
        location = item.isPhotoLibrary ? nil : item.place
        analysis = item.analysis
    }

    func apply(_ base: Media) -> Media {
        var item = base
        item.name = name ?? base.name
        item.width = width
        item.height = height
        item.bytes = bytes
        item.duration = duration
        item.frameRate = frameRate
        item.digest = digest
        item.traits.formUnion(traits)
        if item.isPhotoLibrary {
            item.dates.append(contentsOf: embedded)
            if let date = ExportDates.filenameDate(item.name) { item.dates.append(date) }
        } else {
            item.dates.insert(contentsOf: embedded, at: 0)
            item.place = location
        }
        item.analysis = analysis
        return item
    }
}

/// Owned by the serial result collector. WAL keeps completed work resumable
/// even when a scan is cancelled or the app quits mid-library.
final class AnalysisCache {
    private var db: OpaquePointer?
    private var read: OpaquePointer?
    private var insert: OpaquePointer?
    private let version = "8-local-detail"
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let encoder = PropertyListEncoder()
    private let decoder = PropertyListDecoder()

    init(directory: URL = LocalStorage.cache) throws {
        try LocalStorage.create(directory)
        let path = directory.appendingPathComponent("Analysis.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw AppIssue("Couldn’t open the local scan cache.") }
        sqlite3_busy_timeout(db, 3_000)
        encoder.outputFormat = .binary
        let schema = """
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS analysis (
                asset TEXT PRIMARY KEY NOT NULL, stamp TEXT NOT NULL, result BLOB NOT NULL, written INTEGER NOT NULL
            ) WITHOUT ROWID;
            DELETE FROM analysis WHERE written < unixepoch() - 15552000;
            """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK,
            sqlite3_prepare_v2(db, "SELECT result FROM analysis WHERE asset=?1 AND stamp=?2", -1, &read, nil)
                == SQLITE_OK,
            sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO analysis VALUES(?1,?2,?3,unixepoch())", -1, &insert, nil)
                == SQLITE_OK
        else { throw AppIssue("Couldn’t prepare the local scan cache.") }
    }

    deinit {
        sqlite3_finalize(read)
        sqlite3_finalize(insert)
        sqlite3_close(db)
    }

    private func bind(_ item: Media, to statement: OpaquePointer?) {
        sqlite3_bind_text(statement, 1, fingerprint(item.id), -1, transient)
        sqlite3_bind_text(statement, 2, version + item.stamp, -1, transient)
    }

    func lookup(_ base: Media) -> Media? {
        defer {
            sqlite3_reset(read)
            sqlite3_clear_bindings(read)
        }
        bind(base, to: read)
        guard sqlite3_step(read) == SQLITE_ROW, let bytes = sqlite3_column_blob(read, 0) else { return nil }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(read, 0)))
        // An unreadable or obsolete cache record is a miss. The original is authoritative.
        return (try? decoder.decode(CachedAnalysis.self, from: data))?.apply(base)
    }

    func store(_ item: Media) throws {
        guard let value = CachedAnalysis(item: item) else { return }
        let data = try encoder.encode(value)
        defer {
            sqlite3_reset(insert)
            sqlite3_clear_bindings(insert)
        }
        bind(item, to: insert)
        let status = data.withUnsafeBytes { ptr in
            sqlite3_bind_blob(insert, 3, ptr.baseAddress, Int32(ptr.count), transient)
        }
        guard status == SQLITE_OK, sqlite3_step(insert) == SQLITE_DONE else {
            throw AppIssue("Couldn’t save scan progress. Check free disk space.")
        }
    }

    static func clear(directory: URL = LocalStorage.cache) throws {
        for suffix in ["", "-shm", "-wal"] {
            let file = directory.appendingPathComponent("Analysis.sqlite" + suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}
