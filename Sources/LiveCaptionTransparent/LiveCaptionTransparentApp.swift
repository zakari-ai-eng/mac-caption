import SwiftUI

@main
struct LiveCaptionTransparentApp: App {
    @StateObject private var model = CaptionViewModel()

    var body: some Scene {
        WindowGroup {
            CaptionView(model: model)
                .background(WindowAccessor { window in
                    model.attach(window: window)
                })
        }
        .defaultSize(width: 980, height: 600)
        .commands {
            CommandGroup(replacing: .newItem) {
                commandButton("New Tab", action: model.createBoard, hotkeyAction: .newTab)
            }
            CommandGroup(replacing: .saveItem) {
                commandButton("Save Captions", action: { model.saveTranscript() }, hotkeyAction: .save)
            }
            CommandMenu("Captions") {
                commandButton("Clear Captions", action: { model.requestClearTranscript() }, hotkeyAction: .clear)
                commandButton("Pin Toggle", action: model.togglePin, hotkeyAction: .pin)
                commandButton("Close Current Tab", action: model.closeCurrentBoard, hotkeyAction: .closeCurrentTab)
            }
            CommandGroup(after: .undoRedo) {
                Button("Redo") {
                    model.performRedo()
                }
                .keyboardShortcut("y", modifiers: [.command])
            }
        }
    }

    @ViewBuilder
    private func commandButton(
        _ title: String,
        action: @escaping () -> Void,
        hotkeyAction: CaptionViewModel.HotkeyAction
    ) -> some View {
        if let hotkey = model.hotkey(for: hotkeyAction) {
            Button(title, action: action)
                .keyboardShortcut(hotkey.key, modifiers: hotkey.modifiers)
        } else {
            Button(title, action: action)
        }
    }
}
