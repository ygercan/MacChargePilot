import Foundation
import ObjectiveC

/// Runtime wrapper around macOS private `PowerUI.framework` (`PowerUISmartChargeClient`).
/// Loaded dynamically at runtime so there is zero link-time dependency on private frameworks.
final class PowerUIService: @unchecked Sendable {
    static let shared = PowerUIService()

    private let queue = DispatchQueue(label: "com.ygercan.macchargepilot.powerui", qos: .utility)
    private var client: AnyObject?

    private typealias IsMCLSupportedFunc = @convention(c) (AnyObject, Selector) -> Bool
    private typealias IsMCLEnabledFunc = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias GetMCLLimitFunc = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8
    private typealias SetMCLLimitFunc = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias EnableMCLFunc = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias DisableMCLFunc = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias AvailLimitsFunc = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> NSArray?

    private init() {
        if let bundle = Bundle(path: "/System/Library/PrivateFrameworks/PowerUI.framework") {
            bundle.load()
        }
        if let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type {
            let allocSel = NSSelectorFromString("alloc")
            let initSel = NSSelectorFromString("initWithClientName:")
            if let allocated = cls.perform(allocSel)?.takeUnretainedValue() as? NSObject,
               allocated.responds(to: initSel) {
                self.client = allocated.perform(initSel, with: "MacChargePilot")?.takeUnretainedValue()
            }
        }
    }

    var isMCLSupported: Bool {
        guard let client else { return false }
        let sel = NSSelectorFromString("isMCLSupported")
        guard client.responds(to: sel), let imp = class_getMethodImplementation(type(of: client), sel) else {
            return false
        }
        let fn = unsafeBitCast(imp, to: IsMCLSupportedFunc.self)
        return fn(client, sel)
    }

    func availableLimits() -> [Int] {
        guard let client else { return [80, 85, 90, 100] }
        let sel = NSSelectorFromString("availableChargeLimitsWithError:")
        guard client.responds(to: sel), let imp = class_getMethodImplementation(type(of: client), sel) else {
            return [80, 85, 90, 100]
        }
        let fn = unsafeBitCast(imp, to: AvailLimitsFunc.self)
        var err: NSError?
        if let arr = fn(client, sel, &err) as? [NSNumber], !arr.isEmpty {
            var values = Set(arr.map(\.intValue))
            values.insert(100)
            return values.sorted()
        }
        return [80, 85, 90, 100]
    }

    func fetchState() async -> (supported: Bool, enabled: Bool, limit: Int) {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.isMCLSupported, let client = self.client else {
                    continuation.resume(returning: (false, false, 100))
                    return
                }

                let isEnabledSel = NSSelectorFromString("isMCLCurrentlyEnabled:")
                let getLimitSel = NSSelectorFromString("getMCLLimitWithError:")

                var enabled = false
                var limit = 100

                // On macOS 26.4–27, `MCLFeatureState` returns 0 (disabled) or 2 (inactive) and 1 when active.
                if client.responds(to: isEnabledSel),
                   let imp = class_getMethodImplementation(type(of: client), isEnabledSel) {
                    let fn = unsafeBitCast(imp, to: IsMCLEnabledFunc.self)
                    var err: NSError?
                    enabled = (fn(client, isEnabledSel, &err) == 1)
                }

                if client.responds(to: getLimitSel),
                   let imp = class_getMethodImplementation(type(of: client), getLimitSel) {
                    let fn = unsafeBitCast(imp, to: GetMCLLimitFunc.self)
                    var err: NSError?
                    limit = Int(fn(client, getLimitSel, &err))
                }

                continuation.resume(returning: (true, enabled, limit))
            }
        }
    }

    func applyChargeLimit(_ targetLimit: Int) async -> (Bool, String) {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.isMCLSupported, let client = self.client else {
                    continuation.resume(returning: (false, "Native PowerUI Charge Limit is unavailable on this Mac."))
                    return
                }

                let setLimitSel = NSSelectorFromString("setMCLLimit:error:")
                let enableSel = NSSelectorFromString("enableMCL:")
                let disableSel = NSSelectorFromString("disableMCL:")

                guard client.responds(to: setLimitSel),
                      client.responds(to: enableSel),
                      client.responds(to: disableSel),
                      let setImp = class_getMethodImplementation(type(of: client), setLimitSel),
                      let enableImp = class_getMethodImplementation(type(of: client), enableSel),
                      let disableImp = class_getMethodImplementation(type(of: client), disableSel) else {
                    continuation.resume(returning: (false, "Required PowerUI charge-limit selectors are missing."))
                    return
                }

                let setFn = unsafeBitCast(setImp, to: SetMCLLimitFunc.self)
                let enableFn = unsafeBitCast(enableImp, to: EnableMCLFunc.self)
                let disableFn = unsafeBitCast(disableImp, to: DisableMCLFunc.self)
                var err: NSError?

                if targetLimit >= 100 {
                    let disabled = disableFn(client, disableSel, &err)
                    let setFull = setFn(client, setLimitSel, 100, &err)
                    let ok = disabled && setFull
                    let msg = ok
                        ? "Native charge limit disabled (100%)."
                        : (err?.localizedDescription ?? "Could not disable native charge limit.")
                    continuation.resume(returning: (ok, msg))
                } else {
                    let clamped = UInt8(max(80, min(95, targetLimit)))
                    let okSet = setFn(client, setLimitSel, clamped, &err)
                    let okEnable = enableFn(client, enableSel, &err)
                    let ok = okSet && okEnable
                    let msg = ok
                        ? "Native charge limit set to \(clamped)%."
                        : (err?.localizedDescription ?? "Could not apply native charge limit.")
                    continuation.resume(returning: (ok, msg))
                }
            }
        }
    }
}
