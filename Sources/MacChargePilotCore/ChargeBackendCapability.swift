import Foundation

/// Capabilities reported by the privileged helper daemon after probing AppleSMC keys.
public struct HelperHardwareCapabilities: Equatable, Sendable {
    public var supportsCHTE: Bool
    public var supportsCH0B: Bool
    public var supportsCH0C: Bool
    public var supportsCHIE: Bool
    public var supportsACLC: Bool
    public var isHelperConnected: Bool

    public init(
        supportsCHTE: Bool = false,
        supportsCH0B: Bool = false,
        supportsCH0C: Bool = false,
        supportsCHIE: Bool = false,
        supportsACLC: Bool = false,
        isHelperConnected: Bool = false
    ) {
        self.supportsCHTE = supportsCHTE
        self.supportsCH0B = supportsCH0B
        self.supportsCH0C = supportsCH0C
        self.supportsCHIE = supportsCHIE
        self.supportsACLC = supportsACLC
        self.isHelperConnected = isHelperConnected
    }

    /// True if any direct charge-inhibit register (`CHTE`, `CH0B`, `CH0C`) is readable and writable.
    public var hasDirectChargeInhibitKey: Bool {
        supportsCHTE || supportsCH0B || supportsCH0C
    }

    public static let disconnected = HelperHardwareCapabilities()
}

/// Active charge control backend automatically selected from helper + macOS PowerUI capabilities.
public enum ActiveChargeBackend: String, Equatable, Sendable {
    case smcDirect
    case nativePowerUIAndAdapter
    case nativePowerUIOnly
    case readOnly

    public static func resolve(
        capabilities: HelperHardwareCapabilities,
        powerUISupported: Bool
    ) -> ActiveChargeBackend {
        if capabilities.isHelperConnected && capabilities.hasDirectChargeInhibitKey {
            return .smcDirect
        }
        if capabilities.isHelperConnected && capabilities.supportsCHIE {
            return .nativePowerUIAndAdapter
        }
        if powerUISupported {
            return .nativePowerUIOnly
        }
        return .readOnly
    }

    public var displayName: String {
        switch self {
        case .smcDirect: return "SMC Direct"
        case .nativePowerUIAndAdapter: return "Native + Adapter Mode"
        case .nativePowerUIOnly: return "Native PowerUI"
        case .readOnly: return "Read-Only Telemetry"
        }
    }

    public var shortBadge: String {
        switch self {
        case .smcDirect: return "SMC"
        case .nativePowerUIAndAdapter: return "Hybrid"
        case .nativePowerUIOnly: return "Native"
        case .readOnly: return "Monitor"
        }
    }

    public func supportsArbitraryLimit(adapterModeOptIn: Bool) -> Bool {
        switch self {
        case .smcDirect: return true
        case .nativePowerUIAndAdapter: return adapterModeOptIn
        case .nativePowerUIOnly, .readOnly: return false
        }
    }

    public var supportsTrueACBypass: Bool {
        self == .smcDirect
    }

    public func supportsDischarge(capabilities: HelperHardwareCapabilities) -> Bool {
        capabilities.isHelperConnected && capabilities.supportsCHIE
    }

    public func supportsSailing(adapterModeOptIn: Bool) -> Bool {
        supportsArbitraryLimit(adapterModeOptIn: adapterModeOptIn)
    }

    public func supportsHeatProtection(adapterModeOptIn: Bool) -> Bool {
        supportsArbitraryLimit(adapterModeOptIn: adapterModeOptIn)
    }

    public func supportsCalibration(capabilities: HelperHardwareCapabilities) -> Bool {
        supportsDischarge(capabilities: capabilities) && (self == .smcDirect || capabilities.supportsCHIE)
    }

    public func minimumChargeLimit(adapterModeOptIn: Bool) -> Int {
        supportsArbitraryLimit(adapterModeOptIn: adapterModeOptIn) ? AppSettings.minChargeLimit : 80
    }
}
