import AppKit
import MacChargePilotCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = ChargePilotCoordinator()
    let windowController = AppWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        ProcessInfo.processInfo.disableAutomaticTermination("MacChargePilot monitors battery state in the menu bar")
        coordinator.start()

        if !coordinator.settings.hasCompletedOnboarding {
            windowController.openOnboarding(coordinator: coordinator)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.emergencyCleanup()
        coordinator.stop()
    }
}

@main
struct MacChargePilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(
                coordinator: appDelegate.coordinator,
                onOpenSettings: { section in
                    appDelegate.windowController.openSettings(
                        coordinator: appDelegate.coordinator,
                        initialSection: section
                    )
                }
            )
            .onAppear {
                appDelegate.coordinator.isPopoverOpen = true
            }
            .onDisappear {
                appDelegate.coordinator.isPopoverOpen = false
            }
        } label: {
            MenuBarStatusLabel(coordinator: appDelegate.coordinator)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarStatusLabel: View {
    @ObservedObject var coordinator: ChargePilotCoordinator

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconSymbol)
                .symbolRenderingMode(.monochrome)

            if let text = labelText {
                Text(text)
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(L10n.fmt("popover.accessibility_label", coordinator.telemetry.macOSPercent, coordinator.lastDirective.mode.localizedBadgeTitle))
    }

    private var iconSymbol: String {
        let telemetry = coordinator.telemetry
        if telemetry.isAdapterInsufficient {
            return "exclamationmark.triangle"
        }
        if !telemetry.externalConnected {
            let pct = telemetry.effectivePercent(useHardware: coordinator.settings.useHardwarePercentage)
            if pct >= 85 { return "battery.100percent" }
            if pct >= 60 { return "battery.75percent" }
            if pct >= 35 { return "battery.50percent" }
            if pct >= 15 { return "battery.25percent" }
            return "battery.0percent"
        }

        switch coordinator.lastDirective.mode {
        case .normalCharging, .topUpToFull, .macOSCalibrating:
            return "battery.100percent.bolt"
        case .acBypass:
            return "powerplug.fill"
        case .sailing:
            return "wind"
        case .forcedDischarge:
            return "arrow.down.circle"
        case .heatProtection:
            return "thermometer.high"
        case .calibrating:
            return "arrow.triangle.2.circlepath"
        case .onBattery:
            return "battery.75percent"
        }
    }

    private var labelText: String? {
        let telemetry = coordinator.telemetry
        let pct = telemetry.effectivePercent(useHardware: coordinator.settings.useHardwarePercentage)

        switch coordinator.settings.menuBarDisplayMode {
        case .iconOnly:
            return nil
        case .percentage:
            return "\(pct)%"
        case .percentageAndWatts:
            return String(format: "%d%% %.0fW", pct, abs(telemetry.batteryPowerWatts))
        case .percentageAndTime:
            if let formatted = formattedTime(telemetry.timeRemainingMinutes) {
                return "\(pct)% \(formatted)"
            }
            return "\(pct)%"
        case .percentageAndTemp:
            if let avg = telemetry.averageTempC {
                return String(format: "%d%% %.0f°", pct, avg)
            }
            return "\(pct)%"
        case .contextual:
            if telemetry.externalConnected {
                return String(format: "%d%% %.0fW", pct, abs(telemetry.batteryPowerWatts))
            } else if let formatted = formattedTime(telemetry.timeRemainingMinutes) {
                return "\(pct)% \(formatted)"
            }
            return "\(pct)%"
        }
    }

    private func formattedTime(_ minutes: Int) -> String? {
        guard minutes > 0 && minutes < 1440 else { return nil }
        let h = minutes / 60
        let m = minutes % 60
        return String(format: "%d:%02d", h, m)
    }
}
