import CoreGraphics
import Foundation
import IOKit
import IOKit.ps
import MacChargePilotCore

private struct ReadOnlySMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
    var _pad: UInt16 = 0
}

private struct ReadOnlySMCPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

private struct ReadOnlySMCKeyInfoData {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var _pad0: UInt8 = 0
    var _pad1: UInt8 = 0
    var _pad2: UInt8 = 0
}

private struct ReadOnlySMCParamStruct {
    var key: UInt32 = 0
    var vers = ReadOnlySMCVersion()
    var pLimitData = ReadOnlySMCPLimitData()
    var keyInfo = ReadOnlySMCKeyInfoData()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var _pad: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    ) = (
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    )
}

/// Read-only AppleSmartBattery + AppleSMC telemetry reader with event-driven power notifications.
final class BatteryTelemetryReader {
    private var smcConnection: io_connect_t = 0
    private(set) var smcConnected: Bool = false
    private(set) var smcTotalKeys: UInt32 = 0

    private var runLoopSource: CFRunLoopSource?
    private static var powerChangedCallback: (() -> Void)?

    init() {
        openReadOnlySMC()
    }

    deinit {
        stopPowerSourceNotifications()
        if smcConnected && smcConnection != 0 {
            IOServiceClose(smcConnection)
        }
    }

    func startPowerSourceNotifications(onChange: @escaping () -> Void) {
        stopPowerSourceNotifications()
        Self.powerChangedCallback = onChange

        let sourceRef = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async {
                BatteryTelemetryReader.powerChangedCallback?()
            }
        }, nil)?.takeRetainedValue()

        if let sourceRef {
            CFRunLoopAddSource(CFRunLoopGetMain(), sourceRef, .commonModes)
            runLoopSource = sourceRef
        }
    }

    func stopPowerSourceNotifications() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        Self.powerChangedCallback = nil
    }

    func fetchTelemetry() -> BatteryTelemetry {
        var telemetry = BatteryTelemetry()
        telemetry.isLowPowerModeActive = ProcessInfo.processInfo.isLowPowerModeEnabled
        telemetry.isClamshellClosed = readClamshellClosed()
        telemetry.hasExternalDisplay = detectExternalDisplay()

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            var propRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = propRef?.takeRetainedValue() as? [String: Any] {
                populateBatteryProperties(into: &telemetry, from: dict)
            }
        }

        telemetry.smcConnected = smcConnected
        telemetry.smcTotalKeys = smcTotalKeys

        if smcConnected {
            if let t0 = readSMCFloat(key: "TB0T"), t0 > 0 && t0 < 120 { telemetry.tempTB0T = Double(t0) }
            if let t1 = readSMCFloat(key: "TB1T"), t1 > 0 && t1 < 120 { telemetry.tempTB1T = Double(t1) }
            if let t2 = readSMCFloat(key: "TB2T"), t2 > 0 && t2 < 120 { telemetry.tempTB2T = Double(t2) }
            if let sysW = readSMCFloat(key: "PSTR"), sysW > 0.5 && sysW < 250.0 {
                telemetry.systemPowerWatts = Double(sysW)
            }
        }

        return telemetry
    }

    private func populateBatteryProperties(into data: inout BatteryTelemetry, from dict: [String: Any]) {
        let bData = dict["BatteryData"] as? [String: Any] ?? [:]
        let chargerData = dict["ChargerData"] as? [String: Any] ?? [:]
        let adapterDetails = dict["AdapterDetails"] as? [String: Any] ?? [:]

        data.macOSPercent = dict["CurrentCapacity"] as? Int ?? (bData["CurrentCapacity"] as? Int ?? 0)
        data.rawCurrentCapacityMAh = dict["AppleRawCurrentCapacity"] as? Int
            ?? (bData["AppleRawCurrentCapacity"] as? Int ?? (bData["RemainingCapacity"] as? Int ?? 0))
        data.rawMaxCapacityMAh = dict["AppleRawMaxCapacity"] as? Int
            ?? (bData["AppleRawMaxCapacity"] as? Int ?? (bData["FullChargeCapacity"] as? Int ?? 0))
        data.designCapacityMAh = dict["DesignCapacity"] as? Int ?? (bData["DesignCapacity"] as? Int ?? 0)
        data.nominalCapacityMAh = dict["NominalChargeCapacity"] as? Int ?? (bData["NominalChargeCapacity"] as? Int ?? 0)

        data.cycleCount = dict["CycleCount"] as? Int ?? 0
        data.designCycleCount = dict["DesignCycleCount9C"] as? Int ?? 1000

        data.voltageMV = dict["Voltage"] as? Int ?? (dict["AppleRawBatteryVoltage"] as? Int ?? 0)
        data.amperageMA = dict["Amperage"] as? Int ?? (dict["InstantAmperage"] as? Int ?? 0)

        if let charging = dict["IsCharging"] as? Bool {
            data.isCharging = charging
        } else {
            data.isCharging = (chargerData["IsCharging"] as? Int == 1)
        }
        data.fullyCharged = dict["FullyCharged"] as? Bool ?? false
        data.externalConnected = dict["ExternalConnected"] as? Bool ?? false
        data.timeRemainingMinutes = dict["TimeRemaining"] as? Int ?? 0

        data.adapterName = adapterDetails["Name"] as? String
        data.adapterDescription = adapterDetails["Description"] as? String
        data.adapterWatts = adapterDetails["Watts"] as? Int
        data.adapterVoltageMV = adapterDetails["AdapterVoltage"] as? Int
        data.adapterCurrentMA = adapterDetails["Current"] as? Int

        data.deviceName = dict["DeviceName"] as? String
        data.serialNumber = dict["Serial"] as? String
    }

    private func readClamshellClosed() -> Bool {
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != 0 else { return false }
        defer { IOObjectRelease(rootDomain) }

        if let prop = IORegistryEntryCreateCFProperty(
            rootDomain,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? Bool {
            return prop
        }
        return false
    }

    private func detectExternalDisplay() -> Bool {
        var displayCount: UInt32 = 0
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(UInt32(displayIDs.count), &displayIDs, &displayCount) == .success else {
            return false
        }
        for idx in 0..<Int(displayCount) {
            if CGDisplayIsBuiltin(displayIDs[idx]) == 0 {
                return true
            }
        }
        return false
    }

    private func openReadOnlySMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS, conn != 0 else { return }
        smcConnection = conn
        smcConnected = true

        if let bytes = readSMCBytes(key: "#KEY", size: 4), bytes.count == 4 {
            smcTotalKeys = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
        }
    }

    private func fourCharCode(_ key: String) -> UInt32 {
        var value: UInt32 = 0
        for byte in key.utf8.prefix(4) {
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    private func readSMCBytes(key: String, size: Int) -> [UInt8]? {
        guard smcConnected, size > 0, size <= 32 else { return nil }
        var input = ReadOnlySMCParamStruct()
        var output = ReadOnlySMCParamStruct()
        input.key = fourCharCode(key)
        input.keyInfo.dataSize = UInt32(size)
        input.data8 = 5 // kSMCReadKey

        var outSize = MemoryLayout<ReadOnlySMCParamStruct>.stride
        let inSize = MemoryLayout<ReadOnlySMCParamStruct>.stride
        let kr = IOConnectCallStructMethod(smcConnection, 2, &input, inSize, &output, &outSize)
        guard kr == KERN_SUCCESS, output.result == 0 else { return nil }

        return withUnsafeBytes(of: output.bytes) { raw in
            Array(raw.prefix(size))
        }
    }

    private func readSMCFloat(key: String) -> Float? {
        guard let bytes = readSMCBytes(key: key, size: 4), bytes.count == 4 else { return nil }
        return bytes.withUnsafeBytes { raw in
            raw.loadUnaligned(as: Float.self)
        }
    }
}
