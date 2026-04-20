import AppKit
import SwiftUI

@MainActor
final class CaptionViewModel: ObservableObject {
    private struct PersistedSettings: Codable {
        var isSpeakerEnabled: Bool
        var isWrapEnabled: Bool
        var isPinned: Bool
        var theme: String
        var fontSize: Double
        var fontStyle: String
        var backgroundOpacity: Double
        var unsafeWordsText: String?
    }

    private enum WindowStateKey {
        static let frameAutosaveName = "MacCaption.MainWindow"
    }

    private enum SettingsStorage {
        static let folderName = "MacCaption"
        static let fileName = "settings.json"
    }

    private enum CaptionCensorDefaults {
        static let unsafeWordsText = "korea\nkorean\nsex\nnsfw\nfuck"
    }

    enum Theme: String {
        case light
        case dark

        mutating func toggle() {
            self = self == .light ? .dark : .light
        }
    }

    enum FontStyle: String, CaseIterable, Identifiable {
        case sans
        case rounded
        case serif
        case monospaced

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .sans:
                return "Sans"
            case .rounded:
                return "Rounded"
            case .serif:
                return "Serif"
            case .monospaced:
                return "Mono"
            }
        }
    }

    @Published var transcript = "Captions will appear here once screen recording and speech permissions are granted." {
        didSet {
            refreshDisplayedTranscript()
        }
    }
    @Published var status = "Ready to capture the default Mac audio output."
    @Published var isSpeakerEnabled = true {
        didSet {
            saveSettings()
        }
    }
    @Published var isWrapEnabled = true {
        didSet {
            refreshDisplayedTranscript()
            saveSettings()
        }
    }
    @Published var isPinned = false {
        didSet {
            saveSettings()
        }
    }
    @Published var isTypingEnabled = false
    @Published var isSettingsPresented = false
    @Published var theme: Theme = .light {
        didSet {
            applyTheme()
            saveSettings()
        }
    }
    @Published var fontSize: Double = 27 {
        didSet {
            saveSettings()
        }
    }
    @Published var fontStyle: FontStyle = .rounded {
        didSet {
            saveSettings()
        }
    }
    @Published var outputLevels = Array(repeating: 0.0, count: 32)
    @Published private(set) var displayedTranscript = "Captions will appear here once screen recording and speech permissions are granted."
    @Published var backgroundOpacity = 0.72 {
        didSet {
            updateWindowBackground()
            saveSettings()
        }
    }
    @Published var unsafeWordsText = CaptionCensorDefaults.unsafeWordsText {
        didSet {
            rebuildUnsafeWordRegex()
            refreshDisplayedTranscript()
            saveSettings()
        }
    }

    private let captionService = SystemAudioCaptionService()
    private let textInjectionService = TextInjectionService()
    private weak var window: NSWindow?
    private var terminationObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var unsafeWordRegex: NSRegularExpression?
    private var isAwaitingTypingTarget = false
    private var committedTranscript = ""
    private var currentSessionTranscript = ""

    init() {
        captionService.onTranscript = { [weak self] text, isFinal in
            guard let self else { return }
            self.handleIncomingTranscript(text, isFinal: isFinal)
        }

        captionService.onStatus = { [weak self] text in
            self?.status = text
        }

        captionService.onRecognitionSessionRestart = { [weak self] in
            self?.commitCurrentTranscriptSession()
        }

        captionService.onAudioLevel = { [weak self] level in
            self?.pushOutputLevel(level)
        }

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.persistStateBeforeExit()
            }
        }

        loadSettings()
        rebuildUnsafeWordRegex()
        refreshDisplayedTranscript()
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
    }

    func handleAppear() {
        if isSpeakerEnabled {
            Task {
                await startCaptions()
            }
        }
    }

    func attach(window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        configure(window: window)
        restoreWindowFrameIfNeeded(window)
        observeWindowClose(window)
        updatePinState()
        applyTheme()
        updateWindowBackground()
    }

    func toggleSpeaker() {
        isSpeakerEnabled.toggle()
        Task {
            if isSpeakerEnabled {
                await startCaptions()
            } else {
                await stopCaptions()
            }
        }
    }

    func toggleTheme() {
        theme.toggle()
        applyTheme()
    }

    func togglePin() {
        isPinned.toggle()
        updatePinState()
    }

    func toggleTyping() {
        if isTypingEnabled {
            isTypingEnabled = false
            isAwaitingTypingTarget = false
            textInjectionService.clearCapturedInput()
            status = "Typing output is off."
            return
        }

        guard textInjectionService.requestAccess(prompt: true) else {
            isTypingEnabled = false
            status = "Enable Accessibility access for MacCaption to type into other apps."
            return
        }

        isTypingEnabled = true
        isAwaitingTypingTarget = true
        textInjectionService.clearCapturedInput()
        status = "Type is on. Click the target text field, then captions will sync there."
    }

    func clearTranscript() {
        resetTranscriptState()
        transcript = ""
        outputLevels = Array(repeating: 0.0, count: outputLevels.count)
        captionService.clearDisplayedTranscript()
        syncFocusedInputIfNeeded()
        status = isSpeakerEnabled
            ? "Capturing the default Mac audio output."
            : "Speaker is paused."
    }

    func saveTranscript() {
        let textToSave = displayedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !textToSave.isEmpty else {
            status = "There are no captions to save yet."
            return
        }

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.plainText]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = defaultTranscriptFilename()

        guard savePanel.runModal() == .OK, let url = savePanel.url else {
            status = "Save canceled."
            return
        }

        do {
            try textToSave.write(to: url, atomically: true, encoding: .utf8)
            status = "Saved captions to \(url.lastPathComponent)."
        } catch {
            status = "Failed to save captions."
        }
    }

    func resetUnsafeWordsToDefault() {
        unsafeWordsText = CaptionCensorDefaults.unsafeWordsText
    }

    private func configure(window: NSWindow) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.toolbar = nil
        window.titleVisibility = .hidden
        window.hasShadow = true
    }

    private func restoreWindowFrameIfNeeded(_ window: NSWindow) {
        let autosaveName = NSWindow.FrameAutosaveName(WindowStateKey.frameAutosaveName)
        window.setFrameAutosaveName(autosaveName)
        _ = window.setFrameUsingName(autosaveName)
    }

    private func observeWindowClose(_ window: NSWindow) {
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.persistStateBeforeExit()
            }
        }
    }

    private func updatePinState() {
        window?.level = isPinned ? .floating : .normal
        status = isPinned
            ? "Pinned above other windows."
            : (isSpeakerEnabled ? "Capturing the default Mac audio output." : "Speaker is paused.")
    }

    private func applyTheme() {
        window?.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
    }

    private func updateWindowBackground() {
        window?.alphaValue = 1.0
    }

    private func handleIncomingTranscript(_ text: String, isFinal: Bool) {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            transcript = buildTranscript()
            syncFocusedInputIfNeeded()
            return
        }

        currentSessionTranscript = normalized
        if isFinal {
            commitCurrentTranscriptSession()
        } else {
            transcript = buildTranscript()
            syncFocusedInputIfNeeded()
        }
    }

    private func commitCurrentTranscriptSession() {
        guard !currentSessionTranscript.isEmpty else { return }

        if committedTranscript.isEmpty {
            committedTranscript = currentSessionTranscript
        } else {
            committedTranscript += " " + currentSessionTranscript
        }

        currentSessionTranscript = ""
        transcript = buildTranscript()
        syncFocusedInputIfNeeded()
    }

    private func buildTranscript() -> String {
        if committedTranscript.isEmpty {
            return currentSessionTranscript
        }
        if currentSessionTranscript.isEmpty {
            return committedTranscript
        }
        return committedTranscript + " " + currentSessionTranscript
    }

    private func resetTranscriptState() {
        committedTranscript = ""
        currentSessionTranscript = ""
    }

    private func refreshDisplayedTranscript() {
        let censoredTranscript = censorHiddenWords(in: transcript)

        if isWrapEnabled {
            displayedTranscript = censoredTranscript.replacingOccurrences(
                of: #"([.?!])\s+"#,
                with: "$1\n",
                options: .regularExpression
            )
        } else {
            displayedTranscript = censoredTranscript
        }
    }

    private func censorHiddenWords(in text: String) -> String {
        guard let unsafeWordRegex else { return text }

        let nsText = text as NSString
        let mutableText = NSMutableString(string: text)
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = unsafeWordRegex.matches(in: text, range: fullRange)

        for match in matches.reversed() {
            let hiddenText = String(repeating: "*", count: match.range.length)
            mutableText.replaceCharacters(in: match.range, with: hiddenText)
        }

        return mutableText as String
    }

    private func rebuildUnsafeWordRegex() {
        let unsafeWords = unsafeWordsText
            .components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !unsafeWords.isEmpty else {
            unsafeWordRegex = nil
            return
        }

        let alternatives = unsafeWords
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let pattern = #"\b[\p{L}\p{N}_'-]*(?:"# + alternatives + #")[\p{L}\p{N}_'-]*\b"#
        unsafeWordRegex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private func loadSettings() {
        guard let settingsURL = settingsFileURL(),
              let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(PersistedSettings.self, from: data) else {
            return
        }

        isSpeakerEnabled = settings.isSpeakerEnabled
        isWrapEnabled = settings.isWrapEnabled
        isPinned = settings.isPinned
        fontSize = settings.fontSize
        backgroundOpacity = settings.backgroundOpacity
        unsafeWordsText = settings.unsafeWordsText ?? CaptionCensorDefaults.unsafeWordsText

        if let savedTheme = Theme(rawValue: settings.theme) {
            theme = savedTheme
        }

        if let savedFontStyle = FontStyle(rawValue: settings.fontStyle) {
            fontStyle = savedFontStyle
        }
    }

    private func saveSettings() {
        guard let settingsURL = settingsFileURL() else { return }

        let settings = PersistedSettings(
            isSpeakerEnabled: isSpeakerEnabled,
            isWrapEnabled: isWrapEnabled,
            isPinned: isPinned,
            theme: theme.rawValue,
            fontSize: fontSize,
            fontStyle: fontStyle.rawValue,
            backgroundOpacity: backgroundOpacity,
            unsafeWordsText: unsafeWordsText
        )

        do {
            let data = try JSONEncoder().encode(settings)
            let directoryURL = settingsURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: nil
            )
            try data.write(to: settingsURL, options: .atomic)
        } catch {
            status = "Failed to save settings."
        }
    }

    private func persistStateBeforeExit() {
        saveSettings()
        UserDefaults.standard.synchronize()
    }

    private func settingsFileURL() -> URL? {
        guard let applicationSupportURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }

        return applicationSupportURL
            .appendingPathComponent(SettingsStorage.folderName, isDirectory: true)
            .appendingPathComponent(SettingsStorage.fileName, isDirectory: false)
    }

    private func defaultTranscriptFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "MacCaption-\(formatter.string(from: Date())).txt"
    }

    private func syncFocusedInputIfNeeded() {
        guard isTypingEnabled else { return }

        if isAwaitingTypingTarget {
            let captured = textInjectionService.captureFocusedInput(
                ignoring: ProcessInfo.processInfo.processIdentifier
            )
            if captured {
                isAwaitingTypingTarget = false
                status = "Typing output is on. The focused input will mirror the caption text."
            } else {
                return
            }
        }

        let didSync = textInjectionService.syncCapturedInput(with: displayedTranscript)
        if !didSync {
            isTypingEnabled = false
            isAwaitingTypingTarget = false
            textInjectionService.clearCapturedInput()
            status = "Typing stopped. Re-focus the target field and turn on Type again."
        }
    }

    private func startCaptions() async {
        status = "Requesting screen recording and speech permissions..."
        await captionService.start()
    }

    private func stopCaptions() async {
        await captionService.stop()
        outputLevels = Array(repeating: 0.0, count: outputLevels.count)
        status = "Speaker is paused."
    }

    private func pushOutputLevel(_ level: Double) {
        let easedLevel = min(max(level, 0), 1)
        if outputLevels.isEmpty {
            outputLevels = [easedLevel]
            return
        }

        outputLevels.removeFirst()
        outputLevels.append(easedLevel)
    }
}
