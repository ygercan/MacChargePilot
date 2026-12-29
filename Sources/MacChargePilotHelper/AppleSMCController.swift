import Foundation
import IOKit
import MacChargePilotCore

private let kSMCHandleYPCEvent: UInt32 = 2

private let kSMCReadKey: UInt8 = 5
private let kSMCWriteKey: UInt8 = 6
private let kSMCGetKeyInfo: UInt8 = 9
private let kSMCSuccess: UInt8 = 0
private let kSMCKeyNotFound: UInt8 = 0x84

/// Strict 80-byte AppleSMC binary structure matching AppleSilicon `AppleSMC` user client ABI.
struct SMCVersion {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
    var _pad: UInt16 = 0
}

struct SMCPLimitData {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

struct SMCKeyInfoData {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var _pad0: UInt8 = 0
    var _pad1: UInt8 = 0
    var _pad2: UInt8 = 0
}

struct SMCParamStruct {
    var key: UInt32 = 0
    var vers = SMCVersion()
    var pLimitData = SMCPLimitData()
    var keyInfo = SMCKeyInfoData()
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

enum SMCWriteError: Error, CustomStringConvertible {
    case connectionClosed
    case unauthorizedKey(String)
    case invalidByteLength(key: String, count: Int)
    case keyUnavailable(String)
    case notPrivileged(String)
    case machError(kern_return_t)
    case smcFailure(UInt8)
    case verificationMismatch(key: String, expected: [UInt8], readBack: [UInt8])

    var description: String {
        switch self {
        case .connectionClosed: return "AppleSMC connection is closed."
        case .unauthorizedKey(let key): return "Refused write to non-whitelisted SMC key '\(key)'."
        case .invalidByteLength(let key, let count): return "Invalid byte count \(count) for SMC key '\(key)'."
        case .keyUnavailable(let key): return "SMC key '\(key)' is not present or has zero size."
        case .notPrivileged(let key): return "SMC key '\(key)' is gated by macOS firmware/entitlement."
        case .machError(let kr): return String(format: "IOConnectCallStructMethod failed: 0x%08x", kr)
        case .smcFailure(let code): return "SMC write returned error code \(code)."
        case .verificationMismatch(let key, let exp, let got):
            return "Read-back mismatch for \(key): expected \(exp), got \(got)."
        }
    }
}

struct SMCKeyMetadata {
    let dataType: String
    let dataSize: Int
    let attributes: UInt8
}

/// Low-level AppleSMC controller restricted strictly to `SMCKeyWhitelist`.
final class AppleSMCController {
    private var connection: io_connect_t = 0
    private(set) var isOpen: Bool = false
    private(set) var totalKeys: UInt32 = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        let kr = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard kr == KERN_SUCCESS, connection != 0 else { return nil }
        isOpen = true

        if let count = readUInt32(key: "#KEY") {
            totalKeys = count
        }
    }

    deinit {
        close()
    }

    func close() {
        if isOpen && connection != 0 {
            IOServiceClose(connection)
            connection = 0
            isOpen = false
        }
    }

    private func fourCharCode(_ str: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in str.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private func fourCharCodeToString(_ code: UInt32) -> String {
        let scalars: [UnicodeScalar] = [
            UnicodeScalar((code >> 24) & 0xFF) ?? " ",
            UnicodeScalar((code >> 16) & 0xFF) ?? " ",
            UnicodeScalar((code >> 8) & 0xFF) ?? " ",
            UnicodeScalar(code & 0xFF) ?? " "
        ]
        return String(scalars.map(Character.init))
    }

    private func callSMC(input: inout SMCParamStruct, output: inout SMCParamStruct) -> kern_return_t {
        guard isOpen else { return KERN_FAILURE }
        var outSize = MemoryLayout<SMCParamStruct>.stride
        let inSize = MemoryLayout<SMCParamStruct>.stride
        return IOConnectCallStructMethod(connection, kSMCHandleYPCEvent, &input, inSize, &output, &outSize)
    }

    func getKeyInfo(key: String) -> Result<SMCKeyMetadata, SMCWriteError> {
        guard isOpen else { return .failure(.connectionClosed) }
        var input = SMCParamStruct()
        var output = SMCParamStruct()
        input.key = fourCharCode(key)
        input.data8 = kSMCGetKeyInfo

        let kr = callSMC(input: &input, output: &output)
        if kr == kIOReturnNotPrivileged {
            return .failure(.notPrivileged(key))
        }
        guard kr == KERN_SUCCESS else {
            return .failure(.machError(kr))
        }
        if output.result == kSMCKeyNotFound || output.keyInfo.dataSize == 0 {
            return .failure(.keyUnavailable(key))
        }
        guard output.result == kSMCSuccess else {
            return .failure(.smcFailure(output.result))
        }
        return .success(SMCKeyMetadata(
            dataType: fourCharCodeToString(output.keyInfo.dataType),
            dataSize: Int(output.keyInfo.dataSize),
            attributes: output.keyInfo.dataAttributes
        ))
    }

    func readBytes(key: String, size: Int) -> [UInt8]? {
        guard isOpen, size > 0, size <= 32 else { return nil }
        var input = SMCParamStruct()
        var output = SMCParamStruct()
        input.key = fourCharCode(key)
        input.keyInfo.dataSize = UInt32(size)
        input.data8 = kSMCReadKey

        let kr = callSMC(input: &input, output: &output)
        guard kr == KERN_SUCCESS, output.result == kSMCSuccess else { return nil }

        return withUnsafeBytes(of: output.bytes) { raw in
            Array(raw.prefix(size))
        }
    }

    func readUInt32(key: String) -> UInt32? {
        guard let bytes = readBytes(key: key, size: 4), bytes.count == 4 else { return nil }
        return (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
    }

    func writeBytes(key: String, bytes: [UInt8]) -> Result<Void, SMCWriteError> {
        guard isOpen else { return .failure(.connectionClosed) }
        guard let def = SMCKeyWhitelist.definition(for: key) else {
            return .failure(.unauthorizedKey(key))
        }
        guard bytes.count == def.dataSize else {
            return .failure(.invalidByteLength(key: key, count: bytes.count))
        }

        // Apple Silicon SMC requires querying full `SMCKeyInfoData` before every write.
        var infoInput = SMCParamStruct()
        var infoOutput = SMCParamStruct()
        infoInput.key = fourCharCode(key)
        infoInput.data8 = kSMCGetKeyInfo
        let krInfo = callSMC(input: &infoInput, output: &infoOutput)
        if krInfo == kIOReturnNotPrivileged {
            return .failure(.notPrivileged(key))
        }
        guard krInfo == KERN_SUCCESS else {
            return .failure(.machError(krInfo))
        }
        if infoOutput.result == kSMCKeyNotFound || infoOutput.keyInfo.dataSize == 0 {
            return .failure(.keyUnavailable(key))
        }
        guard infoOutput.result == kSMCSuccess else {
            return .failure(.smcFailure(infoOutput.result))
        }

        var input = SMCParamStruct()
        var output = SMCParamStruct()
        input.key = fourCharCode(key)
        input.keyInfo = infoOutput.keyInfo
        input.keyInfo.dataSize = UInt32(bytes.count)
        input.data8 = kSMCWriteKey

        withUnsafeMutableBytes(of: &input.bytes) { dest in
            for idx in 0..<bytes.count {
                dest[idx] = bytes[idx]
            }
        }

        let kr = callSMC(input: &input, output: &output)
        if kr == kIOReturnNotPrivileged {
            return .failure(.notPrivileged(key))
        }
        guard kr == KERN_SUCCESS else {
            return .failure(.machError(kr))
        }
        if output.result == kSMCKeyNotFound {
            return .failure(.keyUnavailable(key))
        }
        guard output.result == kSMCSuccess else {
            return .failure(.smcFailure(output.result))
        }

        // Read-back verification (skip ACLC because hardware dynamically updates the LED).
        if key != "ACLC", let readBack = readBytes(key: key, size: bytes.count) {
            if readBack != bytes {
                return .failure(.verificationMismatch(key: key, expected: bytes, readBack: readBack))
            }
        }

        return .success(())
    }

    /// Probes which SMC charge/indicator keys exist and are readable with non-zero size.
    func probeCapabilities() -> HelperHardwareCapabilities {
        func isKeyUsable(_ def: SMCKeyDefinition) -> Bool {
            guard case .success(let meta) = getKeyInfo(key: def.key), meta.dataSize == def.dataSize else {
                return false
            }
            return readBytes(key: def.key, size: def.dataSize) != nil
        }

        return HelperHardwareCapabilities(
            supportsCHTE: isKeyUsable(SMCKeyWhitelist.chte),
            supportsCH0B: isKeyUsable(SMCKeyWhitelist.ch0b),
            supportsCH0C: isKeyUsable(SMCKeyWhitelist.ch0c),
            supportsCHIE: isKeyUsable(SMCKeyWhitelist.chie),
            supportsACLC: isKeyUsable(SMCKeyWhitelist.aclc),
            isHelperConnected: true
        )
    }

    func isAnyChargeKeyInhibited() -> Bool {
        for def in SMCKeyWhitelist.chargeInhibitKeys {
            if let bytes = readBytes(key: def.key, size: def.dataSize), bytes == def.engageBytes {
                return true
            }
        }
        return false
    }

    func isAdapterCutActive() -> Bool {
        if let bytes = readBytes(key: SMCKeyWhitelist.chie.key, size: 1), bytes == [0x08] {
            return true
        }
        return false
    }

    func stopCharging() -> Bool {
        var successCount = 0
        for def in SMCKeyWhitelist.chargeInhibitKeys {
            if case .success = writeBytes(key: def.key, bytes: def.engageBytes) {
                successCount += 1
            }
        }
        return successCount > 0
    }

    func startCharging() -> Bool {
        var anyAttemptedOrSucceeded = false
        for def in SMCKeyWhitelist.chargeInhibitKeys {
            switch writeBytes(key: def.key, bytes: def.restoreBytes) {
            case .success:
                anyAttemptedOrSucceeded = true
            case .failure(.keyUnavailable), .failure(.notPrivileged):
                continue
            case .failure:
                return false
            }
        }
        return anyAttemptedOrSucceeded || true
    }

    func setAdapterCut(_ cut: Bool) -> Bool {
        let target = cut ? SMCKeyWhitelist.chie.engageBytes : SMCKeyWhitelist.chie.restoreBytes
        if case .success = writeBytes(key: SMCKeyWhitelist.chie.key, bytes: target) {
            return true
        }
        return false
    }

    func setMagSafeLED(_ mode: MagSafeLEDMode) -> Bool {
        if case .success = writeBytes(key: SMCKeyWhitelist.aclc.key, bytes: [mode.smcByte]) {
            return true
        }
        return false
    }

    func resetAllSafeDefaults() -> Bool {
        var ok = true
        for def in SMCKeyWhitelist.chargeInhibitKeys {
            if case .failure(let err) = writeBytes(key: def.key, bytes: def.restoreBytes) {
                if case .keyUnavailable = err { continue }
                if case .notPrivileged = err { continue }
                ok = false
            }
        }
        if case .failure(let err) = writeBytes(key: SMCKeyWhitelist.chie.key, bytes: SMCKeyWhitelist.chie.restoreBytes) {
            if case .keyUnavailable = err {
                // ignore
            } else {
                ok = false
            }
        }
        _ = setMagSafeLED(.auto)
        return ok
    }

    /// Reads current battery percentage directly from IOKit for the daemon's independent watchdog.
    func readLiveBatteryPercent() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var propRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propRef, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let dict = propRef?.takeRetainedValue() as? [String: Any] else {
            return nil
        }

        if let pct = dict["CurrentCapacity"] as? Int {
            return pct
        }
        if let bData = dict["BatteryData"] as? [String: Any], let pct = bData["CurrentCapacity"] as? Int {
            return pct
        }
        return nil
    }
}
