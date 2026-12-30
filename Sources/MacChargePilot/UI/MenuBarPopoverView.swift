import AppKit
import MacChargePilotCore
import SwiftUI

/// Compact Control Center menu bar popover card (Manifesto v1.1).
struct MenuBarPopoverView: View {
    @ObservedObject var coordinator: ChargePilotCoordinator
    @ObservedObject private var updateChecker: GitHubUpdateChecker
    let onOpenSettings: (SettingsSection) -> Void

    @State private var sliderValue: Double = 80
    @State private var isDraggingSlider = false

    init(
        coordinator: ChargePilotCoordinator,
        onOpenSettings: @escaping (SettingsSection) -> Void
    ) {
        self.coordinator = coordinator
        self._updateChecker = ObservedObject(wrappedValue: coordinator.updateChecker)
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection
            heroBatteryCard
            if coordinator.engineState.calibration.isActive {
                calibrationCard
            }
            chargeLimitCard
            quickActionsRow
            telemetryStrip
            if !coordinator.topEnergyApps.isEmpty {
                energyConsumersCard
            }
            if updateBannerVisible {
                updateBanner
            }
            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            sliderValue = Double(coordinator.settings.chargeLimitPercent)
        }
        .onChange(of: coordinator.settings.chargeLimitPercent) { _, newValue in
            if !isDraggingSlider {
                sliderValue = Double(newValue)
            }
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(L10n.tr("app.name"))
                        .font(.headline)
                    Text("v\(updateChecker.currentVersionString)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(coordinator.lastDirective.statusKind.localizedSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(coordinator.lastDirective.mode.localizedBadgeTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(statusColor.opacity(0.14)))
        }
    }

    private var heroBatteryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Image(systemName: coordinator.lastDirective.mode.symbolName)
                        .foregroundStyle(statusColor)
                    Text("\(effectivePercent)%")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(powerFlowLabel)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(coordinator.telemetry.batteryPowerWatts >= 0 ? Color.primary : Color.orange)
                    Text(timeOrAdapterLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            // Progress bar with limit marker.
            GeometryReader { geo in
                let fraction = CGFloat(max(0, min(100, effectivePercent))) / 100.0
                let limitFraction = CGFloat(max(0, min(100, coordinator.settings.chargeLimitPercent))) / 100.0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 6)
                    Capsule()
                        .fill(statusColor)
                        .frame(width: max(4, geo.size.width * fraction), height: 6)
                    if coordinator.settings.isChargeLimitingEnabled && coordinator.settings.chargeLimitPercent < 100 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.75))
                            .frame(width: 2, height: 10)
                            .offset(x: geo.size.width * limitFraction - 1)
                    }
                }
            }
            .frame(height: 10)

            // 3-node power flow strip.
            if coordinator.telemetry.externalConnected {
                HStack(spacing: 6) {
                    Label(adapterWattsText, systemImage: "powerplug")
                    Text("→").foregroundStyle(.tertiary)
                    Label(systemWattsText, systemImage: "desktopcomputer")
                    Spacer()
                    Text(coordinator.activeBackend.localizedShortBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MacSignatureStyle.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(MacSignatureStyle.accent.opacity(0.12)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            if coordinator.telemetry.isAdapterInsufficient {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(L10n.tr("popover.adapter_insufficient"))
                        .foregroundStyle(.orange)
                }
                .font(.caption2)
            }
        }
        .padding(11)
        .adaptiveCardSurface(tint: statusColor, fillOpacity: 0.08, strokeOpacity: 0.18, cornerRadius: 12)
    }

    private var calibrationCard: some View {
        let cal = coordinator.engineState.calibration
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(cal.phase.localizedTitle, systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacSignatureStyle.accent)
                Spacer()
                Button(L10n.tr("common.cancel")) {
                    coordinator.cancelCalibration()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .foregroundStyle(.orange)
            }
            ProgressView(value: cal.progressFraction)
                .tint(MacSignatureStyle.accent)
        }
        .padding(10)
        .adaptiveCardSurface(tint: MacSignatureStyle.accent, fillOpacity: 0.08, strokeOpacity: 0.22, cornerRadius: 10)
    }

    private var chargeLimitCard: some View {
        let arbitrary = coordinator.activeBackend.supportsArbitraryLimit(
            adapterModeOptIn: coordinator.settings.allowAdapterModeOnGatedFirmware
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.tr("popover.charge_limit"))
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(coordinator.settings.isChargeLimitingEnabled ? "\(Int(sliderValue))%" : L10n.tr("popover.paused"))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(coordinator.settings.isChargeLimitingEnabled ? MacSignatureStyle.accent : .secondary)
            }

            if arbitrary {
                Slider(
                    value: $sliderValue,
                    in: Double(AppSettings.minChargeLimit)...Double(AppSettings.maxChargeLimit),
                    step: 5,
                    onEditingChanged: { editing in
                        isDraggingSlider = editing
                        if !editing {
                            coordinator.setChargeLimit(Int(sliderValue))
                        }
                    }
                )
                .controlSize(.small)
                .accessibilityLabel(L10n.tr("popover.limit_accessibility"))

                HStack(spacing: 6) {
                    ForEach([60, 80, 90, 100], id: \.self) { preset in
                        presetPill(value: preset)
                    }
                }
            } else {
                let options = coordinator.powerUIAvailableLimits.isEmpty ? [80, 85, 90, 100] : coordinator.powerUIAvailableLimits
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { preset in
                        presetPill(value: preset)
                    }
                }

                if !coordinator.capabilities.isHelperConnected {
                    Button {
                        onOpenSettings(.hardware)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.open")
                            Text(L10n.tr("popover.unlock_helper"))
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption2)
                        .foregroundStyle(MacSignatureStyle.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(11)
        .adaptiveCardSurface(fillOpacity: 0.08, strokeOpacity: 0.14, cornerRadius: 12)
    }

    private func presetPill(value: Int) -> some View {
        let isSelected = coordinator.settings.isChargeLimitingEnabled && coordinator.settings.chargeLimitPercent == value
        return Button {
            sliderValue = Double(value)
            coordinator.setChargeLimit(value)
        } label: {
            Text(value >= 100 ? "100%" : "\(value)%")
                .font(.caption2.weight(isSelected ? .bold : .medium).monospacedDigit())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .adaptiveSecondaryButtonStyle()
        .controlSize(.small)
        .tint(isSelected ? MacSignatureStyle.accent : nil)
    }

    private var quickActionsRow: some View {
        let canDischarge = coordinator.activeBackend.supportsDischarge(capabilities: coordinator.capabilities)
        return HStack(spacing: 6) {
            Button {
                coordinator.toggleTopUp()
            } label: {
                Label(L10n.tr("popover.top_up"), systemImage: "arrow.up.circle")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveSecondaryButtonStyle()
            .controlSize(.small)
            .tint(coordinator.engineState.isTopUpActive ? .green : nil)
            .disabled(!coordinator.telemetry.externalConnected)

            Button {
                coordinator.toggleForcedDischarge()
            } label: {
                Label(L10n.tr("popover.discharge"), systemImage: "arrow.down.circle")
                    .frame(maxWidth: .infinity)
            }
            .adaptiveSecondaryButtonStyle()
            .controlSize(.small)
            .tint(coordinator.engineState.isForcedDischargeActive ? .orange : nil)
            .disabled(!coordinator.telemetry.externalConnected || !canDischarge)

            Button {
                coordinator.toggleLimitPaused()
            } label: {
                Label(
                    coordinator.settings.isChargeLimitingEnabled ? L10n.tr("popover.pause") : L10n.tr("popover.resume"),
                    systemImage: coordinator.settings.isChargeLimitingEnabled ? "pause.circle" : "play.circle"
                )
                .frame(maxWidth: .infinity)
            }
            .adaptiveSecondaryButtonStyle()
            .controlSize(.small)
        }
        .font(.caption2)
    }

    private var telemetryStrip: some View {
        HStack(spacing: 0) {
            metricCell(
                title: L10n.tr("popover.metric.temp"),
                value: coordinator.telemetry.averageTempC.map { String(format: "%.1f°C", $0) } ?? "--",
                accent: (coordinator.telemetry.averageTempC ?? 0) >= coordinator.settings.heatProtectionThresholdC ? .orange : .primary
            )
            Divider().frame(height: 24)
            metricCell(
                title: L10n.tr("popover.metric.health"),
                value: String(format: "%.0f%%", coordinator.telemetry.rawHealthPercent),
                accent: coordinator.telemetry.rawHealthPercent < 80 ? .orange : .primary
            )
            Divider().frame(height: 24)
            metricCell(
                title: L10n.tr("popover.metric.cycles"),
                value: "\(coordinator.telemetry.cycleCount)",
                accent: .primary
            )
            Divider().frame(height: 24)
            metricCell(
                title: L10n.tr("popover.metric.voltage"),
                value: String(format: "%.1fV", Double(coordinator.telemetry.voltageMV) / 1000.0),
                accent: .primary
            )
        }
        .padding(.vertical, 8)
        .adaptiveCardSurface(fillOpacity: 0.06, strokeOpacity: 0.12, cornerRadius: 10)
    }

    private func metricCell(title: String, value: String, accent: Color) -> some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity)
    }

    private var energyConsumersCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L10n.tr("popover.top_energy_apps"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("popover.details")) {
                    onOpenSettings(.health)
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }

            ForEach(coordinator.topEnergyApps.prefix(3)) { app in
                HStack(spacing: 6) {
                    if let icon = app.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "app")
                            .frame(width: 14, height: 14)
                    }
                    Text(app.name)
                        .font(.caption2)
                        .lineLimit(1)
                    Spacer()
                    Text(String(format: "%.0f%%", app.cpuPercent))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if app.canQuit {
                        Button(L10n.tr("common.quit")) {
                            coordinator.quitEnergyApp(pid: app.pid)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(9)
        .adaptiveCardSurface(fillOpacity: 0.06, strokeOpacity: 0.12, cornerRadius: 10)
    }

    private var updateBannerVisible: Bool {
        if case .idle = updateChecker.state { return false }
        return true
    }

    @ViewBuilder
    private var updateBanner: some View {
        switch updateChecker.state {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.tr("popover.update.checking"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(8)
            .adaptiveCardSurface(fillOpacity: 0.08, strokeOpacity: 0.14, cornerRadius: 10)
        case .upToDate(let current):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                Text(L10n.fmt("popover.update.up_to_date", current)).font(.caption2)
                Spacer()
                Button(L10n.tr("common.dismiss")) { updateChecker.clearStatus() }
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }
            .padding(8)
            .adaptiveCardSurface(tint: .green, fillOpacity: 0.09, strokeOpacity: 0.22, cornerRadius: 10)
        case .updateAvailable(let latest, let url):
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(MacSignatureStyle.accent).font(.caption)
                Text(L10n.fmt("popover.update.available", latest)).font(.caption2.weight(.medium))
                Spacer()
                Button(L10n.tr("popover.update.download")) { NSWorkspace.shared.open(url) }
                    .adaptivePrimaryButtonStyle()
                    .controlSize(.mini)
            }
            .padding(8)
            .adaptiveCardSurface(tint: MacSignatureStyle.accent, fillOpacity: 0.12, strokeOpacity: 0.25, cornerRadius: 10)
        case .failed(let message):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                Text(message).font(.caption2).lineLimit(2)
                Spacer()
                Button(L10n.tr("popover.update.releases")) { NSWorkspace.shared.open(GitHubUpdateChecker.releasesPageURL) }
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }
            .padding(8)
            .adaptiveCardSurface(tint: .orange, fillOpacity: 0.10, strokeOpacity: 0.22, cornerRadius: 10)
        }
    }

    private var footerSection: some View {
        HStack(spacing: 8) {
            Button {
                onOpenSettings(.general)
            } label: {
                Label(L10n.tr("popover.footer.settings"), systemImage: "gearshape")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .keyboardShortcut(",", modifiers: .command)

            Spacer()

            Button(L10n.tr("popover.footer.check_updates")) {
                updateChecker.checkForUpdates()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .disabled(updateChecker.state == .checking)

            Button(L10n.tr("common.quit")) {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .keyboardShortcut("q", modifiers: .command)
        }
        .foregroundStyle(.secondary)
    }

    // MARK: - Derived Formatting

    private var effectivePercent: Int {
        coordinator.telemetry.effectivePercent(useHardware: coordinator.settings.useHardwarePercentage)
    }

    private var statusColor: Color {
        switch coordinator.lastDirective.mode {
        case .normalCharging, .topUpToFull: return .green
        case .acBypass: return MacSignatureStyle.accent
        case .sailing: return .blue
        case .forcedDischarge: return .orange
        case .heatProtection: return .red
        case .calibrating, .macOSCalibrating: return .purple
        case .onBattery: return .secondary
        }
    }

    private var powerFlowLabel: String {
        let w = coordinator.telemetry.batteryPowerWatts
        if abs(w) < 0.2 { return "0.0 W" }
        return String(format: "%@%.1f W", w > 0 ? "+" : "-", abs(w))
    }

    private var timeOrAdapterLabel: String {
        let mins = coordinator.telemetry.timeRemainingMinutes
        if mins > 0 && mins < 1440 {
            let h = mins / 60
            let m = mins % 60
            return h > 0 ? L10n.fmt("popover.time_hm", h, m) : L10n.fmt("popover.time_m", m)
        }
        if coordinator.telemetry.externalConnected {
            if let watts = coordinator.telemetry.adapterWatts {
                return L10n.fmt("popover.adapter_watts", watts)
            }
            return L10n.tr("popover.ac_power")
        }
        return L10n.tr("popover.battery")
    }

    private var adapterWattsText: String {
        if let est = coordinator.telemetry.estimatedAdapterInputWatts {
            return L10n.fmt("popover.adapter_in", est)
        }
        if let rated = coordinator.telemetry.adapterWatts {
            return L10n.fmt("popover.adapter_pd", rated)
        }
        return L10n.tr("popover.ac_short")
    }

    private var systemWattsText: String {
        if let sys = coordinator.telemetry.systemPowerWatts {
            return L10n.fmt("popover.sys_watts", sys)
        }
        return L10n.tr("popover.sys_short")
    }
}
