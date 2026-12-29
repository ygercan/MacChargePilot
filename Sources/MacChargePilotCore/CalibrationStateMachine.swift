import Foundation

/// Phases of MacChargePilot's multi-step battery calibration cycle.
public enum CalibrationPhase: Equatable, Sendable {
    case idle
    case chargingToFullInitial
    case dischargingToFloor
    case rechargingToFull
    case holdingAtFull(since: Date)
    case dischargingToTarget
    case completed
    case cancelled(reason: String)

    public var isActive: Bool {
        switch self {
        case .chargingToFullInitial,
             .dischargingToFloor,
             .rechargingToFull,
             .holdingAtFull,
             .dischargingToTarget:
            return true
        case .idle, .completed, .cancelled:
            return false
        }
    }

    public var stepIndex: Int {
        switch self {
        case .idle: return 0
        case .chargingToFullInitial: return 1
        case .dischargingToFloor: return 2
        case .rechargingToFull: return 3
        case .holdingAtFull: return 4
        case .dischargingToTarget: return 5
        case .completed: return 5
        case .cancelled: return 0
        }
    }

    public var title: String {
        switch self {
        case .idle: return "Idle"
        case .chargingToFullInitial: return "Charging to 100% (1/5)"
        case .dischargingToFloor: return "Discharging to Floor (2/5)"
        case .rechargingToFull: return "Recharging to 100% (3/5)"
        case .holdingAtFull: return "Balancing at 100% (4/5)"
        case .dischargingToTarget: return "Returning to Limit (5/5)"
        case .completed: return "Calibration Completed"
        case .cancelled(let reason): return "Cancelled: \(reason)"
        }
    }
}

/// Snapshot of battery calibration progress and guard states.
public struct CalibrationState: Equatable, Sendable {
    public var phase: CalibrationPhase
    public var startedAt: Date?
    public var targetLimitPercent: Int
    public var floorPercent: Int
    public var holdMinutes: Int
    public var isPausedForHeat: Bool
    public var isPausedForClamshell: Bool
    public var lastCompletedAt: Date?

    public init(
        phase: CalibrationPhase = .idle,
        startedAt: Date? = nil,
        targetLimitPercent: Int = 80,
        floorPercent: Int = 15,
        holdMinutes: Int = 15,
        isPausedForHeat: Bool = false,
        isPausedForClamshell: Bool = false,
        lastCompletedAt: Date? = nil
    ) {
        self.phase = phase
        self.startedAt = startedAt
        self.targetLimitPercent = targetLimitPercent
        self.floorPercent = floorPercent
        self.holdMinutes = holdMinutes
        self.isPausedForHeat = isPausedForHeat
        self.isPausedForClamshell = isPausedForClamshell
        self.lastCompletedAt = lastCompletedAt
    }

    public var isActive: Bool { phase.isActive }
    public var stepIndex: Int { phase.stepIndex }

    public var progressFraction: Double {
        switch phase {
        case .idle, .cancelled: return 0.0
        case .chargingToFullInitial: return 0.15
        case .dischargingToFloor: return 0.40
        case .rechargingToFull: return 0.65
        case .holdingAtFull: return 0.80
        case .dischargingToTarget: return 0.92
        case .completed: return 1.0
        }
    }
}

/// Pure hardware action emitted by a single calibration step.
public enum CalibrationStepDirective: Equatable, Sendable {
    case inactive
    case charge
    case pauseChargeForHeat
    case discharge
    case pauseDischargeForClamshell
    case holdAtFull
    case completed
    case cancelled(reason: String)
}

/// Deterministic calibration state machine that auto-suspends sailing/auto-discharge conflicts.
public enum CalibrationStateMachine {
    public static func start(
        targetLimitPercent: Int,
        floorPercent: Int,
        holdMinutes: Int,
        skipInitialCharge: Bool = false,
        now: Date = Date()
    ) -> CalibrationState {
        let clampedTarget = max(AppSettings.minChargeLimit, min(AppSettings.maxChargeLimit, targetLimitPercent))
        let clampedFloor = max(AppSettings.minSafetyFloor, min(30, floorPercent))
        let clampedHold = max(AppSettings.minCalibrationHoldMinutes, min(AppSettings.maxCalibrationHoldMinutes, holdMinutes))
        return CalibrationState(
            phase: skipInitialCharge ? .dischargingToFloor : .chargingToFullInitial,
            startedAt: now,
            targetLimitPercent: clampedTarget,
            floorPercent: clampedFloor,
            holdMinutes: clampedHold,
            isPausedForHeat: false,
            isPausedForClamshell: false,
            lastCompletedAt: nil
        )
    }

    public static func cancel(state: CalibrationState, reason: String) -> CalibrationState {
        var next = state
        next.phase = .cancelled(reason: reason)
        next.isPausedForHeat = false
        next.isPausedForClamshell = false
        return next
    }

    public static func step(
        state: CalibrationState,
        telemetry: BatteryTelemetry,
        settings: AppSettings,
        now: Date = Date()
    ) -> (CalibrationState, CalibrationStepDirective) {
        guard state.isActive else {
            return (state, .inactive)
        }

        // Immediately abort if the power adapter is disconnected mid-calibration.
        guard telemetry.externalConnected else {
            let cancelled = cancel(state: state, reason: "Power adapter disconnected")
            return (cancelled, .cancelled(reason: "Power adapter disconnected"))
        }

        var next = state
        let percent = telemetry.effectivePercent(useHardware: settings.useHardwarePercentage)
        let heatCutoffC = max(42.0, settings.heatProtectionThresholdC + 5.0)
        let heatResumeC = heatCutoffC - 3.0
        let clamshellBlocked = telemetry.isClamshellClosed && telemetry.hasExternalDisplay && !settings.allowDischargeInClamshell

        switch next.phase {
        case .chargingToFullInitial:
            if let temp = telemetry.averageTempC {
                if temp >= heatCutoffC {
                    next.isPausedForHeat = true
                } else if next.isPausedForHeat && temp <= heatResumeC {
                    next.isPausedForHeat = false
                }
            }
            if next.isPausedForHeat {
                return (next, .pauseChargeForHeat)
            }
            if telemetry.isTrulyFull {
                next.isPausedForHeat = false
                next.phase = .dischargingToFloor
                return handleDischargePhase(&next, currentPercent: percent, targetPercent: next.floorPercent, clamshellBlocked: clamshellBlocked, completePhase: .rechargingToFull, isFinal: false)
            }
            return (next, .charge)

        case .dischargingToFloor:
            return handleDischargePhase(&next, currentPercent: percent, targetPercent: next.floorPercent, clamshellBlocked: clamshellBlocked, completePhase: .rechargingToFull, isFinal: false)

        case .rechargingToFull:
            if let temp = telemetry.averageTempC {
                if temp >= heatCutoffC {
                    next.isPausedForHeat = true
                } else if next.isPausedForHeat && temp <= heatResumeC {
                    next.isPausedForHeat = false
                }
            }
            if next.isPausedForHeat {
                return (next, .pauseChargeForHeat)
            }
            if telemetry.isTrulyFull {
                next.isPausedForHeat = false
                if next.holdMinutes <= 0 {
                    if percent <= next.targetLimitPercent {
                        next.phase = .completed
                        next.lastCompletedAt = now
                        return (next, .completed)
                    }
                    next.phase = .dischargingToTarget
                    return handleDischargePhase(&next, currentPercent: percent, targetPercent: next.targetLimitPercent, clamshellBlocked: clamshellBlocked, completePhase: .completed, isFinal: true, now: now)
                } else {
                    next.phase = .holdingAtFull(since: now)
                    return (next, .holdAtFull)
                }
            }
            return (next, .charge)

        case .holdingAtFull(let since):
            let elapsedMinutes = now.timeIntervalSince(since) / 60.0
            if elapsedMinutes >= Double(next.holdMinutes) {
                if percent <= next.targetLimitPercent {
                    next.phase = .completed
                    next.lastCompletedAt = now
                    return (next, .completed)
                }
                next.phase = .dischargingToTarget
                return handleDischargePhase(&next, currentPercent: percent, targetPercent: next.targetLimitPercent, clamshellBlocked: clamshellBlocked, completePhase: .completed, isFinal: true, now: now)
            }
            return (next, .holdAtFull)

        case .dischargingToTarget:
            return handleDischargePhase(&next, currentPercent: percent, targetPercent: next.targetLimitPercent, clamshellBlocked: clamshellBlocked, completePhase: .completed, isFinal: true, now: now)

        case .idle, .completed, .cancelled:
            return (next, .inactive)
        }
    }

    private static func handleDischargePhase(
        _ state: inout CalibrationState,
        currentPercent: Int,
        targetPercent: Int,
        clamshellBlocked: Bool,
        completePhase: CalibrationPhase,
        isFinal: Bool,
        now: Date = Date()
    ) -> (CalibrationState, CalibrationStepDirective) {
        if currentPercent <= targetPercent {
            state.isPausedForClamshell = false
            state.phase = completePhase
            if isFinal {
                state.lastCompletedAt = now
                return (state, .completed)
            }
            return (state, .charge)
        }

        if clamshellBlocked {
            state.isPausedForClamshell = true
            return (state, .pauseDischargeForClamshell)
        }

        state.isPausedForClamshell = false
        return (state, .discharge)
    }

    /// True if enough days have passed since the last calibration cycle to show a gentle reminder.
    public static func isReminderDue(
        lastCompletedAt: Date?,
        reminderDays: Int,
        now: Date = Date()
    ) -> Bool {
        guard reminderDays > 0 else { return false }
        guard let lastCompletedAt else { return false }
        let elapsedDays = now.timeIntervalSince(lastCompletedAt) / 86_400.0
        return elapsedDays >= Double(reminderDays)
    }
}
