import BridgeWriter
import Foundation

/// Why a sync ran: what the Activity window says each run was for, so an
/// edit made on a phone can be followed to the moment the Mac heard of it.
enum Trigger: String, Codable, CaseIterable {
    case launch, timer, calendars, contacts, wake, manual, settings, confirmed

    var label: String {
        switch self {
        case .launch: "Opened"
        case .timer: "Every 15 minutes"
        case .calendars: "Calendars changed"
        case .contacts: "Contacts changed"
        case .wake: "Mac woke"
        case .manual: "Sync Now"
        case .settings: "Settings changed"
        case .confirmed: "Deletions confirmed"
        }
    }
}

/// One sync, as the Activity window shows it.
struct ActivityEntry: Codable, Identifiable, Equatable {
    struct Change: Codable, Hashable {
        enum Kind: String, Codable { case created, updated, moved, deleted }
        var kind: Kind
        /// Vault-relative, where the file is now (or was, for a deletion).
        var path: String
        /// Where it came from, for a move; why, for a deletion.
        var detail: String?

        /// The note's name: its filename without `.md`.
        var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
        var isContact: Bool { !path.hasPrefix(".backstage/") && !path.hasPrefix("backstage/") }
    }

    var id = UUID()
    var date: Date
    var triggers: [Trigger]
    var changes: [Change] = []
    var problems: [String] = []
    var failure: String?

    init(date: Date, triggers: [Trigger], result: Result<SyncReport, Error>) {
        self.date = date
        self.triggers = triggers
        switch result {
        case .success(let r):
            changes = r.changes.map {
                switch $0 {
                case .created(let p): Change(kind: .created, path: p)
                case .updated(let p): Change(kind: .updated, path: p)
                case .moved(let from, let to): Change(kind: .moved, path: to, detail: from)
                case .deleted(let p, let why): Change(kind: .deleted, path: p, detail: why)
                }
            }
            problems = r.problems
        case .failure(let e):
            failure = String(describing: e)
        }
    }

    var summary: String {
        if let failure { return "Failed: \(failure)" }
        if changes.isEmpty { return problems.isEmpty ? "No changes" : "No changes · \(problems.count) problems" }
        var parts: [String] = []
        for kind in [Change.Kind.created, .updated, .moved, .deleted] {
            let n = changes.filter { $0.kind == kind }.count
            if n > 0 { parts.append("\(n) \(kind.rawValue)") }
        }
        return parts.joined(separator: " · ")
    }
}

/// The last few hundred syncs, kept on this Mac only
/// (`~/Library/Application Support/slate-bridge-mac/activity.json`).
@MainActor
final class ActivityLog: ObservableObject {
    @Published private(set) var entries: [ActivityEntry] = []
    static let keep = 300

    private let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/slate-bridge-mac/activity.json")

    init() {
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder.iso.decode([ActivityEntry].self, from: data) {
            entries = saved
        }
    }

    func record(_ entry: ActivityEntry) {
        entries.insert(entry, at: 0)
        if entries.count > Self.keep { entries.removeLast(entries.count - Self.keep) }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    /// The most recent changes across syncs, newest first.
    func recentChanges(_ n: Int) -> [(date: Date, change: ActivityEntry.Change)] {
        Array(entries.lazy.flatMap { e in e.changes.map { (e.date, $0) } }.prefix(n))
    }

    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.iso.encode(entries) { try? data.write(to: url, options: .atomic) }
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
