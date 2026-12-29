import AppKit
import Darwin
import Foundation

/// Observes sleep, wake, power-off, display topology changes, and UNIX termination signals.
@MainActor
final class SystemLifecycleObserver {
    var onWillSleep: (() -> Void)?
    var onDidWake: (() -> Void)?
    var onWillPowerOff: (() -> Void)?
    var onDisplayConfigurationChanged: (() -> Void)?
    var onSignalTerminate: (() -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []

    func start() {
        stop()

        let wsCenter = NSWorkspace.shared.notificationCenter

        let sleepObs = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onWillSleep?() }
        }

        let wakeObs = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onDidWake?() }
        }

        let powerOffObs = wsCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onWillPowerOff?() }
        }

        workspaceObservers = [sleepObs, wakeObs, powerOffObs]

        appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onDisplayConfigurationChanged?() }
        }

        installSignalHandler(for: SIGINT)
        installSignalHandler(for: SIGTERM)
    }

    func stop() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        if let appObserver {
            NotificationCenter.default.removeObserver(appObserver)
            self.appObserver = nil
        }

        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
    }

    private func installSignalHandler(for sig: Int32) {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler { [weak self] in
            self?.onSignalTerminate?()
            NSApp.terminate(nil)
        }
        source.resume()
        signalSources.append(source)
    }
}
