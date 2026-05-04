import AppKit
import SwiftUI

extension Notification.Name {
    static let shortcutRecorderDidChangeRecording = Notification.Name("ShortcutRecorderDidChangeRecording")
}

struct ShortcutRecorderField: NSViewRepresentable {
    @Binding var shortcut: String

    func makeCoordinator() -> Coordinator {
        Coordinator(shortcut: $shortcut)
    }

    func makeNSView(context: Context) -> RecorderTextField {
        let textField = RecorderTextField()
        textField.onShortcutChange = { context.coordinator.shortcut.wrappedValue = $0 }
        textField.update(shortcut: shortcut)
        return textField
    }

    func updateNSView(_ nsView: RecorderTextField, context: Context) {
        nsView.onShortcutChange = { context.coordinator.shortcut.wrappedValue = $0 }
        nsView.update(shortcut: shortcut)
    }

    final class Coordinator {
        var shortcut: Binding<String>

        init(shortcut: Binding<String>) {
            self.shortcut = shortcut
        }
    }
}

final class RecorderTextField: NSTextField {
    var onShortcutChange: ((String) -> Void)?

    private var shortcutValue = ""
    private var isRecordingShortcut = false
    private var currentModifiers: NSEvent.ModifierFlags = []

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    func update(shortcut: String) {
        shortcutValue = shortcut
        if !isRecordingShortcut {
            updateDisplayText()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        let becameFirstResponder = super.becomeFirstResponder()
        if becameFirstResponder {
            isRecordingShortcut = true
            currentModifiers = []
            NotificationCenter.default.post(
                name: .shortcutRecorderDidChangeRecording,
                object: self,
                userInfo: ["isRecording": true]
            )
            updateDisplayText()
        }
        return becameFirstResponder
    }

    override func resignFirstResponder() -> Bool {
        let resignedFirstResponder = super.resignFirstResponder()
        if resignedFirstResponder {
            isRecordingShortcut = false
            currentModifiers = []
            NotificationCenter.default.post(
                name: .shortcutRecorderDidChangeRecording,
                object: self,
                userInfo: ["isRecording": false]
            )
            updateDisplayText()
        }
        return resignedFirstResponder
    }

    override func keyDown(with event: NSEvent) {
        guard isRecordingShortcut else {
            super.keyDown(with: event)
            return
        }

        let modifiers = normalizedModifiers(from: event.modifierFlags)

        if event.keyCode == 53, modifiers.isEmpty {
            window?.makeFirstResponder(nil)
            return
        }

        guard let keyToken = keyToken(for: event) else {
            NSSound.beep()
            return
        }

        let recordedShortcut = shortcutString(modifiers: modifiers, keyToken: keyToken)
        shortcutValue = recordedShortcut
        onShortcutChange?(recordedShortcut)
        window?.makeFirstResponder(nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecordingShortcut else { return false }
        keyDown(with: event)
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecordingShortcut else { return }
        currentModifiers = normalizedModifiers(from: event.modifierFlags)
        updateDisplayText()
    }

    private func configure() {
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        alignment = .left
        lineBreakMode = .byTruncatingTail
        maximumNumberOfLines = 1
        usesSingleLineMode = true
        font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateDisplayText()
    }

    private func updateDisplayText() {
        if isRecordingShortcut {
            let modifierDisplay = displayString(for: currentModifiers)
            stringValue = modifierDisplay.isEmpty ? "Type shortcut" : "\(modifierDisplay)…"
            textColor = .controlAccentColor
        } else {
            stringValue = shortcutValue.isEmpty ? "Not set" : displayString(for: shortcutValue)
            textColor = shortcutValue.isEmpty ? .secondaryLabelColor : .labelColor
        }
    }

    private func normalizedModifiers(from flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.command, .shift, .option, .control])
    }

    private func keyToken(for event: NSEvent) -> String? {
        switch event.keyCode {
        case 51, 117:
            return "delete"
        case 36:
            return "return"
        case 48:
            return "tab"
        case 49:
            return "space"
        case 53:
            return "escape"
        case 123:
            return "left"
        case 124:
            return "right"
        case 125:
            return "down"
        case 126:
            return "up"
        default:
            guard let characters = event.charactersIgnoringModifiers?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  let character = characters.first else {
                return nil
            }
            return String(character).lowercased()
        }
    }

    private func shortcutString(modifiers: NSEvent.ModifierFlags, keyToken: String) -> String {
        var components: [String] = []

        if modifiers.contains(.command) {
            components.append("cmd")
        }
        if modifiers.contains(.shift) {
            components.append("shift")
        }
        if modifiers.contains(.option) {
            components.append("opt")
        }
        if modifiers.contains(.control) {
            components.append("ctrl")
        }

        components.append(keyToken)
        return components.joined(separator: "+")
    }

    private func displayString(for shortcut: String) -> String {
        let tokens = shortcut
            .split(separator: "+")
            .map(String.init)

        let formatted = tokens.map { token -> String in
            switch token {
            case "cmd":
                return "⌘"
            case "shift":
                return "⇧"
            case "opt":
                return "⌥"
            case "ctrl":
                return "⌃"
            case "delete":
                return "⌫"
            case "return":
                return "↩"
            case "tab":
                return "⇥"
            case "space":
                return "Space"
            case "escape":
                return "⎋"
            case "left":
                return "←"
            case "right":
                return "→"
            case "up":
                return "↑"
            case "down":
                return "↓"
            default:
                return token.uppercased()
            }
        }

        return formatted.joined()
    }

    private func displayString(for modifiers: NSEvent.ModifierFlags) -> String {
        var parts: [String] = []

        if modifiers.contains(.command) {
            parts.append("⌘")
        }
        if modifiers.contains(.shift) {
            parts.append("⇧")
        }
        if modifiers.contains(.option) {
            parts.append("⌥")
        }
        if modifiers.contains(.control) {
            parts.append("⌃")
        }

        return parts.joined()
    }
}
