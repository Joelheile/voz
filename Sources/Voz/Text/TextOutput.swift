import AppKit

@MainActor
final class TextOutput {
    private static let pasteDelay: TimeInterval = 0.05

    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// Every dictation stays on the clipboard, so text whose paste lands nowhere isn't lost
    func deliver(_ text: String) async {
        copy(text)
        guard settings.insertIntoApp else { return }
        guard AXIsProcessTrusted() else {
            Log.app.error("Accessibility not granted, text copied but not pasted")
            Analytics.report(.accessibilityDenied)
            return
        }
        guard let pasteKeyCode = KeyboardLayout.keyCode(producing: "v") else {
            Log.app.error("No key produces v on the current keyboard layout, text copied but not pasted")
            Analytics.report(.noPasteKey)
            return
        }
        try? await Task.sleep(for: .seconds(Self.pasteDelay))
        Self.post(keyCode: CGKeyCode(pasteKeyCode), flags: .maskCommand)
    }

    func press(_ chord: KeyChord) {
        guard AXIsProcessTrusted() else {
            Log.app.error("Accessibility not granted, key press skipped")
            return
        }
        guard let code = chord.keyCode else {
            Log.app.error("No key on the current keyboard layout produces \(String(describing: chord.key), privacy: .public)")
            return
        }
        Self.post(keyCode: CGKeyCode(code), flags: chord.modifiers.eventFlags)
    }

    func copy(_ text: String) {
        MainThreadActivity.during("clipboard_write") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    private static func post(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
