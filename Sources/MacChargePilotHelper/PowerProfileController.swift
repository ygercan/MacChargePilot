import Foundation

/// Safe, fixed-argument wrapper around `/usr/bin/pmset` for Low Power Mode profiles (zero shell).
enum PowerProfileController {
    private static let pmsetPath = "/usr/bin/pmset"

    @discardableResult
    private static func runPmset(arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: pmsetPath)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            return (process.terminationStatus, text)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    static func setLowPowerMode(_ enabled: Bool) -> Bool {
        let value = enabled ? "1" : "0"
        return runPmset(arguments: ["-a", "lowpowermode", value]).status == 0
    }

    /// Configures instant kernel switch: Low Power ON on battery (`-b 1`), OFF on charger (`-c 0`).
    static func setAutoLowPowerProfile(_ enabled: Bool) -> Bool {
        let batteryFlag = enabled ? "1" : "0"
        let resB = runPmset(arguments: ["-b", "lowpowermode", batteryFlag])
        let resC = runPmset(arguments: ["-c", "lowpowermode", "0"])
        return resB.status == 0 && resC.status == 0
    }

    static func getLowPowerMode() -> Bool {
        let res = runPmset(arguments: ["-g"])
        guard res.status == 0 else { return false }
        for line in res.output.split(separator: "\n") {
            if line.contains("lowpowermode") {
                return line.contains("1")
            }
        }
        return false
    }
}
