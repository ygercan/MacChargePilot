import Darwin
import Foundation
import MacChargePilotCore

private func requireRoot(_ action: String) {
    if geteuid() != 0 {
        fputs("Permission denied: '\(action)' requires root privileges. Run with sudo.\n", stderr)
        exit(1)
    }
}

private func printUsage() {
    print("""
    MacChargePilotHelper — Privileged AppleSMC & Power Profile Daemon

    USAGE:
      MacChargePilotHelper <command> [options]

    COMMANDS:
      status [--json]            Show SMC charge-inhibit & CHIE adapter status
      capabilities               Print machine-readable SMC capability flags
      stop-charge                Engage SMC charge inhibit registers (requires root)
      start-charge               Restore normal SMC charging (requires root)
      discharge-start [floor]    Cut AC adapter via CHIE for controlled discharge (requires root)
      discharge-stop             Restore AC adapter via CHIE (requires root)
      led <auto|green|orange|off> Set MagSafe 3 LED indicator (requires root)
      low-power <on|off>         Set macOS Low Power Mode via pmset (requires root)
      auto-low-power <on|off>    Configure pmset -b/-c profiles (requires root)
      reset                      Emergency reset of all whitelisted SMC keys (requires root)
      daemon [--socket <path>]   Run LaunchDaemon UNIX socket server (requires root)
    """)
}

private func runMain() {
    let args = CommandLine.arguments
    let command = args.count > 1 ? args[1].lowercased() : "status"

    if command == "--help" || command == "-h" || command == "help" {
        printUsage()
        exit(0)
    }

    guard let smc = AppleSMCController() else {
        fputs("Error: Failed to open AppleSMC user client.\n", stderr)
        exit(1)
    }

    switch command {
    case "capabilities":
        print(HelperCapabilitiesParser.format(smc.probeCapabilities()))
        exit(0)

    case "status":
        let status = HelperStatusResponse(
            inhibited: smc.isAnyChargeKeyInhibited(),
            adapterCut: smc.isAdapterCutActive(),
            lowPower: PowerProfileController.getLowPowerMode()
        )
        if args.contains("--json") {
            let dict: [String: Any] = [
                "inhibited": status.inhibited,
                "adapter_cut": status.adapterCut,
                "low_power": status.lowPower,
                "total_smc_keys": smc.totalKeys
            ]
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else {
            print(HelperStatusParser.format(status))
        }
        exit(0)

    case "stop-charge", "stop", "inhibit":
        requireRoot(command)
        exit(smc.stopCharging() ? 0 : 1)

    case "start-charge", "start", "resume":
        requireRoot(command)
        exit(smc.startCharging() ? 0 : 1)

    case "discharge-start":
        requireRoot(command)
        let floor = args.count > 2 ? (Int(args[2]) ?? 15) : 15
        if let pct = smc.readLiveBatteryPercent(), pct <= max(AppSettings.minSafetyFloor, floor) {
            fputs("Refused: battery \(pct)% is already at or below safety floor \(floor)%.\n", stderr)
            exit(1)
        }
        exit(smc.setAdapterCut(true) ? 0 : 1)

    case "discharge-stop":
        requireRoot(command)
        exit(smc.setAdapterCut(false) ? 0 : 1)

    case "led":
        requireRoot(command)
        guard args.count > 2, let mode = MagSafeLEDMode(rawValue: args[2].lowercased()) else {
            fputs("Usage: MacChargePilotHelper led <auto|green|orange|off>\n", stderr)
            exit(1)
        }
        exit(smc.setMagSafeLED(mode) ? 0 : 1)

    case "low-power", "lpm":
        requireRoot(command)
        guard args.count > 2 else {
            fputs("Usage: MacChargePilotHelper low-power <on|off>\n", stderr)
            exit(1)
        }
        let enabled = ["1", "on", "true", "enable"].contains(args[2].lowercased())
        exit(PowerProfileController.setLowPowerMode(enabled) ? 0 : 1)

    case "auto-low-power":
        requireRoot(command)
        guard args.count > 2 else {
            fputs("Usage: MacChargePilotHelper auto-low-power <on|off>\n", stderr)
            exit(1)
        }
        let enabled = ["1", "on", "true", "enable"].contains(args[2].lowercased())
        exit(PowerProfileController.setAutoLowPowerProfile(enabled) ? 0 : 1)

    case "reset":
        requireRoot(command)
        let ok = smc.resetAllSafeDefaults()
        print(ok ? "OK: All whitelisted SMC keys restored to safe defaults." : "WARN: One or more keys could not be reset.")
        exit(ok ? 0 : 1)

    case "daemon":
        requireRoot(command)
        var socketPath = HelperCommand.socketPath
        if let idx = args.firstIndex(of: "--socket"), idx + 1 < args.count {
            socketPath = args[idx + 1]
        }
        let server = DaemonServer(smc: smc, socketPath: socketPath)
        server.run()

    default:
        fputs("Unknown command: \(command)\n", stderr)
        printUsage()
        exit(1)
    }
}

runMain()
