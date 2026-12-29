import Foundation
import MacChargePilotCore

/// Native system-language localization helper backed by `en.lproj` / `tr.lproj` `Localizable.strings`.
enum L10n {
    static func tr(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: .main, value: key, comment: "")
    }

    static func fmt(_ key: String, _ args: CVarArg...) -> String {
        String(format: tr(key), locale: Locale.current, arguments: args)
    }

    static func localizedCalibrationReason(_ rawReason: String) -> String {
        switch rawReason {
        case "Power adapter disconnected":
            return tr("calibration.reason.adapter_disconnected")
        case "Cancelled by user":
            return tr("calibration.reason.user_cancelled")
        default:
            return rawReason
        }
    }
}

extension ChargeStatusKind {
    var localizedSummary: String {
        switch self {
        case .initializing:
            return L10n.tr("status.initializing")
        case .runningOnBattery:
            return L10n.tr("status.running_on_battery")
        case .calibrationPhase(let phase):
            return phase.localizedTitle
        case .calibrationPausedCooling:
            return L10n.tr("status.calibration_paused_cooling")
        case .calibrationPausedClamshell:
            return L10n.tr("status.calibration_paused_clamshell")
        case .calibrationBalancing:
            return L10n.tr("status.calibration_balancing")
        case .calibrationCompleted(let limit):
            return L10n.fmt("status.calibration_completed", limit)
        case .calibrationCancelled(let reason):
            return L10n.fmt("status.calibration_cancelled", L10n.localizedCalibrationReason(reason))
        case .heatGuardActive(let tempC, let thresholdC):
            if let tempC {
                return L10n.fmt("status.heat_guard_with_temp", tempC, thresholdC)
            }
            return L10n.fmt("status.heat_guard", thresholdC)
        case .chargingLimitPaused:
            return L10n.tr("status.charging_limit_paused")
        case .acPowerFull:
            return L10n.tr("status.ac_power_full")
        case .telemetryOnly:
            return L10n.tr("status.telemetry_only")
        case .topUpActive:
            return L10n.tr("status.top_up_active")
        case .macOSCalibrating:
            return L10n.tr("status.macos_calibrating")
        case .nativeLimitOff:
            return L10n.tr("status.native_limit_off")
        case .nativeLimitHolding(let limit):
            return L10n.fmt("status.native_limit_holding", limit)
        case .nativeLimitCharging(let limit):
            return L10n.fmt("status.native_limit_charging", limit)
        case .reachedTargetSwitchedToAC(let percent):
            return L10n.fmt("status.reached_target_ac", percent)
        case .dischargeBlockedClamshell:
            return L10n.tr("status.discharge_blocked_clamshell")
        case .discharging(let target, let floor):
            return L10n.fmt("status.discharging", target, floor)
        case .limitReachedACBypass(let limit):
            return L10n.fmt("status.limit_reached_bypass", limit)
        case .sailingPaused(let low, let high):
            return L10n.fmt("status.sailing_paused", low, high)
        case .chargingTowardLimit(let limit):
            return L10n.fmt("status.charging_toward_limit", limit)
        }
    }
}

extension ChargeMode {
    var localizedBadgeTitle: String {
        switch self {
        case .onBattery: return L10n.tr("mode.on_battery")
        case .normalCharging: return L10n.tr("mode.charging")
        case .acBypass: return L10n.tr("mode.ac_bypass")
        case .sailing: return L10n.tr("mode.sailing")
        case .topUpToFull: return L10n.tr("mode.top_up")
        case .forcedDischarge: return L10n.tr("mode.discharging")
        case .heatProtection: return L10n.tr("mode.heat_guard")
        case .calibrating: return L10n.tr("mode.calibrating")
        case .macOSCalibrating: return L10n.tr("mode.macos_calibrating")
        }
    }
}

extension CalibrationPhase {
    var localizedTitle: String {
        switch self {
        case .idle:
            return L10n.tr("calibration.phase.idle")
        case .chargingToFullInitial:
            return L10n.tr("calibration.phase.charging_initial")
        case .dischargingToFloor:
            return L10n.tr("calibration.phase.discharging_floor")
        case .rechargingToFull:
            return L10n.tr("calibration.phase.recharging_full")
        case .holdingAtFull:
            return L10n.tr("calibration.phase.holding_full")
        case .dischargingToTarget:
            return L10n.tr("calibration.phase.discharging_target")
        case .completed:
            return L10n.tr("calibration.phase.completed")
        case .cancelled(let reason):
            return L10n.fmt("calibration.phase.cancelled", L10n.localizedCalibrationReason(reason))
        }
    }
}

extension MenuBarDisplayMode {
    var localizedTitle: String {
        switch self {
        case .contextual: return L10n.tr("menubar_mode.contextual")
        case .iconOnly: return L10n.tr("menubar_mode.icon_only")
        case .percentage: return L10n.tr("menubar_mode.percentage")
        case .percentageAndWatts: return L10n.tr("menubar_mode.percentage_watts")
        case .percentageAndTime: return L10n.tr("menubar_mode.percentage_time")
        case .percentageAndTemp: return L10n.tr("menubar_mode.percentage_temp")
        }
    }
}

extension SleepChargeBehavior {
    var localizedTitle: String {
        switch self {
        case .keepLimit: return L10n.tr("sleep.keep_limit.title")
        case .restoreNormalCharging: return L10n.tr("sleep.restore_normal.title")
        case .disableSleepUntilLimit: return L10n.tr("sleep.disable_sleep.title")
        }
    }

    var localizedSummary: String {
        switch self {
        case .keepLimit: return L10n.tr("sleep.keep_limit.summary")
        case .restoreNormalCharging: return L10n.tr("sleep.restore_normal.summary")
        case .disableSleepUntilLimit: return L10n.tr("sleep.disable_sleep.summary")
        }
    }
}

extension AfterMacOSCalibrationAction {
    var localizedTitle: String {
        switch self {
        case .dischargeToLimit: return L10n.tr("after_macos_cal.discharge")
        case .continueFullCalibration: return L10n.tr("after_macos_cal.continue")
        case .stayAtCurrent: return L10n.tr("after_macos_cal.hold")
        }
    }
}

extension AlertStyle {
    var localizedTitle: String {
        switch self {
        case .liquidGlassHUD: return L10n.tr("alert_style.hud")
        case .systemNotification: return L10n.tr("alert_style.notification")
        case .both: return L10n.tr("alert_style.both")
        case .off: return L10n.tr("alert_style.off")
        }
    }
}

extension MagSafeLEDMode {
    var localizedTitle: String {
        switch self {
        case .auto: return L10n.tr("led.auto")
        case .green: return L10n.tr("led.green")
        case .orange: return L10n.tr("led.orange")
        case .off: return L10n.tr("led.off")
        }
    }
}

extension ActiveChargeBackend {
    var localizedDisplayName: String {
        switch self {
        case .smcDirect: return L10n.tr("backend.smc_direct")
        case .nativePowerUIAndAdapter: return L10n.tr("backend.native_adapter")
        case .nativePowerUIOnly: return L10n.tr("backend.native_powerui")
        case .readOnly: return L10n.tr("backend.read_only")
        }
    }

    var localizedShortBadge: String {
        switch self {
        case .smcDirect: return L10n.tr("backend_short.smc")
        case .nativePowerUIAndAdapter: return L10n.tr("backend_short.hybrid")
        case .nativePowerUIOnly: return L10n.tr("backend_short.native")
        case .readOnly: return L10n.tr("backend_short.monitor")
        }
    }
}

extension SettingsSection {
    var localizedTitle: String {
        switch self {
        case .general: return L10n.tr("settings.section.general")
        case .charging: return L10n.tr("settings.section.charging")
        case .protection: return L10n.tr("settings.section.protection")
        case .health: return L10n.tr("settings.section.health")
        case .hardware: return L10n.tr("settings.section.hardware")
        case .updates: return L10n.tr("settings.section.updates")
        }
    }
}
