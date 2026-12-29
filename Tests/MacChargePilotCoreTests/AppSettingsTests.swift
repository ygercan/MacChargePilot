import XCTest
@testable import MacChargePilotCore

final class AppSettingsTests: XCTestCase {
    func testManifestoSafeDefaults() {
        let settings = AppSettings()
        XCTAssertTrue(settings.isChargeLimitingEnabled)
        XCTAssertEqual(settings.chargeLimitPercent, 80)
        XCTAssertFalse(settings.allowDischargeInClamshell)
        XCTAssertFalse(settings.allowAdapterModeOnGatedFirmware)
        XCTAssertFalse(settings.automaticUpdateChecksEnabled)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        XCTAssertFalse(settings.topUpShortcutEnabled)
        XCTAssertFalse(settings.lowPowerShortcutEnabled)
        XCTAssertTrue(settings.topUpShortcut.isValid)
        XCTAssertTrue(settings.lowPowerShortcut.isValid)
    }

    func testClampingEnforcesSafeBounds() {
        var settings = AppSettings()
        settings.chargeLimitPercent = 5
        settings.sailingMarginPercent = 99
        settings.heatProtectionThresholdC = 10.0
        settings.dischargeSafetyFloorPercent = 2
        settings.calibrationHoldMinutes = 500
        settings.autoLowPowerBelowBatteryPercent = 2
        settings.lowBatteryAlertThresholds = [80, 10, 10, 0]
        settings.topUpShortcut = GlobalHotkey(keyCode: 17, carbonModifiers: GlobalHotkey.cmdKeyMask, displayString: "⌘T")

        let clamped = settings.clamped()
        XCTAssertEqual(clamped.chargeLimitPercent, AppSettings.minChargeLimit)
        XCTAssertEqual(clamped.sailingMarginPercent, AppSettings.maxSailingMargin)
        XCTAssertEqual(clamped.heatProtectionThresholdC, AppSettings.minHeatThresholdC)
        XCTAssertEqual(clamped.dischargeSafetyFloorPercent, AppSettings.minSafetyFloor)
        XCTAssertEqual(clamped.calibrationHoldMinutes, AppSettings.maxCalibrationHoldMinutes)
        XCTAssertEqual(clamped.autoLowPowerBelowBatteryPercent, AppSettings.minAutoLPMThreshold)
        XCTAssertEqual(clamped.lowBatteryAlertThresholds, [50, 10, 1])
        XCTAssertEqual(clamped.topUpShortcut, .defaultTopUp)
    }

    func testGlobalHotkeyValidationRequiresTwoModifiersAndNonModifierKey() {
        let oneMod = GlobalHotkey(keyCode: 17, carbonModifiers: GlobalHotkey.cmdKeyMask, displayString: "⌘T")
        XCTAssertFalse(oneMod.isValid)

        let modifierOnlyKey = GlobalHotkey(
            keyCode: 55,
            carbonModifiers: GlobalHotkey.cmdKeyMask | GlobalHotkey.optionKeyMask,
            displayString: "⌘⌥"
        )
        XCTAssertFalse(modifierOnlyKey.isValid)

        let valid = GlobalHotkey(
            keyCode: 17,
            carbonModifiers: GlobalHotkey.controlKeyMask | GlobalHotkey.optionKeyMask,
            displayString: "⌃⌥T"
        )
        XCTAssertTrue(valid.isValid)
    }

    func testUserDefaultsRoundTrip() throws {
        let suiteName = "com.ygercan.macchargepilot.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var original = AppSettings()
        original.chargeLimitPercent = 75
        original.sailingMarginPercent = 8
        original.menuBarDisplayMode = .percentageAndWatts
        original.sleepBehavior = .disableSleepUntilLimit
        original.save(to: defaults)

        let loaded = AppSettings.load(from: defaults)
        XCTAssertEqual(loaded, original)
    }
}
