import AppKit
import MacChargePilotCore
import SwiftUI
import UserNotifications

enum AlertSeverity {
    case info
    case warning
    case critical

    var tintColor: Color {
        switch self {
        case .info: return MacSignatureStyle.accent
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var symbolName: String {
        switch self {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "battery.25percent"
        }
    }
}

/// Non-intrusive Liquid Glass floating HUD banner + optional macOS notification delivery.
@MainActor
final class AlertBannerController {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var lastAlertTimes: [String: Date] = [:]

    func post(
        key: String,
        title: String,
        message: String,
        severity: AlertSeverity,
        style: AlertStyle,
        cooldownSeconds: TimeInterval = 300
    ) {
        guard style != .off else { return }

        let now = Date()
        if let last = lastAlertTimes[key], now.timeIntervalSince(last) < cooldownSeconds {
            return
        }
        lastAlertTimes[key] = now

        if style == .liquidGlassHUD || style == .both {
            showFloatingHUD(title: title, message: message, severity: severity)
        }
        if style == .systemNotification || style == .both {
            postSystemNotification(id: key, title: title, message: message)
        }
    }

    func showTestAlert(style: AlertStyle) {
        let effectiveStyle: AlertStyle = style == .off ? .liquidGlassHUD : style
        lastAlertTimes.removeValue(forKey: "test-alert")
        post(
            key: "test-alert",
            title: "MacChargePilot Alert Test",
            message: "Floating HUD alerts are active and respect Reduce Motion & Transparency.",
            severity: .info,
            style: effectiveStyle,
            cooldownSeconds: 0
        )
    }

    func dismissHUD() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
    }

    private func showFloatingHUD(title: String, message: String, severity: AlertSeverity) {
        let content = FloatingHUDView(
            title: title,
            message: message,
            severity: severity,
            onDismiss: { [weak self] in
                self?.dismissHUD()
            }
        )

        let hosting = NSHostingController(rootView: content)
        let targetPanel: NSPanel
        if let existing = panel {
            existing.contentViewController = hosting
            targetPanel = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 68),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isFloatingPanel = true
            created.level = .statusBar
            created.backgroundColor = .clear
            created.isOpaque = false
            created.hasShadow = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            created.contentViewController = hosting
            panel = created
            targetPanel = created
        }

        hosting.view.layoutSubtreeIfNeeded()
        let fitted = hosting.view.fittingSize
        let width = max(300, min(400, fitted.width))
        let height = max(56, fitted.height)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            let x = visible.midX - width / 2.0
            let y = visible.maxY - height - 16
            targetPanel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }

        targetPanel.orderFrontRegardless()

        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 5_500_000_000)
                self?.dismissHUD()
            } catch {
                // Cancelled.
            }
        }
    }

    private func postSystemNotification(id: String, title: String, message: String) {
        // Guard against running outside a signed `.app` bundle (e.g. raw `swift run`).
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = message
            content.sound = .default
            let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
            center.add(request, withCompletionHandler: nil)
        }
    }
}

private struct FloatingHUDView: View {
    let title: String
    let message: String
    let severity: AlertSeverity
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: severity.symbolName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(severity.tintColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss alert")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minWidth: 300, maxWidth: 380)
        .adaptiveHUDSurface(tint: severity.tintColor)
        .contentShape(Rectangle())
        .onTapGesture {
            onDismiss()
        }
    }
}
