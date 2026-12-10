import SwiftUI
import AppKit


struct ShortcutRecorder: View {
    let id: String
    let label: String
    let shortcut: String?
    @Binding var recordingShortcutID: String?
    let onChange: (String?) -> Void

    private var isRecording: Bool { recordingShortcutID == id }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Button(action: { recordingShortcutID = id }) {
                Text(isRecording ? "Recording… (Esc to cancel)" : (shortcut ?? "Click to set"))
            }
            .buttonStyle(.bordered)
            .disabled(isRecording)

            KeyboardCaptureView(
                isActive: isRecording,
                onCommit: { combo in
                    recordingShortcutID = nil
                    onChange(combo)
                },
                onCancel: { recordingShortcutID = nil },
                onClear: {
                    recordingShortcutID = nil
                    onChange(nil)
                }
            )
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}


struct KeyboardCaptureView: NSViewRepresentable {
    let isActive: Bool
    let onCommit: (String) -> Void
    let onCancel: () -> Void
    let onClear: () -> Void

    func makeNSView(context: Context) -> KeyboardCaptureHost {
        let view = KeyboardCaptureHost()
        view.isActive = isActive
        view.onCommit = onCommit
        view.onCancel = onCancel
        view.onClear = onClear
        return view
    }

    func updateNSView(_ nsView: KeyboardCaptureHost, context: Context) {
        nsView.onCommit = onCommit
        nsView.onCancel = onCancel
        nsView.onClear = onClear
        nsView.isActive = isActive
    }
}

final class KeyboardCaptureHost: NSView {
    var onCommit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onClear: (() -> Void)?

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            isActive ? beginCapturing() : endCapturing()
        }
    }

    private var monitor: Any?

    private let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5",
        97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12"
    ]

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func beginCapturing() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event -> NSEvent? in
            guard let self = self, self.isActive else { return event }
            return self.handle(event)
        }
    }

    private func endCapturing() {
        if let monitor = monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == 53 {
            endCapturing()
            onCancel?()
            return nil
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            endCapturing()
            onClear?()
            return nil
        }
        guard let combo = comboString(for: event) else {
            return nil
        }
        endCapturing()
        onCommit?(combo)
        return nil
    }

    private func comboString(for event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else { return nil }

        var result = ""
        if flags.contains(.control) { result += "\u{2303}" }
        if flags.contains(.option) { result += "\u{2325}" }
        if flags.contains(.shift) { result += "\u{21E7}" }
        if flags.contains(.command) { result += "\u{2318}" }

        guard let glyph = keyGlyph(for: event) else { return nil }
        return result + glyph
    }

    private func keyGlyph(for event: NSEvent) -> String? {
        if let functionKey = functionKeys[event.keyCode] {
            return functionKey
        }
        let characters = event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard characters.count == 1, let first = characters.first else { return nil }
        guard first.isLetter || first.isNumber else { return nil }
        return characters
    }
}
