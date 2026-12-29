import Combine
import Foundation
import MacChargePilotCore

/// Central `@MainActor` coordinator uniting telemetry, `ChargeEngine`, `PowerUIService`, `HelperClient`, and UI.
@MainActor
final class ChargePilotCoordinator: ObservableObject {
    @Published var settings: AppSettings {
        didSet {
            guard !isApplyingInternalSetting else { return }
            let normalized = settings.clamped()
            if normalized != settings {
                isApplyingInternalSetting = true
                settings = normalized
                isApplyingInternalSetting = false
            }
            settings.save()
            hotkeyService.update(settings: settings)
            if oldValue.autoLowPowerOnUnplug != settings.autoLowPowerOnUnplug {
                syncAutoLowPowerProfile()
            }
            if oldValue.automaticUpdateChecksEnabled != settings.automaticUpdateChecksEnabled,
               settings.automaticUpdateChecksEnabled {
                updateChecker.performAutomaticCheckIfNeeded(isEnabled: true)
            }
            Task { await refreshNow(forceProbeHelper: false) }
        }
    }

    @Published private(set) var telemetry: BatteryTelemetry = BatteryTelemetry()
    @Published private(set) var capabilities: HelperHardwareCapabilities = .disconnected
    @Published private(set) var activeBackend: ActiveChargeBackend = .readOnly
    @Published private(set) var engineState: ChargeEngineState = ChargeEngineState()
    @Published private(set) var lastDirective: ChargeDirective = ChargeDirective(
        mode: .onBattery,
        hardwareAction: .none,
        statusSummary: "Initializing…"
    )
    @Published private(set) var history: BatteryHistorySnapshot
    @Published private(set) var topEnergyApps: [AppEnergyConsumer] = []

    @Published private(set) var powerUISupported: Bool = false
    @Published private(set) var powerUIEnabled: Bool = false
    @Published private(set) var powerUILimit: Int = 100
    @Published private(set) var powerUIAvailableLimits: [Int] = [80, 85, 90, 100]

    @Published private(set) var isInstallingHelper: Bool = false
    @Published var helperActionMessage: String? = nil
    @Published var isPopoverOpen: Bool = false {
        didSet {
            if isPopoverOpen {
                Task { await refreshNow(forceProbeHelper: true) }
            } else if !isHealthTabVisible {
                energyInspector.reset()
                topEnergyApps = []
            }
            rescheduleTimer()
        }
    }
    @Published var isHealthTabVisible: Bool = false {
        didSet {
            if isHealthTabVisible {
                Task { await refreshNow(forceProbeHelper: false) }
            } else if !isPopoverOpen {
                energyInspector.reset()
                topEnergyApps = []
            }
            rescheduleTimer()
        }
    }

    let launchAtLoginService = LaunchAtLoginService()
    let updateChecker = GitHubUpdateChecker()
    let alertController = AlertBannerController()

    private let telemetryReader = BatteryTelemetryReader()
    private let powerUIService = PowerUIService.shared
    private let helperClient = HelperClient.shared
    private let sleepAssertion = SleepAssertionService()
    private let lifecycleObserver = SystemLifecycleObserver()
    private let energyInspector = EnergyInspectorService()
    private let hotkeyService = GlobalHotkeyService()

    private var tickTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var isApplyingInternalSetting = false
    private var isStarted = false
    private var isRefreshing = false

    private var lastAppliedHardwareAction: HardwareAction?
    private var lastAppliedLED: MagSafeLEDMode?
    private var lastAppliedPowerUILimit: Int?
    private var lastExternalConnected: Bool?
    private var triggeredLowBatteryThresholds: Set<Int> = []
    private var lastHistorySave = Date.distantPast
    private var autoLowPowerThresholdEngaged = false

    init() {
        self.settings = AppSettings.load()
        self.history = HistoryPersistence.load()
        self.powerUISupported = powerUIService.isMCLSupported
        self.powerUIAvailableLimits = powerUIService.availableLimits()
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        hotkeyService.onTopUpTriggered = { [weak self] in
            self?.toggleTopUp()
        }
        hotkeyService.onLowPowerTriggered = { [weak self] in
            self?.toggleLowPowerMode()
        }
        hotkeyService.update(settings: settings)

        lifecycleObserver.onWillSleep = { [weak self] in
            self?.handleWillSleep()
        }
        lifecycleObserver.onDidWake = { [weak self] in
            self?.handleDidWake()
        }
        lifecycleObserver.onWillPowerOff = { [weak self] in
            self?.emergencyCleanup()
        }
        lifecycleObserver.onDisplayConfigurationChanged = { [weak self] in
            guard let self else { return }
            Task { await self.refreshNow(forceProbeHelper: false) }
        }
        lifecycleObserver.onSignalTerminate = { [weak self] in
            self?.emergencyCleanup()
        }
        lifecycleObserver.start()

        telemetryReader.startPowerSourceNotifications { [weak self] in
            guard let self else { return }
            Task { await self.refreshNow(forceProbeHelper: false) }
        }

        Task {
            await refreshNow(forceProbeHelper: true)
            if settings.autoLowPowerOnUnplug && capabilities.isHelperConnected {
                _ = await helperClient.setAutoLowPowerProfile(true)
            }
            updateChecker.performAutomaticCheckIfNeeded(isEnabled: settings.automaticUpdateChecksEnabled)
        }

        rescheduleTimer()
        startHeartbeatLoop()
    }

    func stop() {
        tickTask?.cancel()
        tickTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        telemetryReader.stopPowerSourceNotifications()
        lifecycleObserver.stop()
        hotkeyService.unregisterAll()
    }

    /// Fail-safe recovery on termination, signals, and power-off (Manifesto v1.1 §4.3).
    func emergencyCleanup() {
        if lastAppliedHardwareAction == .cutAdapterForDischarge || capabilities.supportsCHIE {
            helperClient.stopDischargeSync()
            lastAppliedHardwareAction = .none
        }
        sleepAssertion.releaseImmediately()
    }

    private func handleWillSleep() {
        // Always stop CHIE adapter cut before sleep so the Mac never sleeps cut off from AC.
        if lastAppliedHardwareAction == .cutAdapterForDischarge {
            helperClient.stopDischargeSync()
            lastAppliedHardwareAction = .none
        }
        sleepAssertion.releaseImmediately()

        if capabilities.isHelperConnected {
            if settings.magSafeLEDOffDuringSleep && capabilities.supportsACLC {
                Task { _ = await helperClient.setLED(.off) }
            }
            if settings.sleepBehavior == .restoreNormalCharging && capabilities.hasDirectChargeInhibitKey {
                Task { _ = await helperClient.startCharging() }
            }
        }
    }

    private func handleDidWake() {
        lastAppliedHardwareAction = nil
        lastAppliedLED = nil
        Task { await refreshNow(forceProbeHelper: true) }
    }

    // MARK: - Refresh & Evaluation Loop

    private func rescheduleTimer() {
        tickTask?.cancel()
        guard isStarted else { return }

        let intervalSeconds: Double
        if isPopoverOpen || isHealthTabVisible {
            intervalSeconds = 2.0
        } else if lastDirective.hardwareAction == .cutAdapterForDischarge || engineState.calibration.isActive {
            intervalSeconds = 5.0
        } else {
            intervalSeconds = 12.0
        }

        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: UInt64(intervalSeconds * 1_000_000_000))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                await self.refreshNow(forceProbeHelper: false)
            }
        }
    }

    private func startHeartbeatLoop() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                if self.lastDirective.hardwareAction == .cutAdapterForDischarge && self.capabilities.isHelperConnected {
                    _ = await self.helperClient.sendHeartbeat()
                }
            }
        }
    }

    func refreshNow(forceProbeHelper: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let snapshot = telemetryReader.fetchTelemetry()
        let prevExternal = lastExternalConnected
        telemetry = snapshot
        lastExternalConnected = snapshot.externalConnected

        if forceProbeHelper || !capabilities.isHelperConnected {
            let newCaps = await helperClient.fetchCapabilities()
            if newCaps != capabilities {
                capabilities = newCaps
                lastAppliedHardwareAction = nil
                lastAppliedLED = nil
            }
        }

        let pui = await powerUIService.fetchState()
        powerUISupported = pui.supported
        powerUIEnabled = pui.enabled
        powerUILimit = pui.limit

        let resolvedBackend = ActiveChargeBackend.resolve(
            capabilities: capabilities,
            powerUISupported: powerUISupported
        )
        activeBackend = resolvedBackend

        let previousMode = lastDirective.mode
        let (nextState, directive) = ChargeEngine.evaluate(
            telemetry: snapshot,
            settings: settings,
            capabilities: capabilities,
            powerUISupported: powerUISupported,
            powerUIEnabled: powerUIEnabled,
            powerUILimit: powerUILimit,
            state: engineState
        )
        engineState = nextState
        lastDirective = directive

        if directive.calibrationCompletedNow {
            isApplyingInternalSetting = true
            settings.lastCalibrationCompletedAt = Date()
            settings.save()
            isApplyingInternalSetting = false
            alertController.post(
                key: "calibration-done",
                title: "Battery Calibration Complete",
                message: "Your MacBook is back at \(settings.chargeLimitPercent)% on AC power.",
                severity: .info,
                style: settings.alertStyle,
                cooldownSeconds: 60
            )
        }

        await applyDirective(directive)
        evaluateAlerts(prevExternal: prevExternal, previousMode: previousMode, snapshot: snapshot, directive: directive)
        evaluateThresholdLowPower(snapshot: snapshot)

        history.record(telemetry: snapshot)
        if Date().timeIntervalSince(lastHistorySave) >= 300 || history.dailyHealth.count == 1 {
            HistoryPersistence.save(history)
            lastHistorySave = Date()
        }

        if isPopoverOpen || isHealthTabVisible {
            topEnergyApps = energyInspector.sampleTopConsumers(
                includeBackground: settings.includeBackgroundEnergyProcesses
            )
        }

        if previousMode != directive.mode {
            rescheduleTimer()
        }
    }

    private func applyDirective(_ directive: ChargeDirective) async {
        // 1. Coordinate Sleep Assertion ordering BEFORE cutting adapter (Clamshell/Dock safety).
        let needsAssertion = directive.preventSystemSleep || directive.hardwareAction == .cutAdapterForDischarge
        if needsAssertion {
            sleepAssertion.acquire(reason: "MacChargePilot: \(directive.mode.badgeTitle)")
        }

        // 2. Apply PowerUI native state when needed.
        if directive.shouldDisablePowerUIMCL && powerUIEnabled {
            _ = await powerUIService.applyChargeLimit(100)
            lastAppliedPowerUILimit = 100
        } else if let desiredLimit = directive.desiredPowerUILimit,
                  desiredLimit != lastAppliedPowerUILimit || (desiredLimit < 100 && (!powerUIEnabled || powerUILimit != desiredLimit)) {
            _ = await powerUIService.applyChargeLimit(desiredLimit)
            lastAppliedPowerUILimit = desiredLimit
        }

        // 3. Apply privileged SMC / CHIE hardware action strictly through helper daemon.
        if capabilities.isHelperConnected && directive.hardwareAction != lastAppliedHardwareAction {
            switch directive.hardwareAction {
            case .cutAdapterForDischarge:
                if capabilities.supportsCHIE {
                    let ok = await helperClient.startDischarge(safetyFloor: settings.dischargeSafetyFloorPercent)
                    if ok {
                        lastAppliedHardwareAction = .cutAdapterForDischarge
                    }
                }
            case .inhibitCharging:
                if lastAppliedHardwareAction == .cutAdapterForDischarge {
                    _ = await helperClient.stopDischarge()
                }
                if capabilities.hasDirectChargeInhibitKey {
                    _ = await helperClient.stopCharging()
                }
                lastAppliedHardwareAction = .inhibitCharging
            case .allowCharging:
                if lastAppliedHardwareAction == .cutAdapterForDischarge {
                    _ = await helperClient.stopDischarge()
                }
                if capabilities.hasDirectChargeInhibitKey {
                    _ = await helperClient.startCharging()
                }
                lastAppliedHardwareAction = .allowCharging
            case .none:
                if lastAppliedHardwareAction == .cutAdapterForDischarge {
                    _ = await helperClient.stopDischarge()
                }
                lastAppliedHardwareAction = .none
            }
        }

        // 4. Release sleep assertion with 3s stabilization window after stopping adapter cut.
        if !needsAssertion {
            if lastDirective.hardwareAction != .cutAdapterForDischarge && sleepAssertion.isHoldingAssertion {
                sleepAssertion.releaseAfterStabilization(delaySeconds: 3.0)
            }
        }

        // 5. Sync MagSafe 3 LED when enabled and changed.
        if capabilities.isHelperConnected,
           capabilities.supportsACLC,
           settings.magSafeLEDSyncEnabled,
           let led = directive.magSafeLED,
           led != lastAppliedLED {
            _ = await helperClient.setLED(led)
            lastAppliedLED = led
        }
    }

    private func evaluateAlerts(
        prevExternal: Bool?,
        previousMode: ChargeMode,
        snapshot: BatteryTelemetry,
        directive: ChargeDirective
    ) {
        let style = settings.alertStyle
        guard style != .off else { return }

        if let prevExternal, prevExternal && !snapshot.externalConnected && settings.unplugAlertEnabled {
            alertController.post(
                key: "power-unplugged",
                title: "Power Adapter Disconnected",
                message: "Now running on battery (\(snapshot.macOSPercent)%).",
                severity: .warning,
                style: style,
                cooldownSeconds: 15
            )
        }

        if snapshot.externalConnected {
            triggeredLowBatteryThresholds.removeAll()
        } else {
            let pct = snapshot.effectivePercent(useHardware: settings.useHardwarePercentage)
            for threshold in settings.lowBatteryAlertThresholds.sorted(by: >) {
                if pct <= threshold && !triggeredLowBatteryThresholds.contains(threshold) {
                    triggeredLowBatteryThresholds.insert(threshold)
                    alertController.post(
                        key: "low-battery-\(threshold)",
                        title: "Battery at \(pct)%",
                        message: "Plug in soon to keep your workflow uninterrupted.",
                        severity: threshold <= 10 ? .critical : .warning,
                        style: style,
                        cooldownSeconds: 600
                    )
                    break
                }
            }
        }

        if settings.heatAlertEnabled && directive.mode == .heatProtection && previousMode != .heatProtection {
            let tempText = snapshot.averageTempC.map { String(format: "%.1f°C", $0) } ?? "elevated temperature"
            alertController.post(
                key: "heat-guard",
                title: "Heat Guard Paused Charging",
                message: "Battery reached \(tempText). Charging will resume automatically after cooling.",
                severity: .warning,
                style: style,
                cooldownSeconds: 300
            )
        }

        if settings.insufficientAdapterAlertEnabled && snapshot.isAdapterInsufficient {
            alertController.post(
                key: "adapter-insufficient",
                title: "Adapter Below System Load",
                message: String(format: "Battery draining at %.1f W while plugged in.", abs(snapshot.batteryPowerWatts)),
                severity: .warning,
                style: style,
                cooldownSeconds: 600
            )
        }

        if CalibrationStateMachine.isReminderDue(
            lastCompletedAt: settings.lastCalibrationCompletedAt,
            reminderDays: settings.calibrationReminderDays
        ) && !engineState.calibration.isActive {
            alertController.post(
                key: "calibration-reminder",
                title: "Calibration Recommended",
                message: "Over \(settings.calibrationReminderDays) days since last full calibration cycle.",
                severity: .info,
                style: style,
                cooldownSeconds: 86_400
            )
        }
    }

    private func evaluateThresholdLowPower(snapshot: BatteryTelemetry) {
        guard settings.autoLowPowerBelowBatteryPercent > 0, capabilities.isHelperConnected else { return }
        if snapshot.externalConnected {
            if autoLowPowerThresholdEngaged {
                autoLowPowerThresholdEngaged = false
                if !settings.autoLowPowerOnUnplug {
                    Task { _ = await helperClient.setLowPowerMode(false) }
                }
            }
            return
        }

        let pct = snapshot.effectivePercent(useHardware: settings.useHardwarePercentage)
        if pct <= settings.autoLowPowerBelowBatteryPercent && !snapshot.isLowPowerModeActive {
            autoLowPowerThresholdEngaged = true
            Task { _ = await helperClient.setLowPowerMode(true) }
        }
    }

    // MARK: - User Actions

    func setChargeLimit(_ limit: Int) {
        let minAllowed = activeBackend.minimumChargeLimit(adapterModeOptIn: settings.allowAdapterModeOnGatedFirmware)
        settings.chargeLimitPercent = max(minAllowed, min(100, limit))
        if settings.chargeLimitPercent < 100 && !settings.isChargeLimitingEnabled {
            settings.isChargeLimitingEnabled = true
        }
    }

    func toggleLimitPaused() {
        settings.isChargeLimitingEnabled.toggle()
    }

    func toggleTopUp() {
        guard telemetry.externalConnected else { return }
        engineState.isTopUpActive.toggle()
        if engineState.isTopUpActive {
            engineState.isForcedDischargeActive = false
            engineState.forcedDischargeTargetPercent = nil
        }
        Task { await refreshNow(forceProbeHelper: false) }
    }

    func toggleForcedDischarge() {
        guard telemetry.externalConnected, capabilities.supportsCHIE else { return }
        if engineState.isForcedDischargeActive {
            engineState.isForcedDischargeActive = false
            engineState.forcedDischargeTargetPercent = nil
        } else {
            let pct = telemetry.effectivePercent(useHardware: settings.useHardwarePercentage)
            let floor = max(AppSettings.minSafetyFloor, settings.dischargeSafetyFloorPercent)
            let target = pct > settings.chargeLimitPercent ? max(floor, settings.chargeLimitPercent) : floor
            engineState.isForcedDischargeActive = true
            engineState.forcedDischargeTargetPercent = target
            engineState.isTopUpActive = false
        }
        Task { await refreshNow(forceProbeHelper: false) }
    }

    func startCalibration() {
        guard telemetry.externalConnected, capabilities.supportsCHIE else { return }
        let floor = max(AppSettings.minSafetyFloor, settings.dischargeSafetyFloorPercent)
        engineState.calibration = CalibrationStateMachine.start(
            targetLimitPercent: settings.chargeLimitPercent,
            floorPercent: floor,
            holdMinutes: settings.calibrationHoldMinutes
        )
        Task { await refreshNow(forceProbeHelper: false) }
    }

    func cancelCalibration() {
        guard engineState.calibration.isActive else { return }
        engineState.calibration = CalibrationStateMachine.cancel(
            state: engineState.calibration,
            reason: "Cancelled by user"
        )
        Task { await refreshNow(forceProbeHelper: false) }
    }

    func setMagSafeLED(_ mode: MagSafeLEDMode) {
        guard capabilities.isHelperConnected, capabilities.supportsACLC else { return }
        lastAppliedLED = mode
        Task { _ = await helperClient.setLED(mode) }
    }

    func toggleLowPowerMode() {
        guard capabilities.isHelperConnected else { return }
        let target = !telemetry.isLowPowerModeActive
        Task {
            _ = await helperClient.setLowPowerMode(target)
            await refreshNow(forceProbeHelper: false)
        }
    }

    func syncAutoLowPowerProfile() {
        guard capabilities.isHelperConnected else { return }
        let enabled = settings.autoLowPowerOnUnplug
        Task { _ = await helperClient.setAutoLowPowerProfile(enabled) }
    }

    func performEmergencySMCReset() {
        engineState = ChargeEngineState()
        lastAppliedHardwareAction = nil
        lastAppliedLED = nil
        sleepAssertion.releaseImmediately()
        Task {
            let ok = await helperClient.resetSMC()
            helperActionMessage = ok
                ? "All whitelisted SMC registers restored to safe defaults."
                : "Emergency reset requires the privileged helper daemon."
            await refreshNow(forceProbeHelper: true)
        }
    }

    func installPrivilegedHelper() {
        guard !isInstallingHelper else { return }
        isInstallingHelper = true
        helperActionMessage = "Waiting for administrator authorization…"

        Task {
            let (ok, message) = await helperClient.installHelperWithAdminAuth()
            isInstallingHelper = false
            helperActionMessage = ok ? "Privileged helper installed and connected." : message
            lastAppliedHardwareAction = nil
            await refreshNow(forceProbeHelper: true)
            if capabilities.isHelperConnected && settings.autoLowPowerOnUnplug {
                _ = await helperClient.setAutoLowPowerProfile(true)
            }
        }
    }

    func uninstallPrivilegedHelper() {
        guard !isInstallingHelper else { return }
        isInstallingHelper = true
        helperActionMessage = "Restoring SMC defaults and removing helper…"

        Task {
            let (ok, message) = await helperClient.uninstallHelperWithAdminAuth()
            isInstallingHelper = false
            helperActionMessage = ok ? "Helper removed and SMC defaults restored." : message
            capabilities = .disconnected
            lastAppliedHardwareAction = nil
            lastAppliedLED = nil
            await refreshNow(forceProbeHelper: true)
        }
    }

    func quitEnergyApp(pid: pid_t) {
        energyInspector.quitApplication(pid: pid)
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            await refreshNow(forceProbeHelper: false)
        }
    }

    func exportHistoryData() -> Data? {
        try? history.exportJSON()
    }

    func clearHistory() {
        history = BatteryHistorySnapshot()
        HistoryPersistence.clear()
    }
}
