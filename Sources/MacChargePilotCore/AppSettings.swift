import Foundation

/// Menu bar label formatting modes, including context-aware battery vs. AC layouts.
public enum MenuBarDisplayMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case contextual
    case iconOnly
    case percentage
    case percentageAndWatts
    case percentageAndTime
    case percentageAndTemp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .contextual: return "Contextual (% + Time / W)"
        case .iconOnly: return "Icon Only"
        case .percentage: return "Percentage (%)"
        case .percentageAndWatts: return "Percentage & Watts"
        case .percentageAndTime: return "Percentage & Time"
        case .percentageAndTemp: return "Percentage & Temp"
        }
    }
}

/// Controls how charging behaves when the Mac enters sleep.
public enum SleepChargeBehavior: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepLimit
    case restoreNormalCharging
    case disableSleepUntilLimit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keepLimit: return "Keep Charge Limit"
        case .restoreNormalCharging: return "Allow Normal Charging"
        case .disableSleepUntilLimit: return "Disable Sleep Until Limit"
        }
    }

    public var summary: String {
        switch self {
        case .keepLimit:
            return "Leaves current SMC inhibit state active during sleep."
        case .restoreNormalCharging:
            return "Temporarily clears SMC charge inhibit right before sleep."
        case .disableSleepUntilLimit:
            return "Keeps the system awake while actively charging to your limit."
        }
    }
}

/// Action taken after macOS finishes a forced calibration charge to 100%.
public enum AfterMacOSCalibrationAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case dischargeToLimit
    case continueFullCalibration
    case stayAtCurrent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dischargeToLimit: return "Discharge Back to Limit"
        case .continueFullCalibration: return "Continue Full Calibration"
        case .stayAtCurrent: return "Hold at 100% (AC Bypass)"
        }
    }
}

/// Delivery style for battery threshold, unplug, thermal, and adapter alerts.
public enum AlertStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case liquidGlassHUD
    case systemNotification
    case both
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .liquidGlassHUD: return "Floating HUD Banner"
        case .systemNotification: return "macOS Notifications"
        case .both: return "HUD Banner & Notifications"
        case .off: return "Off"
        }
    }
}

/// Carbon-compatible global hotkey requiring at least 2 modifiers and 1 non-modifier key.
public struct GlobalHotkey: Codable, Equatable, Sendable {
    // Carbon modifier masks (match HIToolbox/Events.h values without importing Carbon into Core).
    public static let cmdKeyMask: UInt32 = 1 << 8       // 0x0100
    public static let shiftKeyMask: UInt32 = 1 << 9     // 0x0200
    public static let optionKeyMask: UInt32 = 1 << 11   // 0x0800
    public static let controlKeyMask: UInt32 = 1 << 12  // 0x1000

    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    public var displayString: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayString: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayString = displayString
    }

    /// Manifesto v1.1 rule: global shortcuts require >= 2 modifier keys + 1 non-modifier key.
    public var modifierCount: Int {
        let masks: [UInt32] = [Self.cmdKeyMask, Self.shiftKeyMask, Self.optionKeyMask, Self.controlKeyMask]
        return masks.filter { (carbonModifiers & $0) != 0 }.count
    }

    public var isValid: Bool {
        let modifierKeyCodes: Set<UInt32> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        return modifierCount >= 2 && !modifierKeyCodes.contains(keyCode) && !displayString.isEmpty
    }

    /// Default Top Up shortcut: Ctrl + Opt + T (kVK_ANSI_T = 17).
    public static let defaultTopUp = GlobalHotkey(
        keyCode: 17,
        carbonModifiers: controlKeyMask | optionKeyMask,
        displayString: "⌃⌥T"
    )

    /// Default Low Power Mode shortcut: Ctrl + Opt + L (kVK_ANSI_L = 37).
    public static let defaultLowPower = GlobalHotkey(
        keyCode: 37,
        carbonModifiers: controlKeyMask | optionKeyMask,
        displayString: "⌃⌥L"
    )
}

/// Persistent user configuration stored locally in UserDefaults (zero telemetry).
public struct AppSettings: Codable, Equatable, Sendable {
    public static let storageKey = "com.ygercan.macchargepilot.settings.v1"

    public static let minChargeLimit = 20
    public static let maxChargeLimit = 100
    public static let minSailingMargin = 2
    public static let maxSailingMargin = 25
    public static let minHeatThresholdC = 30.0
    public static let maxHeatThresholdC = 45.0
    public static let minSafetyFloor = 10
    public static let maxSafetyFloor = 50
    public static let minCalibrationHoldMinutes = 0
    public static let maxCalibrationHoldMinutes = 120
    public static let minAutoLPMThreshold = 5
    public static let maxAutoLPMThreshold = 50

    // Core charge limiting
    public var isChargeLimitingEnabled: Bool = true
    public var chargeLimitPercent: Int = 80
    public var useHardwarePercentage: Bool = false

    // Sailing & thermal protection
    public var sailingEnabled: Bool = true
    public var sailingMarginPercent: Int = 5
    public var heatProtectionEnabled: Bool = true
    public var heatProtectionThresholdC: Double = 35.0
    public var heatResumeDeltaC: Double = 3.0

    // Discharge safety
    public var automaticDischargeEnabled: Bool = false
    public var allowDischargeInClamshell: Bool = false
    public var dischargeSafetyFloorPercent: Int = 15

    // Firmware compatibility (macOS 26.7 / 27 gated SMC keys)
    public var allowAdapterModeOnGatedFirmware: Bool = false

    // MagSafe 3 LED
    public var magSafeLEDSyncEnabled: Bool = true
    public var magSafeLEDOffDuringSleep: Bool = false
    public var magSafeBlinkOnDischarge: Bool = false

    // Low Power Mode automation
    public var autoLowPowerOnUnplug: Bool = false
    public var autoLowPowerBelowBatteryPercent: Int = 0

    // Sleep & calibration
    public var sleepBehavior: SleepChargeBehavior = .keepLimit
    public var afterMacOSCalibration: AfterMacOSCalibrationAction = .dischargeToLimit
    public var calibrationHoldMinutes: Int = 15
    public var calibrationReminderDays: Int = 30

    // Menu bar & alerts
    public var menuBarDisplayMode: MenuBarDisplayMode = .contextual
    public var alertStyle: AlertStyle = .liquidGlassHUD
    public var lowBatteryAlertThresholds: [Int] = [20, 10]
    public var unplugAlertEnabled: Bool = false
    public var heatAlertEnabled: Bool = true
    public var insufficientAdapterAlertEnabled: Bool = true

    // Energy inspector
    public var includeBackgroundEnergyProcesses: Bool = false

    // Global shortcuts (off by default, >= 2 modifiers)
    public var topUpShortcutEnabled: Bool = false
    public var topUpShortcut: GlobalHotkey = .defaultTopUp
    public var lowPowerShortcutEnabled: Bool = false
    public var lowPowerShortcut: GlobalHotkey = .defaultLowPower

    // Updates & onboarding (Manifesto v1.1: automatic updates OFF by default)
    public var automaticUpdateChecksEnabled: Bool = false
    public var hasCompletedOnboarding: Bool = false
    public var lastCalibrationCompletedAt: Date? = nil

    public init() {}

    /// Returns a normalized copy with every numerical setting clamped to safe bounds.
    public func clamped() -> AppSettings {
        var copy = self
        copy.chargeLimitPercent = max(Self.minChargeLimit, min(Self.maxChargeLimit, copy.chargeLimitPercent))
        copy.sailingMarginPercent = max(Self.minSailingMargin, min(Self.maxSailingMargin, copy.sailingMarginPercent))
        copy.heatProtectionThresholdC = max(Self.minHeatThresholdC, min(Self.maxHeatThresholdC, copy.heatProtectionThresholdC))
        copy.heatResumeDeltaC = max(1.0, min(10.0, copy.heatResumeDeltaC))
        copy.dischargeSafetyFloorPercent = max(Self.minSafetyFloor, min(Self.maxSafetyFloor, copy.dischargeSafetyFloorPercent))
        copy.calibrationHoldMinutes = max(Self.minCalibrationHoldMinutes, min(Self.maxCalibrationHoldMinutes, copy.calibrationHoldMinutes))
        copy.calibrationReminderDays = max(0, min(180, copy.calibrationReminderDays))

        if copy.autoLowPowerBelowBatteryPercent != 0 {
            copy.autoLowPowerBelowBatteryPercent = max(
                Self.minAutoLPMThreshold,
                min(Self.maxAutoLPMThreshold, copy.autoLowPowerBelowBatteryPercent)
            )
        }

        copy.lowBatteryAlertThresholds = Array(
            Set(copy.lowBatteryAlertThresholds.map { max(1, min(50, $0)) })
        ).sorted(by: >)

        if !copy.topUpShortcut.isValid {
            copy.topUpShortcut = .defaultTopUp
        }
        if !copy.lowPowerShortcut.isValid {
            copy.lowPowerShortcut = .defaultLowPower
        }

        return copy
    }

    public static func load(from userDefaults: UserDefaults = .standard) -> AppSettings {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return AppSettings()
        }
        return decoded.clamped()
    }

    public func save(to userDefaults: UserDefaults = .standard) {
        let normalized = clamped()
        if let data = try? JSONEncoder().encode(normalized) {
            userDefaults.set(data, forKey: Self.storageKey)
        }
    }
}
