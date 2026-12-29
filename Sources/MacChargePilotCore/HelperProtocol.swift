import Foundation

/// Definition of a whitelisted AppleSMC charge/indicator register.
public struct SMCKeyDefinition: Equatable, Sendable {
    public let key: String
    public let description: String
    public let expectedType: String
    public let dataSize: Int
    public let engageBytes: [UInt8]
    public let restoreBytes: [UInt8]

    public init(
        key: String,
        description: String,
        expectedType: String,
        dataSize: Int,
        engageBytes: [UInt8],
        restoreBytes: [UInt8]
    ) {
        self.key = key
        self.description = description
        self.expectedType = expectedType
        self.dataSize = dataSize
        self.engageBytes = engageBytes
        self.restoreBytes = restoreBytes
    }
}

/// Strict whitelist of SMC registers MacChargePilotHelper is allowed to write.
public enum SMCKeyWhitelist {
    public static let ch0b = SMCKeyDefinition(
        key: "CH0B",
        description: "Battery Charge Inhibit (Sequoia)",
        expectedType: "ui8 ",
        dataSize: 1,
        engageBytes: [0x02],
        restoreBytes: [0x00]
    )

    public static let ch0c = SMCKeyDefinition(
        key: "CH0C",
        description: "Battery Charge Cutoff (Sequoia)",
        expectedType: "hex_",
        dataSize: 1,
        engageBytes: [0x02],
        restoreBytes: [0x00]
    )

    public static let chte = SMCKeyDefinition(
        key: "CHTE",
        description: "Power Manager Charge Control (Tahoe)",
        expectedType: "ui32",
        dataSize: 4,
        engageBytes: [0x01, 0x00, 0x00, 0x00],
        restoreBytes: [0x00, 0x00, 0x00, 0x00]
    )

    public static let chie = SMCKeyDefinition(
        key: "CHIE",
        description: "AC Adapter Input Control (Discharge)",
        expectedType: "hex_",
        dataSize: 1,
        engageBytes: [0x08],
        restoreBytes: [0x00]
    )

    public static let aclc = SMCKeyDefinition(
        key: "ACLC",
        description: "MagSafe 3 LED Controller",
        expectedType: "ui8 ",
        dataSize: 1,
        engageBytes: [0x03],
        restoreBytes: [0x00]
    )

    public static let chargeInhibitKeys: [SMCKeyDefinition] = [ch0b, ch0c, chte]
    public static let allAuthorizedKeys: [SMCKeyDefinition] = [ch0b, ch0c, chte, chie, aclc]

    public static func definition(for key: String) -> SMCKeyDefinition? {
        allAuthorizedKeys.first { $0.key == key }
    }

    public static func isAuthorizedWrite(key: String, byteCount: Int) -> Bool {
        guard let def = definition(for: key) else { return false }
        return byteCount == def.dataSize
    }
}

/// MagSafe 3 LED color modes mapped to `ACLC` register bytes.
public enum MagSafeLEDMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case green
    case orange
    case off

    public var id: String { rawValue }

    public var smcByte: UInt8 {
        switch self {
        case .auto: return 0x00
        case .off: return 0x01
        case .green: return 0x03
        case .orange: return 0x04
        }
    }

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .green: return "Green"
        case .orange: return "Orange"
        case .off: return "Off"
        }
    }
}

/// Shared UNIX domain socket IPC protocol between MacChargePilot and MacChargePilotHelper.
public enum HelperCommand: Equatable, Sendable {
    public static let socketPath = "/var/run/macchargepilot.sock"
    public static let launchDaemonLabel = "com.ygercan.macchargepilot.daemon"
    public static let installedHelperPath = "/Library/PrivilegedHelperTools/com.ygercan.macchargepilot.helper"
    public static let launchDaemonPlistPath = "/Library/LaunchDaemons/com.ygercan.macchargepilot.daemon.plist"

    case ping
    case capabilities
    case status
    case stopCharge
    case startCharge
    case dischargeStart(safetyFloor: Int)
    case dischargeStop
    case heartbeat
    case setLED(MagSafeLEDMode)
    case setLowPower(Bool)
    case setAutoLowPower(Bool)
    case getLowPower
    case reset

    public var wireLine: String {
        switch self {
        case .ping: return "PING"
        case .capabilities: return "CAPABILITIES"
        case .status: return "STATUS"
        case .stopCharge: return "STOP_CHARGE"
        case .startCharge: return "START_CHARGE"
        case .dischargeStart(let floor):
            let clamped = max(AppSettings.minSafetyFloor, min(AppSettings.maxSafetyFloor, floor))
            return "DISCHARGE_START \(clamped)"
        case .dischargeStop: return "DISCHARGE_STOP"
        case .heartbeat: return "HEARTBEAT"
        case .setLED(let mode): return "SET_LED \(mode.rawValue)"
        case .setLowPower(let enabled): return "SET_LOW_POWER \(enabled ? "1" : "0")"
        case .setAutoLowPower(let enabled): return "SET_AUTO_LOW_POWER \(enabled ? "1" : "0")"
        case .getLowPower: return "GET_LOW_POWER"
        case .reset: return "RESET"
        }
    }

    public static func parse(_ rawLine: String) -> HelperCommand? {
        let parts = rawLine
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard let verb = parts.first?.uppercased() else { return nil }

        switch verb {
        case "PING": return .ping
        case "CAPABILITIES": return .capabilities
        case "STATUS": return .status
        case "STOP_CHARGE", "STOP", "INHIBIT": return .stopCharge
        case "START_CHARGE", "START", "RESUME": return .startCharge
        case "DISCHARGE_START":
            let floor = parts.count > 1 ? (Int(parts[1]) ?? 15) : 15
            return .dischargeStart(safetyFloor: max(AppSettings.minSafetyFloor, min(AppSettings.maxSafetyFloor, floor)))
        case "DISCHARGE_STOP": return .dischargeStop
        case "HEARTBEAT": return .heartbeat
        case "SET_LED":
            guard parts.count > 1, let mode = MagSafeLEDMode(rawValue: parts[1].lowercased()) else {
                return nil
            }
            return .setLED(mode)
        case "SET_LOW_POWER":
            guard parts.count > 1, let enabled = parseBool(parts[1]) else { return nil }
            return .setLowPower(enabled)
        case "SET_AUTO_LOW_POWER":
            guard parts.count > 1, let enabled = parseBool(parts[1]) else { return nil }
            return .setAutoLowPower(enabled)
        case "GET_LOW_POWER": return .getLowPower
        case "RESET": return .reset
        default: return nil
        }
    }

    private static func parseBool(_ token: String) -> Bool? {
        switch token.lowercased() {
        case "1", "on", "true", "enable": return true
        case "0", "off", "false", "disable": return false
        default: return nil
        }
    }
}

/// Formats and parses `CAPABILITIES` wire responses between helper and app.
public enum HelperCapabilitiesParser {
    public static func format(_ caps: HelperHardwareCapabilities) -> String {
        "OK CHTE=\(caps.supportsCHTE ? 1 : 0) CH0B=\(caps.supportsCH0B ? 1 : 0) CH0C=\(caps.supportsCH0C ? 1 : 0) CHIE=\(caps.supportsCHIE ? 1 : 0) ACLC=\(caps.supportsACLC ? 1 : 0)"
    }

    public static func parse(_ response: String) -> HelperHardwareCapabilities? {
        let tokens = response
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard tokens.first == "OK" else { return nil }

        var dict: [String: Bool] = [:]
        for token in tokens.dropFirst() {
            let pair = token.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            dict[String(pair[0]).uppercased()] = (pair[1] == "1" || pair[1].lowercased() == "true")
        }

        return HelperHardwareCapabilities(
            supportsCHTE: dict["CHTE"] ?? false,
            supportsCH0B: dict["CH0B"] ?? false,
            supportsCH0C: dict["CH0C"] ?? false,
            supportsCHIE: dict["CHIE"] ?? false,
            supportsACLC: dict["ACLC"] ?? false,
            isHelperConnected: true
        )
    }
}

/// Parsed daemon status snapshot.
public struct HelperStatusResponse: Equatable, Sendable {
    public let inhibited: Bool
    public let adapterCut: Bool
    public let lowPower: Bool

    public init(inhibited: Bool, adapterCut: Bool, lowPower: Bool) {
        self.inhibited = inhibited
        self.adapterCut = adapterCut
        self.lowPower = lowPower
    }
}

public enum HelperStatusParser {
    public static func format(_ status: HelperStatusResponse) -> String {
        "OK INHIBITED=\(status.inhibited ? 1 : 0) ADAPTER_CUT=\(status.adapterCut ? 1 : 0) LOW_POWER=\(status.lowPower ? 1 : 0)"
    }

    public static func parse(_ response: String) -> HelperStatusResponse? {
        let tokens = response
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard tokens.first == "OK" else { return nil }

        var dict: [String: Bool] = [:]
        for token in tokens.dropFirst() {
            let pair = token.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            dict[String(pair[0]).uppercased()] = (pair[1] == "1" || pair[1].lowercased() == "true")
        }

        return HelperStatusResponse(
            inhibited: dict["INHIBITED"] ?? false,
            adapterCut: dict["ADAPTER_CUT"] ?? false,
            lowPower: dict["LOW_POWER"] ?? false
        )
    }
}
