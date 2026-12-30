import AppKit
import SwiftUI

/// Singleton AppKit window controller for Settings and Onboarding windows.
@MainActor
final class AppWindowController {
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    func openSettings(coordinator: ChargePilotCoordinator, initialSection: SettingsSection = .general) {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let contentView = SettingsView(coordinator: coordinator, initialSection: initialSection)
        let hostingController = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = L10n.tr("window.settings.title")
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        settingsWindow = window
    }

    func openOnboarding(coordinator: ChargePilotCoordinator) {
        if let existing = onboardingWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let contentView = OnboardingView(
            coordinator: coordinator,
            onDismiss: { [weak self] in
                self?.onboardingWindow?.close()
            }
        )
        let hostingController = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = L10n.tr("window.onboarding.title")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        onboardingWindow = window
    }
}
