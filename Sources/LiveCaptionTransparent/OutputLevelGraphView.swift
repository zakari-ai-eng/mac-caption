import SwiftUI

struct OutputLevelGraphView: View {
    let levels: [Double]
    let theme: CaptionViewModel.Theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(labelColor)

            GeometryReader { geometry in
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(compactLevels.enumerated()), id: \.offset) { _, level in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(barGradient(for: level))
                            .frame(
                                width: max((geometry.size.width - CGFloat(max(compactLevels.count - 1, 0)) * 2) / CGFloat(max(compactLevels.count, 1)), 2),
                                height: max(CGFloat(level) * geometry.size.height, 3)
                            )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .frame(width: 72, height: 16)

            Circle()
                .fill(levels.contains(where: { $0 > 0.02 }) ? Color.green : secondaryColor)
                .frame(width: 7, height: 7)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(backgroundColor)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(borderColor, lineWidth: 1)
        )
    }

    private var compactLevels: [Double] {
        guard levels.count > 16 else { return levels }

        let strideSize = max(levels.count / 16, 1)
        return stride(from: 0, to: levels.count, by: strideSize).map { index in
            levels[index]
        }
    }

    private var backgroundColor: Color {
        theme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.62)
    }

    private var borderColor: Color {
        theme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
    }

    private var labelColor: Color {
        theme == .dark ? .white.opacity(0.9) : .black.opacity(0.82)
    }

    private var secondaryColor: Color {
        theme == .dark ? .white.opacity(0.56) : .black.opacity(0.46)
    }

    private func barGradient(for level: Double) -> some ShapeStyle {
        let boosted = min(max(level, 0), 1)
        let low = theme == .dark ? Color.white.opacity(0.26) : Color.blue.opacity(0.24)
        let high = theme == .dark ? Color.green.opacity(0.92) : Color.blue.opacity(0.9)

        return LinearGradient(
            colors: [
                low,
                high.opacity(0.65 + (boosted * 0.35))
            ],
            startPoint: .bottom,
            endPoint: .top
        )
    }
}
