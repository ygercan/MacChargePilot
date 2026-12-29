import AppKit
import Carbon.HIToolbox
import MacChargePilotCore
import SwiftUI

/// Lightweight SwiftUI recorder for Carbon global shortcuts (>= 2 modifiers + 1 non-modifier key).
struct ShortcutRecorderView: View {
    @Binding var shortcut: GlobalHotkey
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var validationNote: String?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? L10n.tr("shortcut.press") : shortcut.displayString)
                    .font(.caption.weight(.medium).monospaced())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
            }
            .adaptiveSecondaryButtonStyle()
            .controlSize(.small)
            .accessibilityLabel(L10n.tr("shortcut.accessibility"))

            if let validationNote {
                Text(validationNote)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        validationNote = nil
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            var carbonMask: UInt32 = 0
            var display = ""
            if flags.contains(.control) {
                carbonMask |= GlobalHotkey.controlKeyMask
                display += "⌃"
            }
            if flags.contains(.option) {
                carbonMask |= GlobalHotkey.optionKeyMask
                display += "⌥"
            }
            if flags.contains(.shift) {
                carbonMask |= GlobalHotkey.shiftKeyMask
                display += "⇧"
            }
            if flags.contains(.command) {
                carbonMask |= GlobalHotkey.cmdKeyMask
                display += "⌘"
            }

            let keyLabel = (event.charactersIgnoringModifiers ?? "").uppercased()
            display += keyLabel

            let candidate = GlobalHotkey(
                keyCode: UInt32(event.keyCode),
                carbonModifiers: carbonMask,
                displayString: display
            )

            if candidate.isValid {
                shortcut = candidate
                validationNote = nil
                stopRecording()
            } else {
                validationNote = L10n.tr("shortcut.hint_modifiers")
            }
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
