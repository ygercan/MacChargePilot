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
                    Text(L10n.tr("app.name"))
                        .font(.title2.bold())
                    Text(L10n.tr("onboarding.subtitle"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                modeCard(
                    title: L10n.tr("onboarding.native.title"),
                    badge: L10n.tr("onboarding.native.badge"),
                    badgeColor: .green,
                    bullets: [
                        L10n.tr("onboarding.native.b1"),
                        L10n.tr("onboarding.native.b2"),
                        L10n.tr("onboarding.native.b3"),
                        L10n.tr("onboarding.native.b4")
                    ]
                )

                modeCard(
                    title: L10n.tr("onboarding.full.title"),
                    badge: L10n.tr("onboarding.full.badge"),
                    badgeColor: MacSignatureStyle.accent,
                    bullets: [
                        L10n.tr("onboarding.full.b1"),
                        L10n.tr("onboarding.full.b2"),
                        L10n.tr("onboarding.full.b3"),
                        L10n.tr("onboarding.full.b4")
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
                L10n.tr("onboarding.launch_at_login"),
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

            Text(L10n.tr("onboarding.privacy_note"))
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack {
                Button(L10n.tr("onboarding.continue_native")) {
                    coordinator.settings.hasCompletedOnboarding = true
                    onDismiss()
                }
                .adaptiveSecondaryButtonStyle()

                Spacer()

                if coordinator.capabilities.isHelperConnected {
                    Button(L10n.tr("common.done")) {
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
                                Text(L10n.tr("onboarding.installing"))
                            }
                        } else {
                            Text(L10n.tr("onboarding.install_helper"))
                        }
                    }
                    .adaptivePrimaryButtonStyle()
                    .disabled(coordinator.isInstallingHelper)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private var statusLine: String {
        if coordinator.capabilities.isHelperConnected {
            return L10n.fmt("onboarding.status.helper_connected", coordinator.activeBackend.localizedDisplayName)
        }
        if coordinator.powerUISupported {
            return L10n.tr("onboarding.status.native_supported")
        }
        return L10n.tr("onboarding.status.telemetry_ready")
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
