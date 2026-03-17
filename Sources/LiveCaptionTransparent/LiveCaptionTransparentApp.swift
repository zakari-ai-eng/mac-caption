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
                .frame(minWidth: 720, minHeight: 380)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 980, height: 600)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
