import AppKit
import Darwin
import Foundation
import MacChargePilotCore

/// UNIX domain socket IPC client communicating with `MacChargePilotHelper`.
final class HelperClient: @unchecked Sendable {
    static let shared = HelperClient()

    private let socketPath: String
    private let queue = DispatchQueue(label: "com.ygercan.macchargepilot.helperclient", qos: .userInitiated)

    init(socketPath: String = HelperCommand.socketPath) {
        self.socketPath = socketPath
    }

    func sendSync(_ command: HelperCommand) -> String? {
        guard FileManager.default.fileExists(atPath: socketPath) else {
            return nil
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = socketPath.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count <= maxLen else { return nil }

        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            for idx in 0..<bytes.count {
                ptr.advanced(by: idx).pointee = bytes[idx]
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, addrLen)
            }
        }
        guard connectRes == 0 else { return nil }

        let line = command.wireLine + "\n"
        guard let payload = line.data(using: .utf8) else { return nil }
        let written = payload.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return write(fd, base, raw.count)
        }
        guard written > 0 else { return nil }

        var buffer = [CChar](repeating: 0, count: 512)
        let readCount = read(fd, &buffer, buffer.count - 1)
        guard readCount > 0 else { return nil }

        return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func send(_ command: HelperCommand) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.sendSync(command))
            }
        }
    }

    func ping() async -> Bool {
        await send(.ping) == "PONG"
    }

    func fetchCapabilities() async -> HelperHardwareCapabilities {
        guard let response = await send(.capabilities),
              let parsed = HelperCapabilitiesParser.parse(response)
        else {
            return .disconnected
        }
        return parsed
    }

    func fetchStatus() async -> HelperStatusResponse? {
        guard let response = await send(.status) else { return nil }
        return HelperStatusParser.parse(response)
    }

    @discardableResult
    func stopCharging() async -> Bool {
        await send(.stopCharge) == "OK"
    }

    @discardableResult
    func startCharging() async -> Bool {
        await send(.startCharge) == "OK"
    }

    @discardableResult
    func startDischarge(safetyFloor: Int) async -> Bool {
        await send(.dischargeStart(safetyFloor: safetyFloor)) == "OK"
    }

    @discardableResult
    func stopDischarge() async -> Bool {
        await send(.dischargeStop) == "OK"
    }

    func stopDischargeSync() {
        _ = sendSync(.dischargeStop)
    }

    @discardableResult
    func sendHeartbeat() async -> Bool {
        await send(.heartbeat) == "OK"
    }

    @discardableResult
    func setLED(_ mode: MagSafeLEDMode) async -> Bool {
        await send(.setLED(mode)) == "OK"
    }

    @discardableResult
    func setLowPowerMode(_ enabled: Bool) async -> Bool {
        await send(.setLowPower(enabled)) == "OK"
    }

    @discardableResult
    func setAutoLowPowerProfile(_ enabled: Bool) async -> Bool {
        await send(.setAutoLowPower(enabled)) == "OK"
    }

    @discardableResult
    func resetSMC() async -> Bool {
        await send(.reset) == "OK"
    }

    func installHelperWithAdminAuth() async -> (Bool, String) {
        await runBundledAdminScript(resourceName: "install-helper")
    }

    func uninstallHelperWithAdminAuth() async -> (Bool, String) {
        await runBundledAdminScript(resourceName: "uninstall-helper")
    }

    private func runBundledAdminScript(resourceName: String) async -> (Bool, String) {
        guard let scriptURL = Bundle.main.url(forResource: resourceName, withExtension: "sh") else {
            return (false, "Bundled script \(resourceName).sh was not found inside the app bundle.")
        }

        let escapedPath = scriptURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let shellCommand = "/bin/bash '\(escapedPath)'"
        let appleScriptEscaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(appleScriptEscaped)\" with administrator privileges"

        return await withCheckedContinuation { continuation in
            queue.async {
                var errorDict: NSDictionary?
                let script = NSAppleScript(source: source)
                let result = script?.executeAndReturnError(&errorDict)
                if let errorDict {
                    let message = (errorDict[NSAppleScript.errorMessage] as? String)
                        ?? "Administrator authorization was cancelled or failed."
                    continuation.resume(returning: (false, message))
                } else {
                    let output = result?.stringValue ?? "Completed successfully."
                    continuation.resume(returning: (true, output))
                }
            }
        }
    }
}
