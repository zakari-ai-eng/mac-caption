import SwiftUI

struct CaptionView: View {
    @ObservedObject var model: CaptionViewModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(backgroundGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(borderColor, lineWidth: 1)
                )
                .shadow(color: .black.opacity(model.theme == .dark ? 0.35 : 0.14), radius: 28, y: 18)

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Spacer()
                    pillButton(
                        title: "Speaker",
                        systemImage: "speaker.wave.2.fill",
                        isOn: model.isSpeakerEnabled,
                        action: model.toggleSpeaker
                    )
                    pillButton(
                        title: "Wrap",
                        systemImage: "text.justify.left",
                        isOn: model.isWrapEnabled,
                        action: { model.isWrapEnabled.toggle() }
                    )
                    pillButton(
                        title: model.theme == .light ? "Light" : "Dark",
                        systemImage: model.theme == .light ? "sun.max.fill" : "moon.fill",
                        isOn: false,
                        action: model.toggleTheme
                    )
                    circleButton(systemImage: "pin.fill", isOn: model.isPinned, action: model.togglePin)
                }

                Group {
                    if model.isWrapEnabled {
                        ScrollView {
                            transcriptText
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .scrollIndicators(.hidden)
                    } else {
                        ScrollView(.horizontal) {
                            transcriptText
                        }
                        .scrollIndicators(.hidden)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                HStack {
                    Text(model.status)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(secondaryColor)
                    Spacer()
                    Button("Clear", action: model.clearTranscript)
                        .buttonStyle(.plain)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(secondaryColor)
                }
            }
            .padding(24)
        }
        .padding(8)
        .background(Color.clear)
        .preferredColorScheme(model.theme == .dark ? .dark : .light)
        .onAppear(perform: model.handleAppear)
    }

    private var transcriptText: some View {
        Text(model.transcript)
            .textSelection(.enabled)
            .font(.system(size: 27, weight: .semibold, design: .rounded))
            .foregroundStyle(primaryColor)
            .lineSpacing(6)
            .lineLimit(model.isWrapEnabled ? nil : 1)
            .fixedSize(horizontal: !model.isWrapEnabled, vertical: true)
            .padding(.top, 12)
    }

    private var backgroundGradient: some ShapeStyle {
        LinearGradient(
            colors: model.theme == .dark
                ? [Color.black.opacity(0.45), Color.black.opacity(0.2)]
                : [Color.white.opacity(0.74), Color.white.opacity(0.44)],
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

    private func pillButton(title: String, systemImage: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(isOn ? Color.blue : Color.white.opacity(model.theme == .dark ? 0.12 : 0.7))
                .foregroundStyle(isOn ? Color.white : primaryColor)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color.black.opacity(model.theme == .dark ? 0.0 : 0.08), lineWidth: isOn ? 0 : 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func circleButton(systemImage: String, isOn: Bool, action: @escaping () -> Void) -> some View {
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
    }
}
