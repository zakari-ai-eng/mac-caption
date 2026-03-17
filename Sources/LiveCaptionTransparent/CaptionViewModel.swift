import AppKit
import SwiftUI

@MainActor
final class CaptionViewModel: ObservableObject {
    enum Theme: String {
        case light
        case dark

        mutating func toggle() {
            self = self == .light ? .dark : .light
        }
    }

    @Published var transcript = "Captions will appear here once screen recording and speech permissions are granted."
    @Published var status = "Ready to capture the default Mac audio output."
    @Published var isSpeakerEnabled = true
    @Published var isWrapEnabled = true
    @Published var isPinned = false
    @Published var theme: Theme = .light

    private let captionService = SystemAudioCaptionService()
    private weak var window: NSWindow?

    init() {
        captionService.onTranscript = { [weak self] text in
            guard let self else { return }
            self.transcript = text.isEmpty ? "Listening..." : text
        }

        captionService.onStatus = { [weak self] text in
            self?.status = text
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
        updatePinState()
        applyTheme()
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

    func clearTranscript() {
        transcript = ""
        status = isSpeakerEnabled
            ? "Capturing the default Mac audio output."
            : "Speaker is paused."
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

    private func updatePinState() {
        window?.level = isPinned ? .floating : .normal
        status = isPinned
            ? "Pinned above other windows."
            : (isSpeakerEnabled ? "Capturing the default Mac audio output." : "Speaker is paused.")
    }

    private func applyTheme() {
        window?.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
    }

    private func startCaptions() async {
        status = "Requesting capture permissions..."
        await captionService.start()
    }

    private func stopCaptions() async {
        await captionService.stop()
        status = "Speaker is paused."
    }
}
