import Foundation
import IOKit.pwr_mgt

/// Manages `IOPMAssertion` sleep prevention with delayed stabilization release for Clamshell safety.
@MainActor
final class SleepAssertionService {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isHoldingAssertion: Bool = false
    private var releaseTask: Task<Void, Never>?

    func acquire(reason: String) {
        releaseTask?.cancel()
        releaseTask = nil
        guard !isHoldingAssertion else { return }

        var newID: IOPMAssertionID = 0
        let kr = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &newID
        )
        if kr == kIOReturnSuccess {
            assertionID = newID
            isHoldingAssertion = true
        }
    }

    func releaseImmediately() {
        releaseTask?.cancel()
        releaseTask = nil
        guard isHoldingAssertion else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHoldingAssertion = false
    }

    /// Releases the sleep assertion after a stabilization window so external displays stay awake on reconnect.
    func releaseAfterStabilization(delaySeconds: TimeInterval = 3.0) {
        guard isHoldingAssertion else { return }
        releaseTask?.cancel()
        releaseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0.0, delaySeconds) * 1_000_000_000))
                self?.releaseImmediately()
            } catch {
                // Cancelled because a new assertion or immediate release took over.
            }
        }
    }
}
