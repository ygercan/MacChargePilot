import XCTest
@testable import MacChargePilotCore

final class ChargeEngineTests: XCTestCase {
    private let smcCaps = HelperHardwareCapabilities(
        supportsCHTE: true,
        supportsCH0B: false,
        supportsCH0C: false,
        supportsCHIE: true,
        supportsACLC: true,
        isHelperConnected: true
    )

    private let gatedCaps = HelperHardwareCapabilities(
        supportsCHTE: false,
        supportsCH0B: false,
        supportsCH0C: false,
        supportsCHIE: true,
        supportsACLC: true,
        isHelperConnected: true
    )

    func testUnpluggedResetsTransientStates() {
        var state = ChargeEngineState()
        state.isInSailingHold = true
        state.isTopUpActive = true
        state.isForcedDischargeActive = true
        state.forcedDischargeTargetPercent = 80
        state.calibration = CalibrationStateMachine.start(targetLimitPercent: 80, floorPercent: 15, holdMinutes: 10)

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = false
        telemetry.macOSPercent = 70

        let (next, directive) = ChargeEngine.evaluate(
            telemetry: telemetry,
            settings: AppSettings(),
            capabilities: smcCaps,
            powerUISupported: true,
            powerUIEnabled: false,
            powerUILimit: 100,
            state: state
        )

        XCTAssertEqual(directive.mode, .onBattery)
        XCTAssertEqual(directive.hardwareAction, .allowCharging)
        XCTAssertFalse(next.isInSailingHold)
        XCTAssertFalse(next.isTopUpActive)
        XCTAssertFalse(next.isForcedDischargeActive)
        XCTAssertNil(next.forcedDischargeTargetPercent)
        XCTAssertFalse(next.calibration.isActive)
    }

    func testSMCDirectLimitAndSailingHysteresis() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80
        settings.sailingEnabled = true
        settings.sailingMarginPercent = 5

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 80
        telemetry.isCharging = true

        var state = ChargeEngineState()
        var directive: ChargeDirective

        // Hits 80% -> enters sailing hold and inhibits charge.
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertTrue(state.isInSailingHold)
        XCTAssertEqual(directive.mode, .sailing)
        XCTAssertEqual(directive.hardwareAction, .inhibitCharging)
        XCTAssertEqual(directive.magSafeLED, .green)

        // Drops to 77% (inside 75–80% band) -> remains paused.
        telemetry.macOSPercent = 77
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertTrue(state.isInSailingHold)
        XCTAssertEqual(directive.hardwareAction, .inhibitCharging)

        // Drops to 75% (hits floor) -> exits sailing hold and resumes charging.
        telemetry.macOSPercent = 75
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertFalse(state.isInSailingHold)
        XCTAssertEqual(directive.mode, .normalCharging)
        XCTAssertEqual(directive.hardwareAction, .allowCharging)
        XCTAssertEqual(directive.magSafeLED, .orange)
    }

    func testHeatProtectionHysteresis() {
        var settings = AppSettings()
        settings.heatProtectionEnabled = true
        settings.heatProtectionThresholdC = 35.0
        settings.heatResumeDeltaC = 3.0

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 50
        telemetry.tempTB0T = 36.0

        var state = ChargeEngineState()
        var directive: ChargeDirective

        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertEqual(directive.mode, .heatProtection)
        XCTAssertEqual(directive.hardwareAction, .inhibitCharging)

        // 33°C still above resume threshold (32°C) -> stays inhibited.
        telemetry.tempTB0T = 33.0
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertEqual(directive.mode, .heatProtection)

        // 31.5°C -> exits heat guard and charges normally.
        telemetry.tempTB0T = 31.5
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertEqual(directive.mode, .normalCharging)
        XCTAssertEqual(directive.hardwareAction, .allowCharging)
    }

    func testClamshellBlocksForcedDischargeUnlessOptedIn() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80
        settings.allowDischargeInClamshell = false

        var state = ChargeEngineState()
        state.isForcedDischargeActive = true
        state.forcedDischargeTargetPercent = 80

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 92
        telemetry.isClamshellClosed = true
        telemetry.hasExternalDisplay = true

        let (_, blocked) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertTrue(blocked.clamshellDischargeBlocked)
        XCTAssertEqual(blocked.hardwareAction, .inhibitCharging)
        XCTAssertFalse(blocked.preventSystemSleep)

        settings.allowDischargeInClamshell = true
        let (_, allowed) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertFalse(allowed.clamshellDischargeBlocked)
        XCTAssertEqual(allowed.hardwareAction, .cutAdapterForDischarge)
        XCTAssertTrue(allowed.preventSystemSleep)
    }

    func testForcedDischargeStopsAtExplicitTargetWithoutFlippingToFloor() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80
        settings.dischargeSafetyFloorPercent = 15

        var state = ChargeEngineState()
        state.isForcedDischargeActive = true
        state.forcedDischargeTargetPercent = 80

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 80

        let (next, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertFalse(next.isForcedDischargeActive)
        XCTAssertNil(next.forcedDischargeTargetPercent)
        XCTAssertEqual(directive.hardwareAction, .inhibitCharging)
    }

    func testNativePowerUIModeAndGatedFirmwareRouting() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80
        settings.allowAdapterModeOnGatedFirmware = false

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 65
        telemetry.isCharging = true

        // Zero-root PowerUI mode.
        let (_, nativeDir) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: .disconnected,
            powerUISupported: true, powerUIEnabled: true, powerUILimit: 80, state: ChargeEngineState()
        )
        XCTAssertEqual(nativeDir.desiredPowerUILimit, 80)
        XCTAssertEqual(nativeDir.hardwareAction, .none)

        // Gated firmware without opt-in stays on safe Native PowerUI.
        let (_, gatedSafe) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: gatedCaps,
            powerUISupported: true, powerUIEnabled: true, powerUILimit: 80, state: ChargeEngineState()
        )
        XCTAssertEqual(gatedSafe.hardwareAction, .none)

        // Gated firmware with explicit opt-in allows adapter-cut above sub-80 limit.
        settings.chargeLimitPercent = 60
        settings.allowAdapterModeOnGatedFirmware = true
        telemetry.macOSPercent = 70
        let (_, gatedOptIn) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: gatedCaps,
            powerUISupported: true, powerUIEnabled: false, powerUILimit: 100, state: ChargeEngineState()
        )
        XCTAssertEqual(gatedOptIn.hardwareAction, .cutAdapterForDischarge)
        XCTAssertTrue(gatedOptIn.preventSystemSleep)
    }

    func testTopUpOverridesLimitAndClearsWhenTrulyFull() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80

        var state = ChargeEngineState()
        state.isTopUpActive = true

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 85
        telemetry.isCharging = true

        var directive: ChargeDirective
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: true, powerUILimit: 80, state: state
        )
        XCTAssertEqual(directive.mode, .topUpToFull)
        XCTAssertEqual(directive.hardwareAction, .allowCharging)
        XCTAssertTrue(directive.shouldDisablePowerUIMCL)

        telemetry.macOSPercent = 100
        telemetry.isCharging = false
        telemetry.amperageMA = 15
        (state, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: false, powerUILimit: 100, state: state
        )
        XCTAssertFalse(state.isTopUpActive)
        XCTAssertEqual(directive.hardwareAction, .inhibitCharging)
    }

    func testCalibrationOverridesSailingAndAutomaticDischarge() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80
        settings.sailingEnabled = true
        settings.automaticDischargeEnabled = true

        var state = ChargeEngineState()
        state.isInSailingHold = true
        state.isForcedDischargeActive = true
        state.calibration = CalibrationStateMachine.start(targetLimitPercent: 80, floorPercent: 15, holdMinutes: 0)

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 85
        telemetry.isCharging = true

        let (next, directive) = ChargeEngine.evaluate(
            telemetry: telemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: true, powerUILimit: 80, state: state
        )
        XCTAssertFalse(next.isInSailingHold)
        XCTAssertFalse(next.isForcedDischargeActive)
        XCTAssertEqual(directive.mode, .calibrating)
        XCTAssertEqual(directive.hardwareAction, .allowCharging)
        XCTAssertTrue(directive.preventSystemSleep)
        XCTAssertEqual(directive.statusKind, .calibrationPhase(.chargingToFullInitial))
    }

    func testChargeStatusKindMapping() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 80
        settings.sailingEnabled = true
        settings.sailingMarginPercent = 5

        // On battery
        var batteryTelemetry = BatteryTelemetry()
        batteryTelemetry.externalConnected = false
        let (_, batteryDir) = ChargeEngine.evaluate(
            telemetry: batteryTelemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: true, powerUIEnabled: false, powerUILimit: 100, state: ChargeEngineState()
        )
        XCTAssertEqual(batteryDir.statusKind, .runningOnBattery)

        // Sailing pause
        var sailingTelemetry = BatteryTelemetry()
        sailingTelemetry.externalConnected = true
        sailingTelemetry.macOSPercent = 80
        let (sailingState, hitLimitDir) = ChargeEngine.evaluate(
            telemetry: sailingTelemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: ChargeEngineState()
        )
        XCTAssertEqual(hitLimitDir.statusKind, .limitReachedACBypass(limit: 80))

        sailingTelemetry.macOSPercent = 77
        let (_, sailingDir) = ChargeEngine.evaluate(
            telemetry: sailingTelemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: sailingState
        )
        XCTAssertEqual(sailingDir.statusKind, .sailingPaused(low: 75, high: 80))

        // Heat guard
        var hotTelemetry = BatteryTelemetry()
        hotTelemetry.externalConnected = true
        hotTelemetry.macOSPercent = 50
        hotTelemetry.tempTB0T = 36.0
        let (_, heatDir) = ChargeEngine.evaluate(
            telemetry: hotTelemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: ChargeEngineState()
        )
        XCTAssertEqual(heatDir.statusKind, .heatGuardActive(tempC: 36.0, thresholdC: 35.0))

        // Clamshell block
        var dischargeState = ChargeEngineState()
        dischargeState.isForcedDischargeActive = true
        dischargeState.forcedDischargeTargetPercent = 80
        var clamshellTelemetry = BatteryTelemetry()
        clamshellTelemetry.externalConnected = true
        clamshellTelemetry.macOSPercent = 90
        clamshellTelemetry.isClamshellClosed = true
        clamshellTelemetry.hasExternalDisplay = true
        let (_, blockedDir) = ChargeEngine.evaluate(
            telemetry: clamshellTelemetry, settings: settings, capabilities: smcCaps,
            powerUISupported: false, powerUIEnabled: false, powerUILimit: 100, state: dischargeState
        )
        XCTAssertEqual(blockedDir.statusKind, .dischargeBlockedClamshell)
    }
}

