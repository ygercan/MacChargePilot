import AppKit
import Darwin
import Foundation

/// Lightweight snapshot of a running app's recent CPU energy impact.
struct AppEnergyConsumer: Identifiable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let bundleID: String?
    let cpuPercent: Double
    let icon: NSImage?
    let canQuit: Bool
}

/// On-demand energy inspector using `proc_pid_rusage` deltas. Zero background work when UI is closed.
@MainActor
final class EnergyInspectorService {
    private struct Sample {
        let cpuNanoseconds: UInt64
        let timestamp: TimeInterval
    }

    private var previousSamples: [pid_t: Sample] = [:]
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(info.numer)
        self.timebaseDenom = UInt64(max(1, info.denom))
    }

    func reset() {
        previousSamples.removeAll()
    }

    func sampleTopConsumers(includeBackground: Bool, limit: Int = 6) -> [AppEnergyConsumer] {
        let now = ProcessInfo.processInfo.systemUptime
        let myPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier > 0, app.processIdentifier != myPID, !app.isTerminated else {
                return false
            }
            if includeBackground {
                return app.activationPolicy != .prohibited || app.localizedName != nil
            }
            return app.activationPolicy == .regular
        }

        var nextSamples: [pid_t: Sample] = [:]
        var consumers: [AppEnergyConsumer] = []

        for app in apps {
            let pid = app.processIdentifier
            guard let cpuNS = readCPUNanoseconds(pid: pid) else { continue }
            nextSamples[pid] = Sample(cpuNanoseconds: cpuNS, timestamp: now)

            guard let prev = previousSamples[pid] else { continue }
            let elapsedSeconds = now - prev.timestamp
            guard elapsedSeconds >= 0.2, cpuNS >= prev.cpuNanoseconds else { continue }

            let deltaNS = Double(cpuNS - prev.cpuNanoseconds)
            let cpuPercent = (deltaNS / (elapsedSeconds * 1_000_000_000.0)) * 100.0
            guard cpuPercent >= 0.5 else { continue }

            consumers.append(AppEnergyConsumer(
                pid: pid,
                name: app.localizedName ?? app.bundleIdentifier ?? "PID \(pid)",
                bundleID: app.bundleIdentifier,
                cpuPercent: cpuPercent,
                icon: app.icon,
                canQuit: app.activationPolicy == .regular
            ))
        }

        previousSamples = nextSamples
        return consumers
            .sorted { $0.cpuPercent > $1.cpuPercent }
            .prefix(limit)
            .map { $0 }
    }

    func quitApplication(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.terminate()
    }

    private func readCPUNanoseconds(pid: pid_t) -> UInt64? {
        var usage = rusage_info_v4()
        let result: Int32 = withUnsafeMutablePointer(to: &usage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rawPtr in
                proc_pid_rusage(pid, Int32(RUSAGE_INFO_V4), rawPtr)
            }
        }
        guard result == 0 else { return nil }
        let totalTicks = usage.ri_user_time &+ usage.ri_system_time
        return (totalTicks &* timebaseNumer) / timebaseDenom
    }
}
