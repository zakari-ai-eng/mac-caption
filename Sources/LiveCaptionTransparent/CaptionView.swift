import SwiftUI

struct CaptionView: View {
    @ObservedObject var model: CaptionViewModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(backgroundGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(borderColor, lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(model.theme == .dark ? 0.35 : 0.14), radius: 28, y: 18)

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    OutputLevelGraphView(
                        levels: model.outputLevels,
                        theme: model.theme
                    )
                    .frame(width: 124, height: 38)

                    Spacer()

                    toolbarButton(
                        systemImage: model.isSpeakerEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                        isOn: model.isSpeakerEnabled,
                        helpText: model.isSpeakerEnabled ? "Pause captions" : "Start captions",
                        action: model.toggleSpeaker
                    )
                    toolbarButton(
                        systemImage: "text.justify.left",
                        isOn: model.isWrapEnabled,
                        helpText: model.isWrapEnabled ? "Sentence wrap is on" : "Sentence wrap is off",
                        action: { model.isWrapEnabled.toggle() }
                    )
                    toolbarButton(
                        systemImage: "keyboard",
                        isOn: model.isTypingEnabled,
                        helpText: model.isTypingEnabled ? "Typing sync is on" : "Typing sync is off",
                        action: model.toggleTyping
                    )
                    toolbarButton(
                        systemImage: "gearshape.fill",
                        isOn: false,
                        helpText: "Open settings",
                        action: { model.isSettingsPresented = true }
                    )
                    toolbarButton(
                        systemImage: "trash.fill",
                        isOn: false,
                        helpText: "Clear",
                        action: model.clearTranscript
                    )
                    toolbarButton(
                        systemImage: "square.and.arrow.down.fill",
                        isOn: false,
                        helpText: "Save captions",
                        action: model.saveTranscript
                    )
                    toolbarButton(
                        systemImage: "pin.fill",
                        isOn: model.isPinned,
                        helpText: model.isPinned ? "Window is pinned" : "Pin window above other apps",
                        action: model.togglePin
                    )
                }

                TranscriptTextView(
                    text: model.displayedTranscript,
                    isWrapped: model.isWrapEnabled,
                    theme: model.theme,
                    fontSize: model.fontSize,
                    fontStyle: model.fontStyle
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(24)
        }
        .padding(8)
        .background(Color.clear)
        .preferredColorScheme(model.theme == .dark ? .dark : .light)
        .onAppear(perform: model.handleAppear)
        .sheet(isPresented: $model.isSettingsPresented) {
            settingsSheet
        }
    }

    private var settingsSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Settings")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(primaryColor)
                    Text("Adjust appearance and readability.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(secondaryColor)
                }
                Spacer()
                Button("Done") {
                    model.isSettingsPresented = false
                }
                .buttonStyle(.borderedProminent)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Transparency")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryColor)
                HStack(spacing: 12) {
                    Slider(value: $model.backgroundOpacity, in: 0.0...1.0)
                    Text(String(format: "%.2f", model.backgroundOpacity))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(secondaryColor)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                Text("Font Size")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryColor)
                HStack(spacing: 12) {
                    Slider(value: $model.fontSize, in: 12...40, step: 1)
                    Text("\(Int(model.fontSize))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(secondaryColor)
                        .frame(width: 32, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                Text("Font Style")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryColor)
                Picker("Font Style", selection: $model.fontStyle) {
                    ForEach(CaptionViewModel.FontStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                Text("Theme")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryColor)
                Picker("Theme", selection: $model.theme) {
                    Text("Light").tag(CaptionViewModel.Theme.light)
                    Text("Dark").tag(CaptionViewModel.Theme.dark)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Unsafe Words")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryColor)
                    Spacer()
                    Button("Reset") {
                        model.resetUnsafeWordsToDefault()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .semibold))
                }

                Text("Separate words with commas or new lines. Matching words are hidden in captions and saved files.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(secondaryColor)

                TextEditor(text: $model.unsafeWordsText)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(height: 88)
                    .scrollContentBackground(.hidden)
                    .background(Color.white.opacity(model.theme == .dark ? 0.08 : 0.54))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(borderColor, lineWidth: 0.6)
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 520, height: 560)
        .background(backgroundGradient)
    }

    private var backgroundGradient: some ShapeStyle {
        LinearGradient(
            colors: model.theme == .dark
                ? [Color.black.opacity(primarySurfaceOpacity), Color.black.opacity(secondarySurfaceOpacity)]
                : [Color.white.opacity(primarySurfaceOpacity), Color.white.opacity(secondarySurfaceOpacity)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var borderColor: Color {
        model.theme == .dark ? .white.opacity(0.12) : .black.opacity(0.08)
    }

    private var primaryColor: Color {
        model.theme == .dark ? .white : .black
    }

    private var secondaryColor: Color {
        model.theme == .dark ? .white.opacity(0.78) : .black.opacity(0.7)
    }

    private var primarySurfaceOpacity: Double {
        0.04 + (0.96 * model.backgroundOpacity)
    }

    private var secondarySurfaceOpacity: Double {
        0.02 + (0.9 * model.backgroundOpacity)
    }

    private func toolbarButton(systemImage: String, isOn: Bool, helpText: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 38, height: 38)
                .background(isOn ? Color.blue : Color.white.opacity(model.theme == .dark ? 0.12 : 0.7))
                .foregroundStyle(isOn ? Color.white : primaryColor)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(Color.black.opacity(model.theme == .dark ? 0.0 : 0.08), lineWidth: isOn ? 0 : 1)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}
