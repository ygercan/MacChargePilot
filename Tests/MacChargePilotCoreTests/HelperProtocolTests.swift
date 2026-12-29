import XCTest
@testable import MacChargePilotCore

final class HelperProtocolTests: XCTestCase {
    func testSMCWhitelistSecurity() {
        XCTAssertTrue(SMCKeyWhitelist.isAuthorizedWrite(key: "CHTE", byteCount: 4))
        XCTAssertTrue(SMCKeyWhitelist.isAuthorizedWrite(key: "CH0B", byteCount: 1))
        XCTAssertTrue(SMCKeyWhitelist.isAuthorizedWrite(key: "CH0C", byteCount: 1))
        XCTAssertTrue(SMCKeyWhitelist.isAuthorizedWrite(key: "CHIE", byteCount: 1))
        XCTAssertTrue(SMCKeyWhitelist.isAuthorizedWrite(key: "ACLC", byteCount: 1))

        // Reject wrong byte count and non-whitelisted keys.
        XCTAssertFalse(SMCKeyWhitelist.isAuthorizedWrite(key: "CHTE", byteCount: 1))
        XCTAssertFalse(SMCKeyWhitelist.isAuthorizedWrite(key: "F0Tg", byteCount: 2))
        XCTAssertFalse(SMCKeyWhitelist.isAuthorizedWrite(key: "CH0B", byteCount: 4))
    }

    func testCommandRoundTripAndSafetyClamping() {
        let commands: [HelperCommand] = [
            .ping,
            .capabilities,
            .status,
            .stopCharge,
            .startCharge,
            .dischargeStart(safetyFloor: 15),
            .dischargeStop,
            .heartbeat,
            .setLED(.green),
            .setLED(.off),
            .setLowPower(true),
            .setAutoLowPower(false),
            .getLowPower,
            .reset
        ]

        for cmd in commands {
            XCTAssertEqual(HelperCommand.parse(cmd.wireLine), cmd)
        }

        XCTAssertEqual(HelperCommand.parse("DISCHARGE_START 2"), .dischargeStart(safetyFloor: AppSettings.minSafetyFloor))
        XCTAssertNil(HelperCommand.parse("SET_LED purple"))
        XCTAssertNil(HelperCommand.parse("EXEC rm -rf /"))
    }

    func testCapabilitiesAndStatusParsers() {
        let caps = HelperHardwareCapabilities(
            supportsCHTE: true,
            supportsCH0B: false,
            supportsCH0C: false,
            supportsCHIE: true,
            supportsACLC: true,
            isHelperConnected: true
        )
        let formatted = HelperCapabilitiesParser.format(caps)
        XCTAssertEqual(HelperCapabilitiesParser.parse(formatted), caps)

        let status = HelperStatusResponse(inhibited: true, adapterCut: false, lowPower: true)
        let statusLine = HelperStatusParser.format(status)
        XCTAssertEqual(HelperStatusParser.parse(statusLine), status)
    }
}
