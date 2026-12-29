import Foundation

/// Immutable snapshot of live battery, thermal, adapter, and system power telemetry.
public struct BatteryTelemetry: Equatable, Sendable {
    public var macOSPercent: Int = 0
    public var rawCurrentCapacityMAh: Int = 0
    public var rawMaxCapacityMAh: Int = 0
    public var designCapacityMAh: Int = 0
    public var nominalCapacityMAh: Int = 0

    public var cycleCount: Int = 0
    public var designCycleCount: Int = 1000

    public var voltageMV: Int = 0
    public var amperageMA: Int = 0
    public var systemPowerWatts: Double? = nil

    public var isCharging: Bool = false
    public var fullyCharged: Bool = false
    public var externalConnected: Bool = false
    public var timeRemainingMinutes: Int = 0

    public var adapterName: String? = nil
    public var adapterDescription: String? = nil
    public var adapterWatts: Int? = nil
    public var adapterVoltageMV: Int? = nil
    public var adapterCurrentMA: Int? = nil

    public var deviceName: String? = nil
    public var serialNumber: String? = nil

    public var tempTB0T: Double? = nil
    public var tempTB1T: Double? = nil
    public var tempTB2T: Double? = nil
    public var smcTotalKeys: UInt32 = 0
    public var smcConnected: Bool = false

    public var isClamshellClosed: Bool = false
    public var hasExternalDisplay: Bool = false
    public var isLowPowerModeActive: Bool = false

    public init() {}

    /// Hardware state-of-charge derived directly from raw mAh readings when available.
    public var hardwarePercent: Int {
        guard rawMaxCapacityMAh > 0, rawCurrentCapacityMAh >= 0 else {
            return max(0, min(100, macOSPercent))
        }
        let pct = (Double(rawCurrentCapacityMAh) / Double(rawMaxCapacityMAh)) * 100.0
        return max(0, min(100, Int(pct.rounded())))
    }

    public func effectivePercent(useHardware: Bool) -> Int {
        useHardware ? hardwarePercent : max(0, min(100, macOSPercent))
    }

    /// Raw health computed from `AppleRawMaxCapacity / DesignCapacity` (coconutBattery style).
    public var rawHealthPercent: Double {
        guard designCapacityMAh > 0, rawMaxCapacityMAh > 0 else { return 100.0 }
        let ratio = (Double(rawMaxCapacityMAh) / Double(designCapacityMAh)) * 100.0
        return max(0.0, min(115.0, ratio))
    }

    /// Nominal health computed from `NominalChargeCapacity / DesignCapacity` (closer to macOS Health %).
    public var nominalHealthPercent: Double {
        guard designCapacityMAh > 0, nominalCapacityMAh > 0 else { return rawHealthPercent }
        let ratio = (Double(nominalCapacityMAh) / Double(designCapacityMAh)) * 100.0
        return max(0.0, min(115.0, ratio))
    }

    /// Instantaneous net battery power flow in Watts (+ charging, - discharging).
    public var batteryPowerWatts: Double {
        (Double(voltageMV) * Double(amperageMA)) / 1_000_000.0
    }

    /// Estimated total input power delivered by the USB-C / MagSafe adapter.
    public var estimatedAdapterInputWatts: Double? {
        guard externalConnected else { return nil }
        if let v = adapterVoltageMV, let c = adapterCurrentMA, v > 0, c > 0 {
            return (Double(v) * Double(c)) / 1_000_000.0
        }
        if let sys = systemPowerWatts {
            return max(0.0, sys + max(0.0, batteryPowerWatts))
        }
        return nil
    }

    /// Filtered cell sensor temperatures excluding disconnected/sentinel readings.
    public var validCellTemperatures: [Double] {
        [tempTB0T, tempTB1T, tempTB2T]
            .compactMap { $0 }
            .filter { $0 > 0.0 && $0 < 120.0 }
    }

    /// Mean battery cell temperature in °C.
    public var averageTempC: Double? {
        let temps = validCellTemperatures
        guard !temps.isEmpty else { return nil }
        return temps.reduce(0.0, +) / Double(temps.count)
    }

    /// Temperature spread (max - min) across valid battery cells to flag thermal imbalance.
    public var cellTempSpreadC: Double? {
        let temps = validCellTemperatures
        guard temps.count >= 2, let minT = temps.min(), let maxT = temps.max() else {
            return nil
        }
        return max(0.0, maxT - minT)
    }

    /// True when the connected adapter cannot cover system load and the battery is actively draining.
    public var isAdapterInsufficient: Bool {
        externalConnected && !isCharging && batteryPowerWatts < -2.0
    }

    /// True when the battery has truly settled at full charge (replaces fixed 1-hour blind holds).
    public var isTrulyFull: Bool {
        macOSPercent >= 100 && !isCharging && abs(amperageMA) <= 50
    }
}
