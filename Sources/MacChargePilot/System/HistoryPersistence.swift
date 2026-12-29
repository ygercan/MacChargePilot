import Foundation
import MacChargePilotCore

/// Atomic local JSON persistence under `~/Library/Application Support/MacChargePilot/history.json`.
enum HistoryPersistence {
    static var historyFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("MacChargePilot", isDirectory: true)
            .appendingPathComponent("history.json")
    }

    static func load() -> BatteryHistorySnapshot {
        let url = historyFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let snapshot = try? BatteryHistorySnapshot.decode(from: data)
        else {
            return BatteryHistorySnapshot()
        }
        return snapshot
    }

    static func save(_ snapshot: BatteryHistorySnapshot) {
        let url = historyFileURL
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try snapshot.exportJSON()
            try data.write(to: url, options: .atomic)
        } catch {
            // Keep telemetry running silently if disk is temporarily read-only.
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: historyFileURL)
    }
}
