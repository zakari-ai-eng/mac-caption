import AppKit
import SwiftUI

@MainActor
final class CaptionViewModel: ObservableObject {
    struct CaptionBoard: Identifiable, Codable, Equatable {
        var id: UUID
        var title: String
        var committedTranscript: String
        var currentSessionTranscript: String
        var outputLevels: [Double]

        func combinedTranscript() -> String {
            if committedTranscript.isEmpty {
                return currentSessionTranscript
            }
            if currentSessionTranscript.isEmpty {
                return committedTranscript
            }
            return committedTranscript + " " + currentSessionTranscript
        }
    }

    struct Hotkey: Equatable {
        let key: KeyEquivalent
        let modifiers: EventModifiers
    }

    enum HotkeyAction: String, CaseIterable, Identifiable {
        case clear
        case save
        case pin
        case newTab
        case closeCurrentTab

        var id: String { rawValue }

        var title: String {
            switch self {
            case .clear:
                return "Clear"
            case .save:
                return "Save"
            case .pin:
                return "Pin Toggle"
            case .newTab:
                return "New Tab"
            case .closeCurrentTab:
                return "Close Current Tab"
            }
        }
    }

    private struct PersistedSettings: Codable {
        var isSpeakerEnabled: Bool
        var isWrapEnabled: Bool
        var isPinned: Bool
        var theme: String
        var fontSize: Double
        var fontStyle: String
        var backgroundOpacity: Double
        var isToolbarCollapsed: Bool?
        var tabDisplayLimit: Int?
        var clearShortcut: String?
        var saveShortcut: String?
        var pinShortcut: String?
        var newTabShortcut: String?
        var closeCurrentTabShortcut: String?
        var unsafeWordsText: String?
        var boards: [CaptionBoard]?
        var selectedBoardID: UUID?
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

    private enum HotkeyDefaults {
        static let clear = "shift+delete"
        static let save = "cmd+s"
        static let pin = "cmd+p"
        static let newTab = "cmd+t"
        static let closeCurrentTab = "cmd+w"
    }

    private static let initialBoard = makeDefaultBoard()

    private struct WorkspaceSnapshot {
        let boards: [CaptionBoard]
        let selectedBoardID: UUID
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

    private static func makeDefaultBoard() -> CaptionBoard {
        CaptionBoard(
            id: UUID(),
            title: "Board 1",
            committedTranscript: "",
            currentSessionTranscript: "",
            outputLevels: Array(repeating: 0.0, count: 32)
        )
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
    @Published var isClearConfirmationPresented = false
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
    @Published private(set) var boards = [CaptionViewModel.initialBoard]
    @Published var selectedBoardID = CaptionViewModel.initialBoard.id {
        didSet {
            syncFromSelectedBoard()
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
    @Published var isToolbarCollapsed = false {
        didSet {
            saveSettings()
        }
    }
    @Published var tabDisplayLimit = 4 {
        didSet {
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
    @Published var clearShortcut = HotkeyDefaults.clear {
        didSet { saveSettings() }
    }
    @Published var saveShortcut = HotkeyDefaults.save {
        didSet { saveSettings() }
    }
    @Published var pinShortcut = HotkeyDefaults.pin {
        didSet { saveSettings() }
    }
    @Published var newTabShortcut = HotkeyDefaults.newTab {
        didSet { saveSettings() }
    }
    @Published var closeCurrentTabShortcut = HotkeyDefaults.closeCurrentTab {
        didSet { saveSettings() }
    }

    private let captionService = SystemAudioCaptionService()
    private let textInjectionService = TextInjectionService()
    private weak var window: NSWindow?
    private var terminationObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?
    private var shortcutRecorderObserver: NSObjectProtocol?
    private var hotkeyMonitor: Any?
    private var unsafeWordRegex: NSRegularExpression?
    private var isAwaitingTypingTarget = false
    private var isRecordingShortcutHotkey = false
    private var persistenceTask: Task<Void, Never>?
    private var pendingClearBoardID: UUID?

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

        shortcutRecorderObserver = NotificationCenter.default.addObserver(
            forName: .shortcutRecorderDidChangeRecording,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let isRecording = notification.userInfo?["isRecording"] as? Bool ?? false
            Task { @MainActor [weak self] in
                self?.isRecordingShortcutHotkey = isRecording
            }
        }

        loadSettings()
        rebuildUnsafeWordRegex()
        syncFromSelectedBoard()
    }

    deinit {
        persistenceTask?.cancel()
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
        if let shortcutRecorderObserver {
            NotificationCenter.default.removeObserver(shortcutRecorderObserver)
        }
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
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
        installHotkeyMonitor()
        updateWindowTitle()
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

    func toggleToolbarCollapsed() {
        isToolbarCollapsed.toggle()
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

    func confirmClearTranscript() {
        let boardID = pendingClearBoardID ?? selectedBoardID
        pendingClearBoardID = nil
        clearTranscript(boardID: boardID)
    }

    func clearTranscript(boardID: UUID) {
        let snapshot = makeWorkspaceSnapshot()
        registerUndo(for: snapshot)
        clearBoard(boardID)
        if boardID == selectedBoardID {
            captionService.clearDisplayedTranscript()
        }
        syncFocusedInputIfNeeded()
        status = isSpeakerEnabled
            ? "Capturing the default Mac audio output."
            : "Speaker is paused."
        schedulePersistence()
    }

    func requestClearTranscript(for boardID: UUID? = nil) {
        let targetBoardID = boardID ?? selectedBoardID
        guard hasTranscriptHistory(for: targetBoardID) else {
            status = "There are no captions to clear."
            return
        }

        pendingClearBoardID = targetBoardID
        isClearConfirmationPresented = true
    }

    func createBoard() {
        let snapshot = makeWorkspaceSnapshot()
        registerUndo(for: snapshot)

        let newBoard = CaptionBoard(
            id: UUID(),
            title: nextBoardTitle(),
            committedTranscript: "",
            currentSessionTranscript: "",
            outputLevels: Array(repeating: 0.0, count: 32)
        )

        boards.append(newBoard)
        selectedBoardID = newBoard.id
        if isSpeakerEnabled {
            captionService.clearDisplayedTranscript()
        }
        status = "Created \(newBoard.title). New captions will go there."
        schedulePersistence()
    }

    func selectBoard(_ boardID: UUID) {
        guard boardID != selectedBoardID else { return }
        commitCurrentTranscriptSession()
        selectedBoardID = boardID
        if isSpeakerEnabled {
            captionService.clearDisplayedTranscript()
        }
        status = "Switched to \(selectedBoardTitle)."
    }

    func closeCurrentBoard() {
        closeBoard(selectedBoardID)
    }

    func closeBoard(_ boardID: UUID) {
        guard boards.count > 1 else {
            requestClearTranscript(for: boardID)
            return
        }
        guard let boardIndex = boards.firstIndex(where: { $0.id == boardID }) else { return }

        let snapshot = makeWorkspaceSnapshot()
        registerUndo(for: snapshot)

        let closedBoardTitle = boards[boardIndex].title
        let wasSelected = boardID == selectedBoardID
        boards.remove(at: boardIndex)

        if wasSelected {
            let nextIndex = min(boardIndex, boards.count - 1)
            selectedBoardID = boards[nextIndex].id
            if isSpeakerEnabled {
                captionService.clearDisplayedTranscript()
            }
        } else {
            schedulePersistence()
        }

        syncFromSelectedBoard()
        status = "Closed \(closedBoardTitle)."
        schedulePersistence()
    }

    func renameBoard(_ boardID: UUID, to proposedTitle: String) {
        guard let boardIndex = boards.firstIndex(where: { $0.id == boardID }) else { return }

        let trimmedTitle = proposedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        guard boards[boardIndex].title != trimmedTitle else { return }

        let snapshot = makeWorkspaceSnapshot()
        registerUndo(for: snapshot)
        boards[boardIndex].title = trimmedTitle
        if boardID == selectedBoardID {
            updateWindowTitle()
        }
        status = "Renamed board to \(trimmedTitle)."
        schedulePersistence()
    }

    func saveTranscript(for boardID: UUID? = nil) {
        let targetBoardID = boardID ?? selectedBoardID
        guard let board = boards.first(where: { $0.id == targetBoardID }) else { return }
        let visibleTranscript = formatDisplayedTranscript(for: board.combinedTranscript())
        let textToSave = visibleTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !textToSave.isEmpty else {
            status = "There are no captions to save yet."
            return
        }

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.plainText]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = defaultTranscriptFilename(for: board.title)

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

    func performUndo() {
        window?.undoManager?.undo()
    }

    func performRedo() {
        window?.undoManager?.redo()
    }

    func hotkeyString(for action: HotkeyAction) -> String {
        switch action {
        case .clear:
            return clearShortcut
        case .save:
            return saveShortcut
        case .pin:
            return pinShortcut
        case .newTab:
            return newTabShortcut
        case .closeCurrentTab:
            return closeCurrentTabShortcut
        }
    }

    func setHotkeyString(_ value: String, for action: HotkeyAction) {
        let normalized = normalizeHotkeyString(value)
        switch action {
        case .clear:
            clearShortcut = normalized
        case .save:
            saveShortcut = normalized
        case .pin:
            pinShortcut = normalized
        case .newTab:
            newTabShortcut = normalized
        case .closeCurrentTab:
            closeCurrentTabShortcut = normalized
        }
    }

    func hotkey(for action: HotkeyAction) -> Hotkey? {
        parseHotkey(from: hotkeyString(for: action))
    }

    func resetHotkeysToDefault() {
        clearShortcut = HotkeyDefaults.clear
        saveShortcut = HotkeyDefaults.save
        pinShortcut = HotkeyDefaults.pin
        newTabShortcut = HotkeyDefaults.newTab
        closeCurrentTabShortcut = HotkeyDefaults.closeCurrentTab
    }

    private func configure(window: NSWindow) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.toolbar = nil
        window.titleVisibility = .visible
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

    private func installHotkeyMonitor() {
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
        }

        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleHotkeyEvent(event) ? nil : event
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
            syncFromSelectedBoard()
            syncFocusedInputIfNeeded()
            return
        }

        updateSelectedBoard { board in
            board.currentSessionTranscript = normalized
        }

        if isFinal {
            commitCurrentTranscriptSession()
        } else {
            syncFromSelectedBoard()
            syncFocusedInputIfNeeded()
            schedulePersistence()
        }
    }

    private func commitCurrentTranscriptSession() {
        guard let boardIndex = selectedBoardIndex else { return }
        let currentSessionTranscript = boards[boardIndex].currentSessionTranscript
        guard !currentSessionTranscript.isEmpty else { return }

        if boards[boardIndex].committedTranscript.isEmpty {
            boards[boardIndex].committedTranscript = currentSessionTranscript
        } else {
            boards[boardIndex].committedTranscript += " " + currentSessionTranscript
        }

        boards[boardIndex].currentSessionTranscript = ""
        syncFromSelectedBoard()
        syncFocusedInputIfNeeded()
        schedulePersistence()
    }

    private func hasTranscriptHistory(for boardID: UUID? = nil) -> Bool {
        let targetBoardID = boardID ?? selectedBoardID
        guard let board = boards.first(where: { $0.id == targetBoardID }) else { return false }
        return !board.committedTranscript.isEmpty || !board.currentSessionTranscript.isEmpty
    }

    private var selectedBoardIndex: Int? {
        boards.firstIndex(where: { $0.id == selectedBoardID })
    }

    private var selectedBoardTitle: String {
        boards[selectedBoardIndex ?? 0].title
    }

    private func makeWorkspaceSnapshot() -> WorkspaceSnapshot {
        WorkspaceSnapshot(boards: boards, selectedBoardID: selectedBoardID)
    }

    private func restoreWorkspaceSnapshot(_ snapshot: WorkspaceSnapshot) {
        let redoSnapshot = makeWorkspaceSnapshot()
        registerUndo(for: redoSnapshot)
        boards = snapshot.boards
        selectedBoardID = snapshot.selectedBoardID
        syncFromSelectedBoard()
        syncFocusedInputIfNeeded()
        status = "Restored previous caption board state."
        schedulePersistence()
    }

    private func registerUndo(for snapshot: WorkspaceSnapshot) {
        guard let undoManager = window?.undoManager else { return }

        undoManager.registerUndo(withTarget: self) { target in
            target.restoreWorkspaceSnapshot(snapshot)
        }
        undoManager.setActionName("Caption Change")
    }

    private func clearBoard(_ boardID: UUID) {
        guard let boardIndex = boards.firstIndex(where: { $0.id == boardID }) else { return }
        boards[boardIndex].committedTranscript = ""
        boards[boardIndex].currentSessionTranscript = ""
        boards[boardIndex].outputLevels = Array(repeating: 0.0, count: boards[boardIndex].outputLevels.count)
        if boardID == selectedBoardID {
            syncFromSelectedBoard()
        }
    }

    private func updateSelectedBoard(_ update: (inout CaptionBoard) -> Void) {
        guard let boardIndex = selectedBoardIndex else { return }
        update(&boards[boardIndex])
    }

    private func formatDisplayedTranscript(for sourceTranscript: String) -> String {
        let censoredTranscript = censorHiddenWords(in: sourceTranscript)

        if isWrapEnabled {
            return censoredTranscript.replacingOccurrences(
                of: #"([.?!])\s+"#,
                with: "$1\n",
                options: .regularExpression
            )
        } else {
            return censoredTranscript
        }
    }

    private func clearSelectedBoard() {
        updateSelectedBoard { board in
            board.committedTranscript = ""
            board.currentSessionTranscript = ""
            board.outputLevels = Array(repeating: 0.0, count: board.outputLevels.count)
        }
        syncFromSelectedBoard()
    }

    private func syncFromSelectedBoard() {
        guard let boardIndex = selectedBoardIndex else { return }
        transcript = boards[boardIndex].combinedTranscript()
        outputLevels = boards[boardIndex].outputLevels
        updateWindowTitle()
    }

    private func updateWindowTitle() {
        let selectedBoardTitle = boards.first(where: { $0.id == selectedBoardID })?.title ?? "Mac Caption"
        window?.title = "\(selectedBoardTitle) - Mac Caption"
    }

    private func handleHotkeyEvent(_ event: NSEvent) -> Bool {
        guard !isShortcutRecorderEditing else { return false }
        guard let shortcut = normalizedShortcutString(for: event) else { return false }

        if isEditingTextInput, shortcutDoesNotUseCommandLikeModifier(shortcut) {
            return false
        }

        if shortcut == normalizeHotkeyString(clearShortcut) {
            requestClearTranscript()
            return true
        }
        if shortcut == normalizeHotkeyString(saveShortcut) {
            saveTranscript()
            return true
        }
        if shortcut == normalizeHotkeyString(pinShortcut) {
            togglePin()
            return true
        }
        if shortcut == normalizeHotkeyString(newTabShortcut) {
            createBoard()
            return true
        }
        if shortcut == normalizeHotkeyString(closeCurrentTabShortcut) {
            closeCurrentBoard()
            return true
        }

        return false
    }

    private var isShortcutRecorderEditing: Bool {
        isRecordingShortcutHotkey
    }

    private var isEditingTextInput: Bool {
        guard let textView = window?.firstResponder as? NSTextView else { return false }
        return textView.isEditable
    }

    private func shortcutDoesNotUseCommandLikeModifier(_ shortcut: String) -> Bool {
        let tokens = shortcut.split(separator: "+").map(String.init)
        return !tokens.contains("cmd") && !tokens.contains("opt") && !tokens.contains("ctrl")
    }

    private func nextBoardTitle() -> String {
        let usedTitles = Set(boards.map(\.title))
        var number = 1
        while usedTitles.contains("Board \(number)") {
            number += 1
        }
        return "Board \(number)"
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        persistenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.saveSettings()
            }
        }
    }

    private func refreshDisplayedTranscript() {
        displayedTranscript = formatDisplayedTranscript(for: transcript)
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
        isToolbarCollapsed = settings.isToolbarCollapsed ?? false
        tabDisplayLimit = max(1, settings.tabDisplayLimit ?? 4)
        clearShortcut = settings.clearShortcut ?? HotkeyDefaults.clear
        saveShortcut = settings.saveShortcut ?? HotkeyDefaults.save
        pinShortcut = settings.pinShortcut ?? HotkeyDefaults.pin
        newTabShortcut = settings.newTabShortcut ?? HotkeyDefaults.newTab
        closeCurrentTabShortcut = settings.closeCurrentTabShortcut ?? HotkeyDefaults.closeCurrentTab
        unsafeWordsText = settings.unsafeWordsText ?? CaptionCensorDefaults.unsafeWordsText
        if let savedBoards = settings.boards, !savedBoards.isEmpty {
            boards = savedBoards.map { board in
                var normalizedBoard = board
                if normalizedBoard.outputLevels.isEmpty {
                    normalizedBoard.outputLevels = Array(repeating: 0.0, count: 32)
                }
                return normalizedBoard
            }
        } else {
            boards = [CaptionViewModel.initialBoard]
        }
        if let savedSelectedBoardID = settings.selectedBoardID,
           boards.contains(where: { $0.id == savedSelectedBoardID }) {
            selectedBoardID = savedSelectedBoardID
        } else {
            selectedBoardID = boards[0].id
        }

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
            isToolbarCollapsed: isToolbarCollapsed,
            tabDisplayLimit: tabDisplayLimit,
            clearShortcut: clearShortcut,
            saveShortcut: saveShortcut,
            pinShortcut: pinShortcut,
            newTabShortcut: newTabShortcut,
            closeCurrentTabShortcut: closeCurrentTabShortcut,
            unsafeWordsText: unsafeWordsText,
            boards: boards,
            selectedBoardID: selectedBoardID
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

    private func defaultTranscriptFilename(for boardTitle: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd-yyyy"

        let safeBoardTitle = boardTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")

        let resolvedBoardTitle = safeBoardTitle.isEmpty ? "Board" : safeBoardTitle
        return "\(formatter.string(from: Date())) \(resolvedBoardTitle).txt"
    }

    private func normalizeHotkeyString(_ value: String) -> String {
        let tokens = value
            .lowercased()
            .replacingOccurrences(of: "command", with: "cmd")
            .replacingOccurrences(of: "option", with: "opt")
            .components(separatedBy: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let modifierOrder = ["cmd", "shift", "opt", "ctrl"]
        let modifiers = modifierOrder.filter(tokens.contains)
        let remaining = tokens.filter { !modifierOrder.contains($0) }

        return (modifiers + remaining).joined(separator: "+")
    }

    private func normalizedShortcutString(for event: NSEvent) -> String? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])

        let keyToken: String?
        switch event.keyCode {
        case 51, 117:
            keyToken = "delete"
        case 36:
            keyToken = "return"
        case 48:
            keyToken = "tab"
        case 49:
            keyToken = "space"
        case 53:
            keyToken = "escape"
        case 123:
            keyToken = "left"
        case 124:
            keyToken = "right"
        case 125:
            keyToken = "down"
        case 126:
            keyToken = "up"
        default:
            let characters = event.charactersIgnoringModifiers?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            keyToken = characters?.isEmpty == false ? characters?.lowercased() : nil
        }

        guard let keyToken else { return nil }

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

    private func parseHotkey(from rawValue: String) -> Hotkey? {
        let normalized = normalizeHotkeyString(rawValue)
        guard !normalized.isEmpty else { return nil }

        let tokens = normalized
            .components(separatedBy: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard let keyToken = tokens.last,
              let key = keyEquivalent(for: keyToken) else {
            return nil
        }

        var modifiers: EventModifiers = []
        for token in tokens.dropLast() {
            switch token {
            case "cmd":
                modifiers.insert(.command)
            case "shift":
                modifiers.insert(.shift)
            case "opt", "alt":
                modifiers.insert(.option)
            case "ctrl", "control":
                modifiers.insert(.control)
            default:
                continue
            }
        }

        return Hotkey(key: key, modifiers: modifiers)
    }

    private func keyEquivalent(for token: String) -> KeyEquivalent? {
        switch token {
        case "delete", "backspace":
            return .delete
        case "return", "enter":
            return .return
        case "space":
            return .space
        case "tab":
            return .tab
        case "escape", "esc":
            return .escape
        case "up":
            return .upArrow
        case "down":
            return .downArrow
        case "left":
            return .leftArrow
        case "right":
            return .rightArrow
        default:
            guard token.count == 1, let scalar = token.unicodeScalars.first else {
                return nil
            }
            return KeyEquivalent(Character(scalar))
        }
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
        guard let boardIndex = selectedBoardIndex else { return }
        if boards[boardIndex].outputLevels.isEmpty {
            boards[boardIndex].outputLevels = [easedLevel]
            outputLevels = boards[boardIndex].outputLevels
            return
        }

        boards[boardIndex].outputLevels.removeFirst()
        boards[boardIndex].outputLevels.append(easedLevel)
        outputLevels = boards[boardIndex].outputLevels
    }
}
