import AppKit
import SwiftUI

@main
struct SlateBridgeApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model, activity: model.activity)
        } label: {
            Image(systemName: model.syncing ? "arrow.triangle.2.circlepath" : "calendar.badge.clock")
                .task { model.start() }
        }
        .menuBarExtraStyle(.menu)

        Window("Slate Bridge Activity", id: "activity") {
            ActivityView(model: model, activity: model.activity)
        }
        .defaultSize(width: 560, height: 520)

        Settings {
            SettingsView(model: model)
        }
    }
}

struct MenuView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var activity: ActivityLog
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.statusLine)
        Button("Sync Now") { model.syncNow(.manual) }
            .keyboardShortcut("s")
            .disabled(model.syncing)

        let recent = activity.recentChanges(5)
        if !recent.isEmpty {
            Divider()
            Text("Recent Changes")
            ForEach(Array(recent.enumerated()), id: \.offset) { _, item in
                Text("\(item.date.formatted(date: .omitted, time: .shortened))  \(item.change.kind.rawValue.capitalized)  \(item.change.name)")
            }
        }
        Button("Show Activity…") {
            openWindow(id: "activity")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("a")

        if !model.problems.isEmpty {
            Divider()
            Text(model.problems.count == 1 ? "1 problem" : "\(model.problems.count) problems")
            ForEach(Array(model.problems.prefix(6).enumerated()), id: \.offset) { _, p in
                Text(p.count > 90 ? String(p.prefix(89)) + "…" : p)
            }
            if model.problems.count > 6 { Text("…and \(model.problems.count - 6) more in the log") }
            Button("Open Sync Log") {
                NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Logs/slate-bridge-mac/last-sync.log"))
            }
        }
        ForEach(model.unconfirmed, id: \.self) { key in
            Button("Confirm Deletions for \(model.accountName(key))…") { model.confirmDeletions(key) }
        }
        Divider()
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")
        Button("Quit Slate Bridge") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Every recent sync: when, what set it off, and what it changed. For
/// following an edit made elsewhere to the moment it reached the vault.
struct ActivityView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var activity: ActivityLog
    @State private var showQuiet = false

    var shown: [ActivityEntry] {
        showQuiet ? activity.entries
            : activity.entries.filter { !$0.changes.isEmpty || !$0.problems.isEmpty || $0.failure != nil }
    }

    var body: some View {
        Group {
            if shown.isEmpty {
                ContentUnavailableView(
                    activity.entries.isEmpty ? "No syncs yet" : "Nothing has changed lately",
                    systemImage: "clock",
                    description: Text(activity.entries.isEmpty
                        ? "Each sync will appear here with what it changed."
                        : "\(activity.entries.count) syncs found everything up to date. Turn on “Show quiet syncs” to see them."))
            } else {
                List {
                    ForEach(shown) { entry in
                        Section {
                            ForEach(entry.changes, id: \.self) { change in
                                ChangeRow(change: change, vault: model.settings.vaultPath)
                            }
                            ForEach(Array(entry.problems.enumerated()), id: \.offset) { _, p in
                                Label(p, systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                                    .font(.callout)
                            }
                        } header: {
                            EntryHeader(entry: entry)
                        }
                    }
                }
            }
        }
        .toolbar {
            Toggle("Show quiet syncs", isOn: $showQuiet)
            Button("Sync Now") { model.syncNow(.manual) }.disabled(model.syncing)
            Button("Clear") { activity.clear() }.disabled(activity.entries.isEmpty)
        }
        .frame(minWidth: 440, minHeight: 320)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }
}

struct EntryHeader: View {
    let entry: ActivityEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                Text(entry.triggers.map(\.label).joined(separator: ", "))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.date, format: .relative(presentation: .named))
                    .foregroundStyle(.secondary)
            }
            Text(entry.summary).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ChangeRow: View {
    let change: ActivityEntry.Change
    let vault: String?

    var icon: (String, Color) {
        switch change.kind {
        case .created: ("plus.circle.fill", .green)
        case .updated: ("pencil.circle.fill", .blue)
        case .moved: ("arrow.right.circle.fill", .purple)
        case .deleted: ("minus.circle.fill", .red)
        }
    }

    var body: some View {
        HStack {
            Image(systemName: icon.0).foregroundStyle(icon.1)
            Image(systemName: change.isContact ? "person.crop.circle" : "calendar")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(change.name)
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if change.kind != .deleted, vault != nil {
                Button {
                    reveal()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if change.kind != .deleted { open() } }
    }

    var caption: String {
        let folder = (change.path as NSString).deletingLastPathComponent
        switch change.kind {
        case .created: return "Created in \(folder)"
        case .updated: return "Updated in \(folder)"
        case .moved: return "Moved from \(change.detail ?? "elsewhere")"
        case .deleted: return "Deleted from \(folder): \(change.detail ?? "")"
        }
    }

    var url: URL? { vault.map { URL(fileURLWithPath: $0).appendingPathComponent(change.path) } }

    func reveal() { if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    func open() { if let url { NSWorkspace.shared.open(url) } }
}
