import XCTest
@testable import MacChargePilotCore

final class CalibrationStateMachineTests: XCTestCase {
    func testFullFiveStepLifecycle() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var settings = AppSettings()
        settings.calibrationHoldMinutes = 15

        var state = CalibrationStateMachine.start(
            targetLimitPercent: 80,
            floorPercent: 15,
            holdMinutes: 15,
            now: start
        )
        XCTAssertEqual(state.phase, .chargingToFullInitial)

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 85
        telemetry.isCharging = true

        var directive: CalibrationStepDirective
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings, now: start)
        XCTAssertEqual(directive, .charge)

        // Reach true full -> transitions directly to dischargingToFloor.
        telemetry.macOSPercent = 100
        telemetry.isCharging = false
        telemetry.amperageMA = 10
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings, now: start.addingTimeInterval(600))
        XCTAssertEqual(state.phase, .dischargingToFloor)
        XCTAssertEqual(directive, .discharge)

        // Reach 15% floor -> transitions to rechargingToFull.
        telemetry.macOSPercent = 15
        telemetry.amperageMA = -1200
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings, now: start.addingTimeInterval(3600))
        XCTAssertEqual(state.phase, .rechargingToFull)
        XCTAssertEqual(directive, .charge)

        // Reach true full again -> enters holdingAtFull.
        let holdStart = start.addingTimeInterval(7200)
        telemetry.macOSPercent = 100
        telemetry.isCharging = false
        telemetry.amperageMA = 0
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings, now: holdStart)
        XCTAssertEqual(state.phase, .holdingAtFull(since: holdStart))
        XCTAssertEqual(directive, .holdAtFull)

        // After 15 minutes hold -> discharges back to 80%.
        let afterHold = holdStart.addingTimeInterval(15 * 60)
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings, now: afterHold)
        XCTAssertEqual(state.phase, .dischargingToTarget)
        XCTAssertEqual(directive, .discharge)

        // Hits 80% target -> completes cleanly.
        telemetry.macOSPercent = 80
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings, now: afterHold.addingTimeInterval(1200))
        XCTAssertEqual(state.phase, .completed)
        XCTAssertEqual(directive, .completed)
        XCTAssertNotNil(state.lastCompletedAt)
    }

    func testUnplugCancelsCalibration() {
        var state = CalibrationStateMachine.start(targetLimitPercent: 80, floorPercent: 15, holdMinutes: 10)
        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = false

        let (next, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: AppSettings())
        XCTAssertFalse(next.isActive)
        XCTAssertEqual(directive, .cancelled(reason: "Power adapter disconnected"))
    }

    func testClamshellBlocksDischargeStepSafely() {
        var state = CalibrationStateMachine.start(targetLimitPercent: 80, floorPercent: 15, holdMinutes: 0, skipInitialCharge: true)
        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 90
        telemetry.isClamshellClosed = true
        telemetry.hasExternalDisplay = true

        var settings = AppSettings()
        settings.allowDischargeInClamshell = false

        let (next, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings)
        XCTAssertTrue(next.isPausedForClamshell)
        XCTAssertEqual(directive, .pauseDischargeForClamshell)
    }

    func testHeatPauseAndResumeDuringCharging() {
        var state = CalibrationStateMachine.start(targetLimitPercent: 80, floorPercent: 15, holdMinutes: 0)
        var settings = AppSettings()
        settings.heatProtectionThresholdC = 35.0 // cutoff = 42.0, resume = 39.0

        var telemetry = BatteryTelemetry()
        telemetry.externalConnected = true
        telemetry.macOSPercent = 60
        telemetry.isCharging = true
        telemetry.tempTB0T = 42.5

        var directive: CalibrationStepDirective
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings)
        XCTAssertTrue(state.isPausedForHeat)
        XCTAssertEqual(directive, .pauseChargeForHeat)

        telemetry.tempTB0T = 38.5
        (state, directive) = CalibrationStateMachine.step(state: state, telemetry: telemetry, settings: settings)
        XCTAssertFalse(state.isPausedForHeat)
        XCTAssertEqual(directive, .charge)
    }
}
