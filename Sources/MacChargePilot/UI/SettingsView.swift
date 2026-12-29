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
                Label(section.localizedTitle, systemImage: section.symbolName)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 225)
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
            Section(L10n.tr("settings.general.core")) {
                Toggle(L10n.tr("settings.general.enable_limiting"), isOn: $coordinator.settings.isChargeLimitingEnabled)
                Toggle(
                    L10n.tr("settings.general.launch_at_login"),
                    isOn: Binding(
                        get: { launchAtLoginService.isEnabled },
                        set: { launchAtLoginService.setEnabled($0) }
                    )
                )
                if let error = launchAtLoginService.lastError {
                    Text(error).font(.caption2).foregroundStyle(.orange)
                }
                Toggle(L10n.tr("settings.general.use_hardware_pct"), isOn: $coordinator.settings.useHardwarePercentage)
            }

            Section(L10n.tr("settings.general.menubar")) {
                Picker(L10n.tr("settings.general.display_format"), selection: $coordinator.settings.menuBarDisplayMode) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                }
            }

            Section(L10n.tr("settings.general.sleep")) {
                Picker(L10n.tr("settings.general.when_sleeps"), selection: $coordinator.settings.sleepBehavior) {
                    ForEach(SleepChargeBehavior.allCases) { option in
                        Text(option.localizedTitle).tag(option)
                    }
                }
                Text(coordinator.settings.sleepBehavior.localizedSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("settings.general.shortcuts")) {
                Toggle(L10n.tr("settings.general.top_up_shortcut_toggle"), isOn: $coordinator.settings.topUpShortcutEnabled)
                LabeledContent(L10n.tr("settings.general.top_up_shortcut_label")) {
                    ShortcutRecorderView(shortcut: $coordinator.settings.topUpShortcut)
                }
                Toggle(L10n.tr("settings.general.lpm_shortcut_toggle"), isOn: $coordinator.settings.lowPowerShortcutEnabled)
                LabeledContent(L10n.tr("settings.general.lpm_shortcut_label")) {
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
            Section(L10n.tr("settings.charging.limit_section")) {
                if arbitrary {
                    LabeledContent(L10n.tr("settings.charging.target_limit")) {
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
                    Picker(L10n.tr("settings.charging.native_limit"), selection: Binding(
                        get: { coordinator.settings.chargeLimitPercent },
                        set: { coordinator.setChargeLimit($0) }
                    )) {
                        ForEach(coordinator.powerUIAvailableLimits, id: \.self) { limit in
                            Text(limit >= 100 ? L10n.tr("settings.charging.native_off_option") : "\(limit)%").tag(limit)
                        }
                    }
                    Text(L10n.tr("settings.charging.sub80_note"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(L10n.tr("settings.charging.sailing_section")) {
                Toggle(L10n.tr("settings.charging.sailing_toggle"), isOn: $coordinator.settings.sailingEnabled)
                    .disabled(!arbitrary)
                LabeledContent(L10n.tr("settings.charging.sailing_margin")) {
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

                Toggle(L10n.tr("settings.charging.auto_discharge"), isOn: $coordinator.settings.automaticDischargeEnabled)
                    .disabled(!canDischarge)
                Toggle(L10n.tr("settings.charging.clamshell_discharge"), isOn: $coordinator.settings.allowDischargeInClamshell)
                Text(L10n.tr("settings.charging.clamshell_note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("settings.charging.calibration_section")) {
                LabeledContent(L10n.tr("settings.charging.status")) {
                    Text(coordinator.engineState.calibration.phase.localizedTitle)
                        .foregroundStyle(coordinator.engineState.calibration.isActive ? MacSignatureStyle.accent : .secondary)
                }

                if coordinator.engineState.calibration.isActive {
                    ProgressView(value: coordinator.engineState.calibration.progressFraction)
                    Button(L10n.tr("settings.charging.cancel_calibration"), role: .destructive) {
                        coordinator.cancelCalibration()
                    }
                } else {
                    Button(L10n.tr("settings.charging.start_calibration")) {
                        coordinator.startCalibration()
                    }
                    .disabled(!canDischarge || !coordinator.telemetry.externalConnected)
                }

                Stepper(
                    L10n.fmt("settings.charging.hold_minutes", coordinator.settings.calibrationHoldMinutes),
                    value: $coordinator.settings.calibrationHoldMinutes,
                    in: AppSettings.minCalibrationHoldMinutes...AppSettings.maxCalibrationHoldMinutes,
                    step: 5
                )

                Stepper(
                    coordinator.settings.calibrationReminderDays == 0
                        ? L10n.tr("settings.charging.reminder_interval_off")
                        : L10n.fmt("settings.charging.reminder_interval_days", coordinator.settings.calibrationReminderDays),
                    value: $coordinator.settings.calibrationReminderDays,
                    in: 0...180,
                    step: 15
                )

                Picker(L10n.tr("settings.charging.after_macos_cal"), selection: $coordinator.settings.afterMacOSCalibration) {
                    ForEach(AfterMacOSCalibrationAction.allCases) { action in
                        Text(action.localizedTitle).tag(action)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 3. Protection & Automation

    private var protectionPane: some View {
        Form {
            Section(L10n.tr("settings.protection.heat_section")) {
                Toggle(L10n.tr("settings.protection.heat_toggle"), isOn: $coordinator.settings.heatProtectionEnabled)
                LabeledContent(L10n.tr("settings.protection.threshold")) {
                    Text(String(format: "%.0f°C", coordinator.settings.heatProtectionThresholdC))
                        .monospacedDigit()
                }
                Slider(
                    value: $coordinator.settings.heatProtectionThresholdC,
                    in: AppSettings.minHeatThresholdC...AppSettings.maxHeatThresholdC,
                    step: 1
                )
                .disabled(!coordinator.settings.heatProtectionEnabled)

                LabeledContent(L10n.tr("settings.protection.safety_floor")) {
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

            Section(L10n.tr("settings.protection.magsafe_section")) {
                Toggle(L10n.tr("settings.protection.magsafe_sync"), isOn: $coordinator.settings.magSafeLEDSyncEnabled)
                    .disabled(!coordinator.capabilities.supportsACLC)
                Toggle(L10n.tr("settings.protection.magsafe_sleep_off"), isOn: $coordinator.settings.magSafeLEDOffDuringSleep)
                    .disabled(!coordinator.capabilities.supportsACLC)

                HStack(spacing: 8) {
                    ForEach(MagSafeLEDMode.allCases) { mode in
                        Button(mode.localizedTitle) {
                            coordinator.setMagSafeLED(mode)
                        }
                        .adaptiveSecondaryButtonStyle()
                        .controlSize(.small)
                        .disabled(!coordinator.capabilities.supportsACLC)
                    }
                }
            }

            Section(L10n.tr("settings.protection.lpm_section")) {
                Toggle(L10n.tr("settings.protection.lpm_unplug"), isOn: $coordinator.settings.autoLowPowerOnUnplug)
                    .disabled(!coordinator.capabilities.isHelperConnected)

                Stepper(
                    coordinator.settings.autoLowPowerBelowBatteryPercent == 0
                        ? L10n.tr("settings.protection.lpm_below_off")
                        : L10n.fmt("settings.protection.lpm_below_pct", coordinator.settings.autoLowPowerBelowBatteryPercent),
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

                LabeledContent(L10n.tr("settings.protection.current_state")) {
                    HStack(spacing: 8) {
                        Text(coordinator.telemetry.isLowPowerModeActive ? L10n.tr("common.active") : L10n.tr("common.off"))
                            .foregroundStyle(coordinator.telemetry.isLowPowerModeActive ? .orange : .secondary)
                        Button(coordinator.telemetry.isLowPowerModeActive ? L10n.tr("common.turn_off") : L10n.tr("common.turn_on")) {
                            coordinator.toggleLowPowerMode()
                        }
                        .controlSize(.small)
                        .disabled(!coordinator.capabilities.isHelperConnected)
                    }
                }
            }

            Section(L10n.tr("settings.protection.alerts_section")) {
                Picker(L10n.tr("settings.protection.delivery_style"), selection: $coordinator.settings.alertStyle) {
                    ForEach(AlertStyle.allCases) { style in
                        Text(style.localizedTitle).tag(style)
                    }
                }
                Toggle(L10n.tr("settings.protection.alert_unplug"), isOn: $coordinator.settings.unplugAlertEnabled)
                Toggle(L10n.tr("settings.protection.alert_heat"), isOn: $coordinator.settings.heatAlertEnabled)
                Toggle(L10n.tr("settings.protection.alert_adapter"), isOn: $coordinator.settings.insufficientAdapterAlertEnabled)

                Button(L10n.tr("settings.protection.send_test_alert")) {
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
            Section(L10n.tr("settings.health.summary_section")) {
                LabeledContent(L10n.tr("settings.health.raw_health")) {
                    Text(String(format: "%.1f%% (%d / %d mAh)", t.rawHealthPercent, t.rawMaxCapacityMAh, t.designCapacityMAh))
                        .monospacedDigit()
                }
                LabeledContent(L10n.tr("settings.health.nominal_health")) {
                    Text(String(format: "%.1f%%", t.nominalHealthPercent))
                        .monospacedDigit()
                }
                LabeledContent(L10n.tr("settings.health.cycle_count")) {
                    Text("\(t.cycleCount) / \(t.designCycleCount)")
                        .monospacedDigit()
                }
                if let name = t.deviceName {
                    LabeledContent(L10n.tr("settings.health.pack_model")) { Text(name) }
                }
            }

            Section(L10n.tr("settings.health.history_section")) {
                if coordinator.history.dailyHealth.isEmpty {
                    Text(L10n.tr("settings.health.no_history"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Chart(coordinator.history.dailyHealth) { record in
                        LineMark(
                            x: .value(L10n.tr("settings.health.chart_date"), record.timestamp),
                            y: .value(L10n.tr("settings.health.chart_health"), record.healthPercent)
                        )
                        .foregroundStyle(MacSignatureStyle.accent)

                        AreaMark(
                            x: .value(L10n.tr("settings.health.chart_date"), record.timestamp),
                            y: .value(L10n.tr("settings.health.chart_health"), record.healthPercent)
                        )
                        .foregroundStyle(MacSignatureStyle.accent.opacity(0.18))
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 110)
                }

                HStack {
                    Button(L10n.tr("settings.health.export_json")) {
                        exportHistoryJSON()
                    }
                    .adaptiveSecondaryButtonStyle()
                    .controlSize(.small)

                    Button(L10n.tr("settings.health.clear_history"), role: .destructive) {
                        coordinator.clearHistory()
                    }
                    .controlSize(.small)
                }
            }

            Section(L10n.tr("settings.health.thermals_section")) {
                HStack(spacing: 10) {
                    tempBadge(L10n.tr("settings.health.cell1"), t.tempTB0T)
                    tempBadge(L10n.tr("settings.health.cell2"), t.tempTB1T)
                    tempBadge(L10n.tr("settings.health.cell3"), t.tempTB2T)
                    tempBadge(L10n.tr("settings.health.spread"), t.cellTempSpreadC)
                }
            }

            Section(L10n.tr("settings.health.adapter_section")) {
                LabeledContent(L10n.tr("settings.health.adapter")) {
                    Text(t.adapterName ?? (t.externalConnected ? L10n.tr("settings.health.adapter_generic") : L10n.tr("settings.health.disconnected")))
                }
                LabeledContent(L10n.tr("settings.health.rated_negotiated")) {
                    if let w = t.adapterWatts, let v = t.adapterVoltageMV, let a = t.adapterCurrentMA {
                        Text(String(format: "%d W (%.1f V / %.2f A)", w, Double(v) / 1000.0, Double(a) / 1000.0))
                            .monospacedDigit()
                    } else if let w = t.adapterWatts {
                        Text("\(w) W").monospacedDigit()
                    } else {
                        Text("--")
                    }
                }
                LabeledContent(L10n.tr("settings.health.system_load")) {
                    Text(t.systemPowerWatts.map { String(format: "%.1f W", $0) } ?? "--")
                        .monospacedDigit()
                }
            }

            Section(L10n.tr("settings.health.energy_section")) {
                Toggle(L10n.tr("settings.health.include_background"), isOn: $coordinator.settings.includeBackgroundEnergyProcesses)
                if coordinator.topEnergyApps.isEmpty {
                    Text(L10n.tr("settings.health.sampling_apps"))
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
                            Text(L10n.fmt("settings.health.cpu_percent", app.cpuPercent))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if app.canQuit {
                                Button(L10n.tr("common.quit")) {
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
            Section(L10n.tr("settings.hardware.backend_section")) {
                LabeledContent(L10n.tr("settings.hardware.active_backend")) {
                    Text(coordinator.activeBackend.localizedDisplayName)
                        .fontWeight(.semibold)
                        .foregroundStyle(MacSignatureStyle.accent)
                }
                LabeledContent(L10n.tr("settings.hardware.helper")) {
                    Text(caps.isHelperConnected ? L10n.tr("settings.hardware.connected") : L10n.tr("settings.hardware.not_installed"))
                        .foregroundStyle(caps.isHelperConnected ? .green : .secondary)
                }
                LabeledContent(L10n.tr("settings.hardware.powerui_mcl")) {
                    Text(coordinator.powerUISupported ? L10n.tr("settings.hardware.supported") : L10n.tr("settings.hardware.unavailable"))
                        .foregroundStyle(coordinator.powerUISupported ? .green : .secondary)
                }
            }

            Section(L10n.tr("settings.hardware.smc_section")) {
                capabilityRow(L10n.tr("settings.hardware.key_chte"), available: caps.supportsCHTE)
                capabilityRow(L10n.tr("settings.hardware.key_ch0b"), available: caps.supportsCH0B)
                capabilityRow(L10n.tr("settings.hardware.key_ch0c"), available: caps.supportsCH0C)
                capabilityRow(L10n.tr("settings.hardware.key_chie"), available: caps.supportsCHIE)
                capabilityRow(L10n.tr("settings.hardware.key_aclc"), available: caps.supportsACLC)
            }

            if coordinator.activeBackend == .nativePowerUIAndAdapter {
                Section(L10n.tr("settings.hardware.gated_section")) {
                    Toggle(L10n.tr("settings.hardware.adapter_mode_toggle"), isOn: $coordinator.settings.allowAdapterModeOnGatedFirmware)
                    Text(L10n.tr("settings.hardware.adapter_mode_note"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(L10n.tr("settings.hardware.management_section")) {
                HStack(spacing: 10) {
                    Button(caps.isHelperConnected ? L10n.tr("settings.hardware.reinstall_helper") : L10n.tr("settings.hardware.install_helper")) {
                        coordinator.installPrivilegedHelper()
                    }
                    .adaptivePrimaryButtonStyle()
                    .disabled(coordinator.isInstallingHelper)

                    if caps.isHelperConnected {
                        Button(L10n.tr("settings.hardware.uninstall_helper"), role: .destructive) {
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

            Section(L10n.tr("settings.hardware.emergency_section")) {
                Button(L10n.tr("settings.hardware.emergency_reset"), role: .destructive) {
                    coordinator.performEmergencySMCReset()
                }
                Text(LocalizedStringKey(L10n.fmt("settings.hardware.cli_fallback", HelperCommand.installedHelperPath)))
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
            Section(L10n.tr("settings.updates.section")) {
                LabeledContent(L10n.tr("settings.updates.current_version")) {
                    Text("v\(updateChecker.currentVersionString)")
                        .monospacedDigit()
                }
                Toggle(L10n.tr("settings.updates.weekly_toggle"), isOn: $coordinator.settings.automaticUpdateChecksEnabled)
                HStack(spacing: 10) {
                    Button(L10n.tr("settings.updates.check_button")) {
                        updateChecker.checkForUpdates()
                    }
                    .disabled(updateChecker.state == .checking)

                    Link(L10n.tr("settings.updates.github_releases"), destination: GitHubUpdateChecker.releasesPageURL)
                        .font(.callout)
                }

                switch updateChecker.state {
                case .idle: EmptyView()
                case .checking: Text(L10n.tr("settings.updates.checking")).font(.caption).foregroundStyle(.secondary)
                case .upToDate(let v): Text(L10n.fmt("settings.updates.up_to_date", v)).font(.caption).foregroundStyle(.green)
                case .updateAvailable(let latest, let url):
                    HStack {
                        Text(L10n.fmt("settings.updates.available", latest)).font(.caption).foregroundStyle(MacSignatureStyle.accent)
                        Button(L10n.tr("settings.updates.open_release")) { NSWorkspace.shared.open(url) }.controlSize(.small)
                    }
                case .failed(let msg): Text(msg).font(.caption).foregroundStyle(.orange)
                }
            }

            Section(L10n.tr("settings.updates.privacy_section")) {
                Text(L10n.tr("settings.updates.privacy_body"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(L10n.tr("settings.updates.privacy_network"))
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
