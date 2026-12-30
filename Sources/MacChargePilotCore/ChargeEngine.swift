import Foundation

/// High-level operating mode displayed in the menu bar popover and status pills.
public enum ChargeMode: String, Equatable, Sendable {
    case onBattery
    case normalCharging
    case acBypass
    case sailing
    case topUpToFull
    case forcedDischarge
    case heatProtection
    case calibrating
    case macOSCalibrating

    public var badgeTitle: String {
        switch self {
        case .onBattery: return "On Battery"
        case .normalCharging: return "Charging"
        case .acBypass: return "AC Bypass"
        case .sailing: return "Sailing"
        case .topUpToFull: return "Top Up"
        case .forcedDischarge: return "Discharging"
        case .heatProtection: return "Heat Guard"
        case .calibrating: return "Calibrating"
        case .macOSCalibrating: return "macOS Calibrating"
        }
    }

    public var symbolName: String {
        switch self {
        case .onBattery: return "battery.75"
        case .normalCharging: return "bolt.fill"
        case .acBypass: return "powerplug.fill"
        case .sailing: return "wind"
        case .topUpToFull: return "arrow.up.circle.fill"
        case .forcedDischarge: return "arrow.down.circle.fill"
        case .heatProtection: return "thermometer.high"
        case .calibrating: return "arrow.triangle.2.circlepath"
        case .macOSCalibrating: return "checkmark.seal.fill"
        }
    }
}

/// Typed status descriptor emitted by `ChargeEngine` so the app layer can localize cleanly.
public enum ChargeStatusKind: Equatable, Sendable {
    case initializing
    case runningOnBattery
    case calibrationPhase(CalibrationPhase)
    case calibrationPausedCooling
    case calibrationPausedClamshell
    case calibrationBalancing
    case calibrationCompleted(limit: Int)
    case calibrationCancelled(reason: String)
    case heatGuardActive(tempC: Double?, thresholdC: Double)
    case chargingLimitPaused
    case acPowerFull
    case telemetryOnly
    case topUpActive
    case macOSCalibrating
    case nativeLimitOff
    case nativeLimitHolding(limit: Int)
    case nativeLimitCharging(limit: Int)
    case reachedTargetSwitchedToAC(percent: Int)
    case dischargeBlockedClamshell
    case discharging(target: Int, floor: Int)
    case limitReachedACBypass(limit: Int)
    case sailingPaused(low: Int, high: Int)
    case chargingTowardLimit(limit: Int)
}

/// Low-level hardware intent produced by `ChargeEngine`.
public enum HardwareAction: Equatable, Sendable {
    case none
    case allowCharging
    case inhibitCharging
    case cutAdapterForDischarge
}

/// Mutable internal state preserved across telemetry ticks inside the coordinator.
public struct ChargeEngineState: Equatable, Sendable {
    public var isInSailingHold: Bool = false
    public var isInHeatProtection: Bool = false
    public var isTopUpActive: Bool = false
    public var isForcedDischargeActive: Bool = false
    public var forcedDischargeTargetPercent: Int? = nil
    public var calibration: CalibrationState = CalibrationState()
    public var detectedMacOSCalibration: Bool = false

    public init() {}
}

/// Deterministic output of `ChargeEngine.evaluate`.
public struct ChargeDirective: Equatable, Sendable {
    public let mode: ChargeMode
    public let hardwareAction: HardwareAction
    public let desiredPowerUILimit: Int?
    public let shouldDisablePowerUIMCL: Bool
    public let magSafeLED: MagSafeLEDMode?
    public let preventSystemSleep: Bool
    public let statusSummary: String
    public let clamshellDischargeBlocked: Bool
    public let calibrationCompletedNow: Bool
    public let statusKind: ChargeStatusKind

    public init(
        mode: ChargeMode,
        hardwareAction: HardwareAction,
        desiredPowerUILimit: Int? = nil,
        shouldDisablePowerUIMCL: Bool = false,
        magSafeLED: MagSafeLEDMode? = nil,
        preventSystemSleep: Bool = false,
        statusSummary: String,
        clamshellDischargeBlocked: Bool = false,
        calibrationCompletedNow: Bool = false,
        statusKind: ChargeStatusKind = .initializing
    ) {
        self.mode = mode
        self.hardwareAction = hardwareAction
        self.desiredPowerUILimit = desiredPowerUILimit
        self.shouldDisablePowerUIMCL = shouldDisablePowerUIMCL
        self.magSafeLED = magSafeLED
        self.preventSystemSleep = preventSystemSleep
        self.statusSummary = statusSummary
        self.clamshellDischargeBlocked = clamshellDischargeBlocked
        self.calibrationCompletedNow = calibrationCompletedNow
        self.statusKind = statusKind
    }
}

/// Pure, side-effect-free charging policy engine shared by the app coordinator and unit tests.
public enum ChargeEngine {
    public static func evaluate(
        telemetry: BatteryTelemetry,
        settings: AppSettings,
        capabilities: HelperHardwareCapabilities,
        powerUISupported: Bool,
        powerUIEnabled: Bool,
        powerUILimit: Int,
        state: ChargeEngineState,
        now: Date = Date()
    ) -> (ChargeEngineState, ChargeDirective) {
        let backend = ActiveChargeBackend.resolve(
            capabilities: capabilities,
            powerUISupported: powerUISupported
        )
        var next = state
        let percent = telemetry.effectivePercent(useHardware: settings.useHardwarePercentage)
        let clamshellBlocked = telemetry.isClamshellClosed && telemetry.hasExternalDisplay && !settings.allowDischargeInClamshell
        let canControlWithSMC = (backend == .smcDirect) || (backend == .nativePowerUIAndAdapter && settings.allowAdapterModeOnGatedFirmware)
        let canDischarge = backend.supportsDischarge(capabilities: capabilities)
        let safetyFloor = max(AppSettings.minSafetyFloor, settings.dischargeSafetyFloorPercent)

        // 1. Disconnected from AC power: reset transient AC-only states immediately.
        guard telemetry.externalConnected else {
            next.isInSailingHold = false
            next.isInHeatProtection = false
            next.isTopUpActive = false
            next.isForcedDischargeActive = false
            next.forcedDischargeTargetPercent = nil
            next.detectedMacOSCalibration = false

            if next.calibration.isActive {
                next.calibration = CalibrationStateMachine.cancel(
                    state: next.calibration,
                    reason: "Power adapter disconnected"
                )
            }

            let directive = ChargeDirective(
                mode: .onBattery,
                hardwareAction: .allowCharging,
                magSafeLED: settings.magSafeLEDSyncEnabled ? .auto : nil,
                preventSystemSleep: false,
                statusSummary: "Running on battery power",
                statusKind: .runningOnBattery
            )
            return (next, directive)
        }

        // 2. Active calibration takes highest priority and auto-suspends Sailing/Auto-Discharge conflicts.
        if next.calibration.isActive {
            next.isInSailingHold = false
            next.isForcedDischargeActive = false
            next.forcedDischargeTargetPercent = nil
            next.isTopUpActive = false

            let (calState, calDirective) = CalibrationStateMachine.step(
                state: next.calibration,
                telemetry: telemetry,
                settings: settings,
                now: now
            )
            next.calibration = calState

            switch calDirective {
            case .charge:
                return (next, ChargeDirective(
                    mode: .calibrating,
                    hardwareAction: .allowCharging,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                    preventSystemSleep: true,
                    statusSummary: calState.phase.title,
                    statusKind: .calibrationPhase(calState.phase)
                ))
            case .pauseChargeForHeat:
                return (next, ChargeDirective(
                    mode: .heatProtection,
                    hardwareAction: backend == .smcDirect ? .inhibitCharging : .allowCharging,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                    preventSystemSleep: true,
                    statusSummary: "Calibration paused: cooling battery",
                    statusKind: .calibrationPausedCooling
                ))
            case .discharge:
                return (next, ChargeDirective(
                    mode: .calibrating,
                    hardwareAction: canDischarge ? .cutAdapterForDischarge : .inhibitCharging,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .off : nil,
                    preventSystemSleep: true,
                    statusSummary: calState.phase.title,
                    statusKind: .calibrationPhase(calState.phase)
                ))
            case .pauseDischargeForClamshell:
                return (next, ChargeDirective(
                    mode: .calibrating,
                    hardwareAction: backend == .smcDirect ? .inhibitCharging : .none,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                    preventSystemSleep: true,
                    statusSummary: "Calibration paused: open lid to discharge safely",
                    clamshellDischargeBlocked: true,
                    statusKind: .calibrationPausedClamshell
                ))
            case .holdAtFull:
                return (next, ChargeDirective(
                    mode: .calibrating,
                    hardwareAction: backend == .smcDirect ? .inhibitCharging : .allowCharging,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .green : nil,
                    preventSystemSleep: true,
                    statusSummary: "Calibration balancing at 100%",
                    statusKind: .calibrationBalancing
                ))
            case .completed:
                return (next, ChargeDirective(
                    mode: .acBypass,
                    hardwareAction: backend == .smcDirect ? .inhibitCharging : .none,
                    desiredPowerUILimit: backend == .nativePowerUIOnly ? max(80, calState.targetLimitPercent) : nil,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .green : nil,
                    preventSystemSleep: false,
                    statusSummary: "Calibration complete • holding \(calState.targetLimitPercent)%",
                    calibrationCompletedNow: true,
                    statusKind: .calibrationCompleted(limit: calState.targetLimitPercent)
                ))
            case .cancelled(let reason):
                return (next, ChargeDirective(
                    mode: .acBypass,
                    hardwareAction: .allowCharging,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .auto : nil,
                    preventSystemSleep: false,
                    statusSummary: "Calibration cancelled: \(reason)",
                    statusKind: .calibrationCancelled(reason: reason)
                ))
            case .inactive:
                break
            }
        }

        // 3. Charge limiting paused / disabled (100% normal mode).
        if !settings.isChargeLimitingEnabled || (settings.chargeLimitPercent >= 100 && !next.isForcedDischargeActive) {
            next.isInSailingHold = false
            next.isInHeatProtection = false
            next.isTopUpActive = false
            next.detectedMacOSCalibration = false

            // Still honor Heat Protection if enabled while charging normally.
            if settings.heatProtectionEnabled && canControlWithSMC {
                let isHot = updateHeatGuard(state: &next, telemetry: telemetry, settings: settings)
                if isHot {
                    return (next, ChargeDirective(
                        mode: .heatProtection,
                        hardwareAction: backend == .smcDirect ? .inhibitCharging : .none,
                        magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                        preventSystemSleep: false,
                        statusSummary: formatHeatSummary(telemetry: telemetry, threshold: settings.heatProtectionThresholdC),
                        statusKind: .heatGuardActive(tempC: telemetry.averageTempC, thresholdC: settings.heatProtectionThresholdC)
                    ))
                }
            }

            let mode: ChargeMode = telemetry.isCharging ? .normalCharging : .acBypass
            return (next, ChargeDirective(
                mode: mode,
                hardwareAction: .allowCharging,
                shouldDisablePowerUIMCL: powerUIEnabled,
                magSafeLED: settings.magSafeLEDSyncEnabled ? (telemetry.isCharging ? .orange : .green) : nil,
                preventSystemSleep: false,
                statusSummary: telemetry.isCharging ? "Charging to 100% (limit paused)" : "AC power connected (full)",
                statusKind: telemetry.isCharging ? .chargingLimitPaused : .acPowerFull
            ))
        }

        // 4. Read-only fallback when neither helper nor PowerUI is supported.
        if backend == .readOnly {
            let mode: ChargeMode = telemetry.isCharging ? .normalCharging : .acBypass
            return (next, ChargeDirective(
                mode: mode,
                hardwareAction: .none,
                preventSystemSleep: false,
                statusSummary: "Telemetry only • install helper or use macOS 26.4+",
                statusKind: .telemetryOnly
            ))
        }

        // 5. Native PowerUI-only mode (Zero-root).
        if backend == .nativePowerUIOnly || (backend == .nativePowerUIAndAdapter && !settings.allowAdapterModeOnGatedFirmware && !next.isForcedDischargeActive) {
            next.isInSailingHold = false
            next.isInHeatProtection = false

            if next.isTopUpActive {
                if telemetry.isTrulyFull {
                    next.isTopUpActive = false
                } else {
                    return (next, ChargeDirective(
                        mode: .topUpToFull,
                        hardwareAction: .none,
                        shouldDisablePowerUIMCL: powerUIEnabled,
                        preventSystemSleep: settings.sleepBehavior == .disableSleepUntilLimit,
                        statusSummary: "Top Up to 100% active",
                        statusKind: .topUpActive
                    ))
                }
            }

            let targetLimit = max(80, min(100, settings.chargeLimitPercent))

            // Detect non-blocking macOS forced calibration when charging above native limit.
            if powerUIEnabled && telemetry.isCharging && percent > targetLimit {
                next.detectedMacOSCalibration = true
                return (next, ChargeDirective(
                    mode: .macOSCalibrating,
                    hardwareAction: .none,
                    desiredPowerUILimit: targetLimit < 100 ? targetLimit : nil,
                    preventSystemSleep: false,
                    statusSummary: "macOS is temporarily charging to 100% to calibrate",
                    statusKind: .macOSCalibrating
                ))
            } else if next.detectedMacOSCalibration && telemetry.isTrulyFull {
                next.detectedMacOSCalibration = false
                if settings.afterMacOSCalibration == .continueFullCalibration && canDischarge {
                    next.calibration = CalibrationStateMachine.start(
                        targetLimitPercent: targetLimit,
                        floorPercent: safetyFloor,
                        holdMinutes: settings.calibrationHoldMinutes,
                        skipInitialCharge: true,
                        now: now
                    )
                } else if settings.afterMacOSCalibration == .dischargeToLimit && canDischarge && percent > targetLimit {
                    next.isForcedDischargeActive = true
                    next.forcedDischargeTargetPercent = max(safetyFloor, targetLimit)
                }
            }

            if targetLimit >= 100 {
                return (next, ChargeDirective(
                    mode: telemetry.isCharging ? .normalCharging : .acBypass,
                    hardwareAction: .none,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    statusSummary: "Native limit off (charging to 100%)",
                    statusKind: .nativeLimitOff
                ))
            }

            let atLimit = percent >= targetLimit && !telemetry.isCharging
            return (next, ChargeDirective(
                mode: atLimit ? .acBypass : .normalCharging,
                hardwareAction: .none,
                desiredPowerUILimit: targetLimit,
                preventSystemSleep: false,
                statusSummary: atLimit
                    ? "Native limit \(targetLimit)% • running on AC"
                    : "Native limit \(targetLimit)% active",
                statusKind: atLimit ? .nativeLimitHolding(limit: targetLimit) : .nativeLimitCharging(limit: targetLimit)
            ))
        }

        // 6. Active SMC Direct (or opt-in Adapter Mode on gated firmware) control path.
        let targetLimit = max(AppSettings.minChargeLimit, min(AppSettings.maxChargeLimit, settings.chargeLimitPercent))

        // 6a. Top Up to 100% override.
        if next.isTopUpActive {
            if telemetry.isTrulyFull {
                next.isTopUpActive = false
            } else {
                if settings.heatProtectionEnabled {
                    let isHot = updateHeatGuard(state: &next, telemetry: telemetry, settings: settings)
                    if isHot {
                        return (next, ChargeDirective(
                            mode: .heatProtection,
                            hardwareAction: backend == .smcDirect ? .inhibitCharging : .none,
                            shouldDisablePowerUIMCL: powerUIEnabled,
                            magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                            preventSystemSleep: false,
                            statusSummary: formatHeatSummary(telemetry: telemetry, threshold: settings.heatProtectionThresholdC),
                            statusKind: .heatGuardActive(tempC: telemetry.averageTempC, thresholdC: settings.heatProtectionThresholdC)
                        ))
                    }
                }
                return (next, ChargeDirective(
                    mode: .topUpToFull,
                    hardwareAction: .allowCharging,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                    preventSystemSleep: settings.sleepBehavior == .disableSleepUntilLimit,
                    statusSummary: "Top Up to 100% active",
                    statusKind: .topUpActive
                ))
            }
        }

        // 6b. Forced or Automatic Discharge (requires CHIE + Clamshell safety check).
        let wantsAutoDischarge = settings.automaticDischargeEnabled && canDischarge && percent > targetLimit
        if (next.isForcedDischargeActive || wantsAutoDischarge) && canDischarge {
            let requestedTarget = next.isForcedDischargeActive
                ? (next.forcedDischargeTargetPercent ?? targetLimit)
                : targetLimit
            let stopThreshold = max(safetyFloor, min(targetLimit, requestedTarget))
            if percent <= stopThreshold {
                next.isForcedDischargeActive = false
                next.forcedDischargeTargetPercent = nil
                next.isInSailingHold = settings.sailingEnabled
                return (next, ChargeDirective(
                    mode: settings.sailingEnabled ? .sailing : .acBypass,
                    hardwareAction: backend == .smcDirect ? .inhibitCharging : .none,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .green : nil,
                    preventSystemSleep: false,
                    statusSummary: "Reached \(percent)% • switched to AC power",
                    statusKind: .reachedTargetSwitchedToAC(percent: percent)
                ))
            }

            if clamshellBlocked {
                return (next, ChargeDirective(
                    mode: .acBypass,
                    hardwareAction: backend == .smcDirect ? .inhibitCharging : .none,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .green : nil,
                    preventSystemSleep: false,
                    statusSummary: "Discharge blocked: lid closed with external display",
                    clamshellDischargeBlocked: true,
                    statusKind: .dischargeBlockedClamshell
                ))
            }

            return (next, ChargeDirective(
                mode: .forcedDischarge,
                hardwareAction: .cutAdapterForDischarge,
                shouldDisablePowerUIMCL: powerUIEnabled,
                magSafeLED: settings.magSafeLEDSyncEnabled ? (settings.magSafeBlinkOnDischarge ? .orange : .off) : nil,
                preventSystemSleep: true,
                statusSummary: "Discharging to \(stopThreshold)% (floor \(safetyFloor)%)",
                statusKind: .discharging(target: stopThreshold, floor: safetyFloor)
            ))
        }

        // 6c. Heat Protection with hysteresis.
        if settings.heatProtectionEnabled {
            let isHot = updateHeatGuard(state: &next, telemetry: telemetry, settings: settings)
            if isHot {
                let inhibitAction: HardwareAction = backend == .smcDirect ? .inhibitCharging : .cutAdapterForDischarge
                let safeAction: HardwareAction = (inhibitAction == .cutAdapterForDischarge && clamshellBlocked) ? .none : inhibitAction
                return (next, ChargeDirective(
                    mode: .heatProtection,
                    hardwareAction: safeAction,
                    shouldDisablePowerUIMCL: powerUIEnabled,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
                    preventSystemSleep: safeAction == .cutAdapterForDischarge,
                    statusSummary: formatHeatSummary(telemetry: telemetry, threshold: settings.heatProtectionThresholdC),
                    clamshellDischargeBlocked: inhibitAction == .cutAdapterForDischarge && clamshellBlocked,
                    statusKind: .heatGuardActive(tempC: telemetry.averageTempC, thresholdC: settings.heatProtectionThresholdC)
                ))
            }
        } else {
            next.isInHeatProtection = false
        }

        // 6d. Above or at target limit -> AC Bypass / Sailing hold.
        if percent >= targetLimit {
            next.isInSailingHold = settings.sailingEnabled
            let action: HardwareAction
            if backend == .smcDirect {
                action = .inhibitCharging
            } else {
                // Opt-in adapter mode on gated firmware only cuts adapter when not clamshell-blocked.
                action = clamshellBlocked ? .none : .cutAdapterForDischarge
            }
            return (next, ChargeDirective(
                mode: settings.sailingEnabled ? .sailing : .acBypass,
                hardwareAction: action,
                desiredPowerUILimit: (backend == .nativePowerUIAndAdapter && targetLimit >= 80) ? targetLimit : nil,
                shouldDisablePowerUIMCL: powerUIEnabled && backend == .smcDirect,
                magSafeLED: settings.magSafeLEDSyncEnabled ? .green : nil,
                preventSystemSleep: action == .cutAdapterForDischarge,
                statusSummary: "Limit \(targetLimit)% reached • AC Bypass",
                clamshellDischargeBlocked: backend != .smcDirect && clamshellBlocked,
                statusKind: .limitReachedACBypass(limit: targetLimit)
            ))
        }

        // 6e. Below target limit: honor Sailing Mode hysteresis band.
        if settings.sailingEnabled && next.isInSailingHold {
            let resumeFloor = max(AppSettings.minChargeLimit, targetLimit - settings.sailingMarginPercent)
            if percent > resumeFloor {
                let action: HardwareAction
                if backend == .smcDirect {
                    action = .inhibitCharging
                } else {
                    action = clamshellBlocked ? .none : .cutAdapterForDischarge
                }
                return (next, ChargeDirective(
                    mode: .sailing,
                    hardwareAction: action,
                    shouldDisablePowerUIMCL: powerUIEnabled && backend == .smcDirect,
                    magSafeLED: settings.magSafeLEDSyncEnabled ? .green : nil,
                    preventSystemSleep: action == .cutAdapterForDischarge,
                    statusSummary: "Sailing (\(resumeFloor)%–\(targetLimit)%) • charging paused",
                    clamshellDischargeBlocked: backend != .smcDirect && clamshellBlocked,
                    statusKind: .sailingPaused(low: resumeFloor, high: targetLimit)
                ))
            } else {
                next.isInSailingHold = false
            }
        }

        // 6f. Actively charge up to target limit.
        let keepAwake = settings.sleepBehavior == .disableSleepUntilLimit
        return (next, ChargeDirective(
            mode: .normalCharging,
            hardwareAction: .allowCharging,
            desiredPowerUILimit: (backend == .nativePowerUIAndAdapter && targetLimit >= 80) ? targetLimit : nil,
            shouldDisablePowerUIMCL: powerUIEnabled && backend == .smcDirect,
            magSafeLED: settings.magSafeLEDSyncEnabled ? .orange : nil,
            preventSystemSleep: keepAwake,
            statusSummary: "Charging toward \(targetLimit)%",
            statusKind: .chargingTowardLimit(limit: targetLimit)
        ))
    }

    private static func updateHeatGuard(
        state: inout ChargeEngineState,
        telemetry: BatteryTelemetry,
        settings: AppSettings
    ) -> Bool {
        guard let avgTemp = telemetry.averageTempC else {
            return state.isInHeatProtection
        }
        if avgTemp >= settings.heatProtectionThresholdC {
            state.isInHeatProtection = true
        } else if state.isInHeatProtection && avgTemp <= (settings.heatProtectionThresholdC - settings.heatResumeDeltaC) {
            state.isInHeatProtection = false
        }
        return state.isInHeatProtection
    }

    private static func formatHeatSummary(telemetry: BatteryTelemetry, threshold: Double) -> String {
        if let avg = telemetry.averageTempC {
            return String(format: "Heat Guard active (%.1f°C ≥ %.0f°C)", avg, threshold)
        }
        return String(format: "Heat Guard active (≥ %.0f°C)", threshold)
    }
}
