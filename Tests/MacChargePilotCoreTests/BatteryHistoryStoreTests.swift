import XCTest
@testable import MacChargePilotCore

final class BatteryHistoryStoreTests: XCTestCase {
    func testDailyUpsertAndSessionThrottling() throws {
        var snapshot = BatteryHistorySnapshot()
        let baseDate = Date(timeIntervalSince1970: 1_790_000_000)

        var t1 = BatteryTelemetry()
        t1.macOSPercent = 75
        t1.rawMaxCapacityMAh = 5400
        t1.designCapacityMAh = 6000
        t1.cycleCount = 120
        t1.voltageMV = 12000
        t1.amperageMA = 1000
        t1.tempTB0T = 30.0

        snapshot.record(telemetry: t1, now: baseDate)
        XCTAssertEqual(snapshot.dailyHealth.count, 1)
        XCTAssertEqual(snapshot.sessionPoints.count, 1)

        // 20 seconds later: daily record updates in place, session point throttled.
        var t2 = t1
        t2.rawMaxCapacityMAh = 5380
        t2.macOSPercent = 76
        snapshot.record(telemetry: t2, now: baseDate.addingTimeInterval(20))
        XCTAssertEqual(snapshot.dailyHealth.count, 1)
        XCTAssertEqual(snapshot.dailyHealth[0].rawMaxCapacityMAh, 5380)
        XCTAssertEqual(snapshot.sessionPoints.count, 1)

        // 65 seconds later: new session point recorded.
        snapshot.record(telemetry: t2, now: baseDate.addingTimeInterval(65))
        XCTAssertEqual(snapshot.sessionPoints.count, 2)

        // JSON export/decode round-trip.
        let data = try snapshot.exportJSON()
        let decoded = try BatteryHistorySnapshot.decode(from: data)
        XCTAssertEqual(decoded.dailyHealth.count, 1)
        XCTAssertEqual(decoded.sessionPoints.count, 2)
        XCTAssertEqual(decoded.dailyHealth[0].cycleCount, 120)
    }

    func testSessionRingBufferCap() {
        var snapshot = BatteryHistorySnapshot()
        let start = Date(timeIntervalSince1970: 1_790_000_000)

        var t = BatteryTelemetry()
        t.macOSPercent = 80
        for i in 0..<(BatteryHistorySnapshot.maxSessionPoints + 25) {
            snapshot.record(telemetry: t, now: start.addingTimeInterval(Double(i) * 65.0))
        }

        XCTAssertEqual(snapshot.sessionPoints.count, BatteryHistorySnapshot.maxSessionPoints)
    }
}
