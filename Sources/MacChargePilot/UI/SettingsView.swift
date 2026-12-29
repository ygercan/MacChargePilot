import AppKit
import Charts
import MacChargePilotCore
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general = "General"
    case charging = "Charging & Calibration"
    case protection = "Protection & Automation"
    case health = "Health & History"
    case hardware = "Helper & Hardware"
    case updates = "Updates & Privacy"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .charging: return "bolt.batteryblock"
        case .protection: return "shield.lefthalf.filled"
        case .health: return "heart.text.square"
        case .hardware: return "cpu"
        case .updates: return "arrow.triangle.2.circlepath"
        }
    }
}

/// Manifesto v1.1 Settings architecture: `NavigationSplitView` sidebar + `.formStyle(.grouped)` detail pane.
struct SettingsView: View {
    @ObservedObject var coordinator: ChargePilotCoordinator
    @ObservedObject private var launchAtLoginService: LaunchAtLoginService
    @ObservedObject private var updateChecker: GitHubUpdateChecker

    @State private var selectedSection: SettingsSection?

    init(coordinator: ChargePilotCoordinator, initialSection: SettingsSection = .general) {
        self.coordinator = coordinator
        self._launchAtLoginService = ObservedObject(wrappedValue: coordinator.launchAtLoginService)
        self._updateChecker = ObservedObject(wrappedValue: coordinator.updateChecker)
        self._selectedSection = State(initialValue: initialSection)
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selectedSection) { section in
                Label(section.rawValue, systemImage: section.symbolName)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 720, height: 540)
        .onChange(of: selectedSection) { _, newValue in
            coordinator.isHealthTabVisible = (newValue == .health)
        }
        .onAppear {
            coordinator.isHealthTabVisible = (selectedSection == .health)
        }
        .onDisappear {
            coordinator.isHealthTabVisible = false
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedSection ?? .general {
        case .general: generalPane
        case .charging: chargingPane
        case .protection: protectionPane
        case .health: healthPane
        case .hardware: hardwarePane
        case .updates: updatesPane
        }
    }

    // MARK: - 1. General

    private var generalPane: some View {
        Form {
            Section("Core") {
                Toggle("Enable charge limiting", isOn: $coordinator.settings.isChargeLimitingEnabled)
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { launchAtLoginService.isEnabled },
                        set: { launchAtLoginService.setEnabled($0) }
                    )
                )
                if let error = launchAtLoginService.lastError {
                    Text(error).font(.caption2).foregroundStyle(.orange)
                }
                Toggle("Use raw hardware battery percentage", isOn: $coordinator.settings.useHardwarePercentage)
            }

            Section("Menu Bar Display") {
                Picker("Display Format", selection: $coordinator.settings.menuBarDisplayMode) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            Section("Sleep Behavior") {
                Picker("When Mac sleeps", selection: $coordinator.settings.sleepBehavior) {
                    ForEach(SleepChargeBehavior.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Text(coordinator.settings.sleepBehavior.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Global Shortcuts (2+ modifiers required)") {
                Toggle("Top Up 100% shortcut", isOn: $coordinator.settings.topUpShortcutEnabled)
                LabeledContent("Top Up Shortcut") {
                    ShortcutRecorderView(shortcut: $coordinator.settings.topUpShortcut)
                }
                Toggle("Low Power Mode shortcut", isOn: $coordinator.settings.lowPowerShortcutEnabled)
                LabeledContent("Low Power Shortcut") {
                    ShortcutRecorderView(shortcut: $coordinator.settings.lowPowerShortcut)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 2. Charging & Calibration

    private var chargingPane: some View {
        let arbitrary = coordinator.activeBackend.supportsArbitraryLimit(
            adapterModeOptIn: coordinator.settings.allowAdapterModeOnGatedFirmware
        )
        let canDischarge = coordinator.activeBackend.supportsDischarge(capabilities: coordinator.capabilities)

        return Form {
            Section("Charge Limit") {
                if arbitrary {
                    LabeledContent("Target Limit") {
                        Text("\(coordinator.settings.chargeLimitPercent)%")
                            .monospacedDigit()
                            .fontWeight(.semibold)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(coordinator.settings.chargeLimitPercent) },
                            set: { coordinator.setChargeLimit(Int($0)) }
                        ),
                        in: Double(AppSettings.minChargeLimit)...Double(AppSettings.maxChargeLimit),
                        step: 5
                    )
                } else {
                    Picker("Native Charge Limit", selection: Binding(
                        get: { coordinator.settings.chargeLimitPercent },
                        set: { coordinator.setChargeLimit($0) }
                    )) {
                        ForEach(coordinator.powerUIAvailableLimits, id: \.self) { limit in
                            Text(limit >= 100 ? "100% (Off)" : "\(limit)%").tag(limit)
                        }
                    }
                    Text("Sub-80% limits, Sailing Mode, and Discharge require the optional Privileged Helper.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Sailing Mode & Discharge") {
                Toggle("Enable Sailing Mode hysteresis", isOn: $coordinator.settings.sailingEnabled)
                    .disabled(!arbitrary)
                LabeledContent("Sailing Margin") {
                    Text("\(coordinator.settings.sailingMarginPercent)%")
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { Double(coordinator.settings.sailingMarginPercent) },
                        set: { coordinator.settings.sailingMarginPercent = Int($0) }
                    ),
                    in: Double(AppSettings.minSailingMargin)...Double(AppSettings.maxSailingMargin),
                    step: 1
                )
                .disabled(!arbitrary || !coordinator.settings.sailingEnabled)

                Toggle("Automatic Discharge above limit", isOn: $coordinator.settings.automaticDischargeEnabled)
                    .disabled(!canDischarge)
                Toggle("Allow discharge in Clamshell Mode (external display)", isOn: $coordinator.settings.allowDischargeInClamshell)
                Text("Disabled by default to prevent Thunderbolt dock and external display drops when cutting AC power.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Calibration Mode") {
                LabeledContent("Status") {
                    Text(coordinator.engineState.calibration.phase.title)
                        .foregroundStyle(coordinator.engineState.calibration.isActive ? MacSignatureStyle.accent : .secondary)
                }

                if coordinator.engineState.calibration.isActive {
                    ProgressView(value: coordinator.engineState.calibration.progressFraction)
                    Button("Cancel Calibration", role: .destructive) {
                        coordinator.cancelCalibration()
                    }
                } else {
                    Button("Start 5-Step Calibration Cycle") {
                        coordinator.startCalibration()
                    }
                    .disabled(!canDischarge || !coordinator.telemetry.externalConnected)
                }

                Stepper(
                    "Hold at 100%: \(coordinator.settings.calibrationHoldMinutes) min",
                    value: $coordinator.settings.calibrationHoldMinutes,
                    in: AppSettings.minCalibrationHoldMinutes...AppSettings.maxCalibrationHoldMinutes,
                    step: 5
                )

                Stepper(
                    "Reminder interval: \(coordinator.settings.calibrationReminderDays == 0 ? "Off" : "\(coordinator.settings.calibrationReminderDays) days")",
                    value: $coordinator.settings.calibrationReminderDays,
                    in: 0...180,
                    step: 15
                )

                Picker("After macOS Calibration", selection: $coordinator.settings.afterMacOSCalibration) {
                    ForEach(AfterMacOSCalibrationAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 3. Protection & Automation

    private var protectionPane: some View {
        Form {
            Section("Heat Protection & Safety Floor") {
                Toggle("Pause charging when battery is hot", isOn: $coordinator.settings.heatProtectionEnabled)
                LabeledContent("Threshold") {
                    Text(String(format: "%.0f°C", coordinator.settings.heatProtectionThresholdC))
                        .monospacedDigit()
                }
                Slider(
                    value: $coordinator.settings.heatProtectionThresholdC,
                    in: AppSettings.minHeatThresholdC...AppSettings.maxHeatThresholdC,
                    step: 1
                )
                .disabled(!coordinator.settings.heatProtectionEnabled)

                LabeledContent("Discharge Safety Floor") {
                    Text("\(coordinator.settings.dischargeSafetyFloorPercent)%")
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { Double(coordinator.settings.dischargeSafetyFloorPercent) },
                        set: { coordinator.settings.dischargeSafetyFloorPercent = Int($0) }
                    ),
                    in: Double(AppSettings.minSafetyFloor)...Double(AppSettings.maxSafetyFloor),
                    step: 5
                )
            }

            Section("MagSafe 3 LED") {
                Toggle("Sync LED with charge state", isOn: $coordinator.settings.magSafeLEDSyncEnabled)
                    .disabled(!coordinator.capabilities.supportsACLC)
                Toggle("Turn LED off during sleep", isOn: $coordinator.settings.magSafeLEDOffDuringSleep)
                    .disabled(!coordinator.capabilities.supportsACLC)

                HStack(spacing: 8) {
                    ForEach(MagSafeLEDMode.allCases) { mode in
                        Button(mode.title) {
                            coordinator.setMagSafeLED(mode)
                        }
                        .adaptiveSecondaryButtonStyle()
                        .controlSize(.small)
                        .disabled(!coordinator.capabilities.supportsACLC)
                    }
                }
            }

            Section("Low Power Mode Automation") {
                Toggle("Instant Low Power Mode on unplug (pmset)", isOn: $coordinator.settings.autoLowPowerOnUnplug)
                    .disabled(!coordinator.capabilities.isHelperConnected)

                Stepper(
                    "Enable on battery below: \(coordinator.settings.autoLowPowerBelowBatteryPercent == 0 ? "Off" : "\(coordinator.settings.autoLowPowerBelowBatteryPercent)%")",
                    value: Binding(
                        get: { coordinator.settings.autoLowPowerBelowBatteryPercent },
                        set: { newVal in
                            if newVal < AppSettings.minAutoLPMThreshold && newVal > 0 {
                                coordinator.settings.autoLowPowerBelowBatteryPercent = coordinator.settings.autoLowPowerBelowBatteryPercent == 0
                                    ? AppSettings.minAutoLPMThreshold : 0
                            } else {
                                coordinator.settings.autoLowPowerBelowBatteryPercent = newVal
                            }
                        }
                    ),
                    in: 0...AppSettings.maxAutoLPMThreshold,
                    step: 5
                )
                .disabled(!coordinator.capabilities.isHelperConnected)

                LabeledContent("Current State") {
                    HStack(spacing: 8) {
                        Text(coordinator.telemetry.isLowPowerModeActive ? "Active" : "Off")
                            .foregroundStyle(coordinator.telemetry.isLowPowerModeActive ? .orange : .secondary)
                        Button(coordinator.telemetry.isLowPowerModeActive ? "Turn Off" : "Turn On") {
                            coordinator.toggleLowPowerMode()
                        }
                        .controlSize(.small)
                        .disabled(!coordinator.capabilities.isHelperConnected)
                    }
                }
            }

            Section("Alerts & HUD Banner") {
                Picker("Delivery Style", selection: $coordinator.settings.alertStyle) {
                    ForEach(AlertStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Toggle("Alert when charger disconnects", isOn: $coordinator.settings.unplugAlertEnabled)
                Toggle("Alert when Heat Guard pauses charging", isOn: $coordinator.settings.heatAlertEnabled)
                Toggle("Alert when adapter is below system load", isOn: $coordinator.settings.insufficientAdapterAlertEnabled)

                Button("Send Test Alert") {
                    coordinator.alertController.showTestAlert(style: coordinator.settings.alertStyle)
                }
                .adaptiveSecondaryButtonStyle()
                .controlSize(.small)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 4. Health & History

    private var healthPane: some View {
        let t = coordinator.telemetry
        return Form {
            Section("Battery Health Summary") {
                LabeledContent("Raw Capacity Health") {
                    Text(String(format: "%.1f%% (%d / %d mAh)", t.rawHealthPercent, t.rawMaxCapacityMAh, t.designCapacityMAh))
                        .monospacedDigit()
                }
                LabeledContent("Nominal Health (macOS-like)") {
                    Text(String(format: "%.1f%%", t.nominalHealthPercent))
                        .monospacedDigit()
                }
                LabeledContent("Cycle Count") {
                    Text("\(t.cycleCount) / \(t.designCycleCount)")
                        .monospacedDigit()
                }
                if let name = t.deviceName {
                    LabeledContent("Pack Model") { Text(name) }
                }
            }

            Section("Daily Health History (Local JSON)") {
                if coordinator.history.dailyHealth.isEmpty {
                    Text("No history records collected yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Chart(coordinator.history.dailyHealth) { record in
                        LineMark(
                            x: .value("Date", record.timestamp),
                            y: .value("Health", record.healthPercent)
                        )
                        .foregroundStyle(MacSignatureStyle.accent)

                        AreaMark(
                            x: .value("Date", record.timestamp),
                            y: .value("Health", record.healthPercent)
                        )
                        .foregroundStyle(MacSignatureStyle.accent.opacity(0.18))
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 110)
                }

                HStack {
                    Button("Export JSON…") {
                        exportHistoryJSON()
                    }
                    .adaptiveSecondaryButtonStyle()
                    .controlSize(.small)

                    Button("Clear History", role: .destructive) {
                        coordinator.clearHistory()
                    }
                    .controlSize(.small)
                }
            }

            Section("3-Cell SMC Thermals") {
                HStack(spacing: 10) {
                    tempBadge("Cell 1 (TB0T)", t.tempTB0T)
                    tempBadge("Cell 2 (TB1T)", t.tempTB1T)
                    tempBadge("Cell 3 (TB2T)", t.tempTB2T)
                    tempBadge("Spread (Δ)", t.cellTempSpreadC)
                }
            }

            Section("USB-PD Adapter & Power Flow") {
                LabeledContent("Adapter") {
                    Text(t.adapterName ?? (t.externalConnected ? "USB-C / MagSafe Power" : "Disconnected"))
                }
                LabeledContent("Rated / Negotiated") {
                    if let w = t.adapterWatts, let v = t.adapterVoltageMV, let a = t.adapterCurrentMA {
                        Text(String(format: "%d W (%.1f V / %.2f A)", w, Double(v) / 1000.0, Double(a) / 1000.0))
                            .monospacedDigit()
                    } else if let w = t.adapterWatts {
                        Text("\(w) W").monospacedDigit()
                    } else {
                        Text("--")
                    }
                }
                LabeledContent("System Load (PSTR)") {
                    Text(t.systemPowerWatts.map { String(format: "%.1f W", $0) } ?? "--")
                        .monospacedDigit()
                }
            }

            Section("Top Energy Consumers") {
                Toggle("Include background processes", isOn: $coordinator.settings.includeBackgroundEnergyProcesses)
                if coordinator.topEnergyApps.isEmpty {
                    Text("Sampling active apps…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.topEnergyApps) { app in
                        HStack {
                            if let icon = app.icon {
                                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                            }
                            Text(app.name)
                            Spacer()
                            Text(String(format: "%.1f%% CPU", app.cpuPercent))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if app.canQuit {
                                Button("Quit") {
                                    coordinator.quitEnergyApp(pid: app.pid)
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func tempBadge(_ label: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value.map { String(format: "%.1f°C", $0) } ?? "--")
                .font(.callout.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .adaptiveCardSurface(fillOpacity: 0.07, strokeOpacity: 0.14, cornerRadius: 8)
    }

    // MARK: - 5. Helper & Hardware

    private var hardwarePane: some View {
        let caps = coordinator.capabilities
        return Form {
            Section("Detected Backend") {
                LabeledContent("Active Backend") {
                    Text(coordinator.activeBackend.displayName)
                        .fontWeight(.semibold)
                        .foregroundStyle(MacSignatureStyle.accent)
                }
                LabeledContent("Privileged Helper") {
                    Text(caps.isHelperConnected ? "Connected" : "Not Installed")
                        .foregroundStyle(caps.isHelperConnected ? .green : .secondary)
                }
                LabeledContent("PowerUI Native MCL") {
                    Text(coordinator.powerUISupported ? "Supported" : "Unavailable")
                        .foregroundStyle(coordinator.powerUISupported ? .green : .secondary)
                }
            }

            Section("SMC Register Matrix") {
                capabilityRow("CHTE (Tahoe Charge Control)", available: caps.supportsCHTE)
                capabilityRow("CH0B (Sequoia Charge Inhibit)", available: caps.supportsCH0B)
                capabilityRow("CH0C (Sequoia Charge Cutoff)", available: caps.supportsCH0C)
                capabilityRow("CHIE (AC Adapter Control / Discharge)", available: caps.supportsCHIE)
                capabilityRow("ACLC (MagSafe 3 LED)", available: caps.supportsACLC)
            }

            if coordinator.activeBackend == .nativePowerUIAndAdapter {
                Section("Gated Firmware Compatibility") {
                    Toggle("Enable Adapter Mode for sub-80% limits (CHIE)", isOn: $coordinator.settings.allowAdapterModeOnGatedFirmware)
                    Text("Direct SMC charge keys are firmware-gated on this macOS version. Enabling Adapter Mode uses watchdog-protected CHIE cycling while awake.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Helper Management") {
                HStack(spacing: 10) {
                    Button(caps.isHelperConnected ? "Reinstall Helper…" : "Install Helper…") {
                        coordinator.installPrivilegedHelper()
                    }
                    .adaptivePrimaryButtonStyle()
                    .disabled(coordinator.isInstallingHelper)

                    if caps.isHelperConnected {
                        Button("Uninstall Helper…", role: .destructive) {
                            coordinator.uninstallPrivilegedHelper()
                        }
                        .disabled(coordinator.isInstallingHelper)
                    }
                }

                if let msg = coordinator.helperActionMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Emergency Recovery") {
                Button("Emergency SMC Reset", role: .destructive) {
                    coordinator.performEmergencySMCReset()
                }
                Text("CLI fallback: `sudo \(HelperCommand.installedHelperPath) reset`")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }

    private func capabilityRow(_ title: String, available: Bool) -> some View {
        LabeledContent(title) {
            Image(systemName: available ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(available ? .green : .secondary)
        }
    }

    // MARK: - 6. Updates & Privacy

    private var updatesPane: some View {
        Form {
            Section("Version & Updates") {
                LabeledContent("Current Version") {
                    Text("v\(updateChecker.currentVersionString)")
                        .monospacedDigit()
                }
                Toggle("Check for updates weekly (off by default)", isOn: $coordinator.settings.automaticUpdateChecksEnabled)
                HStack(spacing: 10) {
                    Button("Check for Updates…") {
                        updateChecker.checkForUpdates()
                    }
                    .disabled(updateChecker.state == .checking)

                    Link("GitHub Releases", destination: GitHubUpdateChecker.releasesPageURL)
                        .font(.callout)
                }

                switch updateChecker.state {
                case .idle: EmptyView()
                case .checking: Text("Checking GitHub releases…").font(.caption).foregroundStyle(.secondary)
                case .upToDate(let v): Text("You are running the latest version (v\(v)).").font(.caption).foregroundStyle(.green)
                case .updateAvailable(let latest, let url):
                    HStack {
                        Text("v\(latest) is available.").font(.caption).foregroundStyle(MacSignatureStyle.accent)
                        Button("Open Release") { NSWorkspace.shared.open(url) }.controlSize(.small)
                    }
                case .failed(let msg): Text(msg).font(.caption).foregroundStyle(.orange)
                }
            }

            Section("Privacy Guarantee") {
                Text("MacChargePilot collects zero telemetry, analytics, or crash reports. Battery history stays strictly on disk at ~/Library/Application Support/MacChargePilot/history.json.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Update checks use a rate-limit-free HEAD request to github.com/ygercan/MacChargePilot/releases/latest only when triggered manually or opted in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func exportHistoryJSON() {
        guard let data = coordinator.exportHistoryData() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "macchargepilot-battery-history.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }
}
