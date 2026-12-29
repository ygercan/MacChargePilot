import XCTest
@testable import MacChargePilotCore

final class BatteryTelemetryTests: XCTestCase {
    func testHealthAndPowerCalculations() {
        var telemetry = BatteryTelemetry()
        telemetry.macOSPercent = 80
        telemetry.rawCurrentCapacityMAh = 4000
        telemetry.rawMaxCapacityMAh = 5000
        telemetry.designCapacityMAh = 6000
        telemetry.nominalCapacityMAh = 5400
        telemetry.voltageMV = 12000
        telemetry.amperageMA = 2500
        telemetry.externalConnected = true
        telemetry.isCharging = true
        telemetry.adapterVoltageMV = 20000
        telemetry.adapterCurrentMA = 3000

        XCTAssertEqual(telemetry.hardwarePercent, 80)
        XCTAssertEqual(telemetry.rawHealthPercent, 5000.0 / 6000.0 * 100.0, accuracy: 0.01)
        XCTAssertEqual(telemetry.nominalHealthPercent, 90.0, accuracy: 0.01)
        XCTAssertEqual(telemetry.batteryPowerWatts, 30.0, accuracy: 0.01)
        XCTAssertEqual(telemetry.estimatedAdapterInputWatts ?? 0, 60.0, accuracy: 0.01)
        XCTAssertFalse(telemetry.isAdapterInsufficient)
    }

    func testThreeCellTemperatureAveragingAndSpread() {
        var telemetry = BatteryTelemetry()
        telemetry.tempTB0T = 30.0
        telemetry.tempTB1T = 33.0
        telemetry.tempTB2T = -5.0 // Invalid sensor sentinel should be excluded

        XCTAssertEqual(telemetry.validCellTemperatures, [30.0, 33.0])
        XCTAssertEqual(telemetry.averageTempC ?? 0, 31.5, accuracy: 0.01)
        XCTAssertEqual(telemetry.cellTempSpreadC ?? 0, 3.0, accuracy: 0.01)
    }

    func testAdapterInsufficientAndTrulyFull() {
        var drainingOnAC = BatteryTelemetry()
        drainingOnAC.externalConnected = true
        drainingOnAC.isCharging = false
        drainingOnAC.voltageMV = 12000
        drainingOnAC.amperageMA = -500 // -6.0W
        XCTAssertTrue(drainingOnAC.isAdapterInsufficient)

        var settledFull = BatteryTelemetry()
        settledFull.macOSPercent = 100
        settledFull.isCharging = false
        settledFull.amperageMA = 20
        XCTAssertTrue(settledFull.isTrulyFull)

        settledFull.amperageMA = 200
        XCTAssertFalse(settledFull.isTrulyFull)
    }
}
