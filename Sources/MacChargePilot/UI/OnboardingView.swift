import MacChargePilotCore
import SwiftUI

/// First-launch setup window comparing Zero-Root Native PowerUI and optional Privileged Helper modes.
struct OnboardingView: View {
    @ObservedObject var coordinator: ChargePilotCoordinator
    @ObservedObject private var launchAtLoginService: LaunchAtLoginService
    let onDismiss: () -> Void

    init(coordinator: ChargePilotCoordinator, onDismiss: @escaping () -> Void) {
        self.coordinator = coordinator
        self._launchAtLoginService = ObservedObject(wrappedValue: coordinator.launchAtLoginService)
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(MacSignatureStyle.accent)

                VStack(alignment: .leading, spacing: 3) {
                    Text("MacChargePilot")
                        .font(.title2.bold())
                    Text("Choose how you want to protect your Apple Silicon battery.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                modeCard(
                    title: "Native Mode",
                    badge: "Zero Root",
                    badgeColor: .green,
                    bullets: [
                        "Uses macOS 26.4+ PowerUI (80–100%)",
                        "Live watts, 3-cell temps & USB-PD X-Ray",
                        "Local health history & Swift Charts",
                        "Custom battery & unplug alerts"
                    ]
                )

                modeCard(
                    title: "Full SMC Mode",
                    badge: "Optional Helper",
                    badgeColor: MacSignatureStyle.accent,
                    bullets: [
                        "20–100% custom limit & true AC Bypass",
                        "Sailing Mode & Heat Protection",
                        "Forced Discharge & 5-step Calibration",
                        "MagSafe 3 LED & instant Auto LPM"
                    ]
                )
            }

            HStack(spacing: 8) {
                Image(systemName: coordinator.capabilities.isHelperConnected ? "checkmark.circle.fill" : "cpu")
                    .foregroundStyle(coordinator.capabilities.isHelperConnected ? .green : .secondary)
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(10)
            .adaptiveCardSurface(fillOpacity: 0.08, strokeOpacity: 0.14, cornerRadius: 10)

            Toggle(
                "Launch at Login (off by default)",
                isOn: Binding(
                    get: { launchAtLoginService.isEnabled },
                    set: { launchAtLoginService.setEnabled($0) }
                )
            )
            .font(.callout)

            if let error = launchAtLoginService.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Text("Zero telemetry. No background network traffic unless you enable weekly update checks in Settings.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack {
                Button("Continue in Native Mode") {
                    coordinator.settings.hasCompletedOnboarding = true
                    onDismiss()
                }
                .adaptiveSecondaryButtonStyle()

                Spacer()

                if coordinator.capabilities.isHelperConnected {
                    Button("Done") {
                        coordinator.settings.hasCompletedOnboarding = true
                        onDismiss()
                    }
                    .adaptivePrimaryButtonStyle()
                } else {
                    Button {
                        coordinator.installPrivilegedHelper()
                    } label: {
                        if coordinator.isInstallingHelper {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Installing…")
                            }
                        } else {
                            Text("Install Privileged Helper…")
                        }
                    }
                    .adaptivePrimaryButtonStyle()
                    .disabled(coordinator.isInstallingHelper)
                }
            }
        }
        .padding(24)
        .frame(width: 540)
    }

    private var statusLine: String {
        if coordinator.capabilities.isHelperConnected {
            return "Helper connected • Active backend: \(coordinator.activeBackend.displayName)"
        }
        if coordinator.powerUISupported {
            return "Detected: Native PowerUI Charge Limit supported on this Mac."
        }
        return "Detected: Telemetry ready. Install the optional helper to control charging."
    }

    private func modeCard(title: String, badge: String, badgeColor: Color, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(badgeColor.opacity(0.14)))
            }

            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.caption2.bold())
                        .foregroundStyle(badgeColor)
                        .padding(.top, 2)
                    Text(bullet)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .adaptiveCardSurface(tint: badgeColor, fillOpacity: 0.06, strokeOpacity: 0.18, cornerRadius: 12)
    }
}
