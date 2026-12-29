import Darwin
import Foundation
import MacChargePilotCore

/// Privileged UNIX socket server with peer-UID verification and an independent CHIE fail-safe watchdog.
final class DaemonServer {
    private let smc: AppleSMCController
    private let socketPath: String
    private let stateQueue = DispatchQueue(label: "com.ygercan.macchargepilot.daemon.state")

    private var serverFD: Int32 = -1
    private var watchdogTimer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []

    // Guarded strictly by `stateQueue`.
    private var isAdapterCut = false
    private var lastHeartbeat = Date()
    private var safetyFloorPercent = 15

    private let heartbeatTimeoutSeconds: TimeInterval = 30.0
    private let watchdogIntervalSeconds: Int = 5

    init(smc: AppleSMCController, socketPath: String = HelperCommand.socketPath) {
        self.smc = smc
        self.socketPath = socketPath
    }

    func run() -> Never {
        unlink(socketPath)
        signal(SIGPIPE, SIG_IGN)
        installSignalHandlers()

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            perror("[-] Failed to create UNIX domain socket")
            exit(1)
        }
        serverFD = fd

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8CString
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxPathLen else {
            fputs("[-] Socket path exceeds max length (\(maxPathLen))\n", stderr)
            close(fd)
            exit(1)
        }

        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            for idx in 0..<pathBytes.count {
                ptr.advanced(by: idx).pointee = pathBytes[idx]
            }
        }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, addrLen)
            }
        }
        guard bindResult == 0 else {
            perror("[-] Failed to bind socket at \(socketPath)")
            close(fd)
            exit(1)
        }

        // Socket is reachable by the active console user session; access is enforced via `getpeereid`.
        chmod(socketPath, S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP | S_IROTH | S_IWOTH)

        guard listen(fd, 16) == 0 else {
            perror("[-] Failed to listen on socket")
            close(fd)
            exit(1)
        }

        startWatchdog()
        log("MacChargePilotHelper daemon started on \(socketPath) (pid=\(getpid()))")

        while true {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(fd, sa, &clientLen)
                }
            }
            guard clientFD >= 0 else { continue }

            handleClientConnection(clientFD)
            close(clientFD)
        }
    }

    private func handleClientConnection(_ clientFD: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard isAuthorizedPeer(fd: clientFD) else {
            writeLine("ERR UNAUTHORIZED_PEER", to: clientFD)
            return
        }

        var buffer = [CChar](repeating: 0, count: 1024)
        let bytesRead = read(clientFD, &buffer, buffer.count - 1)
        guard bytesRead > 0 else { return }

        let line = String(cString: buffer)
        guard let command = HelperCommand.parse(line) else {
            writeLine("ERR INVALID_COMMAND", to: clientFD)
            return
        }

        let response = stateQueue.sync {
            execute(command)
        }
        writeLine(response, to: clientFD)
    }

    private func execute(_ command: HelperCommand) -> String {
        switch command {
        case .ping:
            return "PONG"

        case .capabilities:
            let caps = smc.probeCapabilities()
            return HelperCapabilitiesParser.format(caps)

        case .status:
            let status = HelperStatusResponse(
                inhibited: smc.isAnyChargeKeyInhibited(),
                adapterCut: isAdapterCut || smc.isAdapterCutActive(),
                lowPower: PowerProfileController.getLowPowerMode()
            )
            return HelperStatusParser.format(status)

        case .stopCharge:
            return smc.stopCharging() ? "OK" : "ERR STOP_CHARGE_FAILED"

        case .startCharge:
            return smc.startCharging() ? "OK" : "ERR START_CHARGE_FAILED"

        case .dischargeStart(let floor):
            let clampedFloor = max(AppSettings.minSafetyFloor, min(AppSettings.maxSafetyFloor, floor))
            if let pct = smc.readLiveBatteryPercent(), pct <= clampedFloor {
                return "ERR BELOW_SAFETY_FLOOR"
            }
            guard smc.setAdapterCut(true) else {
                return "ERR DISCHARGE_START_FAILED"
            }
            isAdapterCut = true
            safetyFloorPercent = clampedFloor
            lastHeartbeat = Date()
            log("CHIE adapter cut engaged (safetyFloor=\(clampedFloor)%)")
            return "OK"

        case .dischargeStop:
            let ok = smc.setAdapterCut(false)
            isAdapterCut = false
            if ok {
                log("CHIE adapter cut cleared")
            }
            return ok ? "OK" : "ERR DISCHARGE_STOP_FAILED"

        case .heartbeat:
            lastHeartbeat = Date()
            return "OK"

        case .setLED(let mode):
            return smc.setMagSafeLED(mode) ? "OK" : "ERR SET_LED_FAILED"

        case .setLowPower(let enabled):
            return PowerProfileController.setLowPowerMode(enabled) ? "OK" : "ERR SET_LOW_POWER_FAILED"

        case .setAutoLowPower(let enabled):
            return PowerProfileController.setAutoLowPowerProfile(enabled) ? "OK" : "ERR SET_AUTO_LOW_POWER_FAILED"

        case .getLowPower:
            return PowerProfileController.getLowPowerMode() ? "1" : "0"

        case .reset:
            isAdapterCut = false
            let ok = smc.resetAllSafeDefaults()
            log("Emergency SMC reset executed (ok=\(ok))")
            return ok ? "OK" : "ERR RESET_FAILED"
        }
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(
            deadline: .now() + .seconds(watchdogIntervalSeconds),
            repeating: .seconds(watchdogIntervalSeconds)
        )
        timer.setEventHandler { [weak self] in
            self?.runWatchdogCheck()
        }
        timer.resume()
        watchdogTimer = timer
    }

    private func runWatchdogCheck() {
        let chieHardwareCut = smc.isAdapterCutActive()
        guard isAdapterCut || chieHardwareCut else { return }

        let heartbeatElapsed = Date().timeIntervalSince(lastHeartbeat)
        let currentPercent = smc.readLiveBatteryPercent()
        let hitFloor = (currentPercent ?? 100) <= safetyFloorPercent
        let timedOut = heartbeatElapsed > heartbeatTimeoutSeconds

        if hitFloor || timedOut {
            let reason = hitFloor
                ? "battery reached safety floor (\(currentPercent ?? -1)% <= \(safetyFloorPercent)%)"
                : String(format: "client heartbeat timed out (%.1fs)", heartbeatElapsed)
            log("WATCHDOG RECOVERY: restoring AC adapter — \(reason)")
            _ = smc.setAdapterCut(false)
            _ = smc.setMagSafeLED(.auto)
            isAdapterCut = false
        }
    }

    private func installSignalHandlers() {
        let handler: (Int32) -> Void = { [weak self] sig in
            guard let self else { exit(0) }
            self.stateQueue.sync {
                if self.isAdapterCut || self.smc.isAdapterCutActive() {
                    _ = self.smc.setAdapterCut(false)
                    _ = self.smc.setMagSafeLED(.auto)
                }
                self.watchdogTimer?.cancel()
                if self.serverFD >= 0 {
                    close(self.serverFD)
                }
                unlink(self.socketPath)
                self.log("Daemon shutting down on signal \(sig); safe defaults restored.")
            }
            exit(0)
        }

        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: DispatchQueue.global(qos: .userInitiated))
            source.setEventHandler {
                handler(sig)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Accepts only `root` or the active GUI console user owning `/dev/console`.
    private func isAuthorizedPeer(fd: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return false }
        if uid == 0 { return true }

        var consoleStat = stat()
        if stat("/dev/console", &consoleStat) == 0,
           consoleStat.st_uid != 0,
           uid == consoleStat.st_uid {
            return true
        }
        return false
    }

    private func writeLine(_ text: String, to fd: Int32) {
        let payload = text + "\n"
        if let data = payload.data(using: .utf8) {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = write(fd, base, raw.count)
            }
        }
    }

    private func log(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] \(message)")
        fflush(stdout)
    }
}
