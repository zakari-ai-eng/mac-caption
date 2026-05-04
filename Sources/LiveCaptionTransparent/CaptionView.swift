import AppKit
import SwiftUI

private struct BoardTabShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(12, rect.height * 0.4)
        var path = Path()

        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + radius),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct CaptionView: View {
    @ObservedObject var model: CaptionViewModel
    @State private var editingBoardID: UUID?
    @State private var editingBoardTitle = ""
    @State private var tabPage = 0
    @FocusState private var focusedBoardID: UUID?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(backgroundGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(borderColor, lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(model.theme == .dark ? 0.35 : 0.14), radius: 28, y: 18)

            VStack(alignment: .leading, spacing: 16) {
                tabSection

                if !model.isToolbarCollapsed {
                    toolbarSection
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
        .onChange(of: model.selectedBoardID) { _ in
            ensureSelectedBoardIsVisible()
        }
        .onChange(of: model.boards.count) { _ in
            clampTabPage()
        }
        .onChange(of: model.tabDisplayLimit) { _ in
            clampTabPage()
        }
        .sheet(isPresented: $model.isSettingsPresented) {
            settingsSheet
        }
        .alert("Delete caption history?", isPresented: $model.isClearConfirmationPresented) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                model.confirmClearTranscript()
            }
            .keyboardShortcut(.defaultAction)
        } message: {
            Text("This will remove the current caption history. You can press Command-Z to restore it.")
        }
    }

    private var toolbarSection: some View {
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
                action: { model.requestClearTranscript() }
            )
            toolbarButton(
                systemImage: "square.and.arrow.down.fill",
                isOn: false,
                helpText: "Save captions",
                action: { model.saveTranscript() }
            )
            toolbarButton(
                systemImage: "pin.fill",
                isOn: model.isPinned,
                helpText: model.isPinned ? "Window is pinned" : "Pin window above other apps",
                action: model.togglePin
            )
        }
    }

    private var tabSection: some View {
        HStack(spacing: tabStripSpacing) {
            tabStripButton(systemImage: "chevron.left", helpText: "Previous tabs", isDisabled: !canMoveToPreviousTabPage) {
                tabPage = max(tabPage - 1, 0)
            }

            GeometryReader { proxy in
                let tabs = visibleBoards
                let width = tabWidth(for: proxy.size.width, visibleCount: tabs.count)

                HStack(spacing: tabStripSpacing) {
                    ForEach(tabs) { board in
                        boardTab(for: board, width: width)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)

            tabStripButton(systemImage: "chevron.right", helpText: "Next tabs", isDisabled: !canMoveToNextTabPage) {
                tabPage = min(tabPage + 1, maximumTabPage)
            }

            tabStripButton(
                systemImage: model.isToolbarCollapsed ? "chevron.down.circle.fill" : "chevron.up.circle.fill",
                helpText: model.isToolbarCollapsed ? "Show toolbar" : "Hide toolbar"
            ) {
                model.toggleToolbarCollapsed()
            }
        }
    }

    private var settingsSheet: some View {
        ScrollView {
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
                    Text("Tab Limit")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryColor)
                    HStack(spacing: 12) {
                        Stepper(value: $model.tabDisplayLimit, in: 1...8) {
                            Text("Show \(model.tabDisplayLimit) tab\(model.tabDisplayLimit == 1 ? "" : "s") at once")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(primaryColor)
                        }
                        Spacer()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Hotkeys")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(primaryColor)
                        Spacer()
                        Button("Reset") {
                            model.resetHotkeysToDefault()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12, weight: .semibold))
                    }

                    Text("Use forms like `cmd+s`, `shift+delete`, or `cmd+w`.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryColor)

                    hotkeyField(for: .clear)
                    hotkeyField(for: .save)
                    hotkeyField(for: .pin)
                    hotkeyField(for: .newTab)
                    hotkeyField(for: .closeCurrentTab)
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
        }
        .frame(width: 560, height: 720)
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

    @ViewBuilder
    private func boardTab(for board: CaptionViewModel.CaptionBoard, width: CGFloat) -> some View {
        let isSelected = board.id == model.selectedBoardID
        if editingBoardID == board.id {
            ZStack(alignment: .leading) {
                Color.clear
                TextField("Board Name", text: $editingBoardTitle, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                    .foregroundStyle(boardTabTextColor(isSelected: isSelected))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .focused($focusedBoardID, equals: board.id)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onSubmit {
                        commitBoardRename(for: board.id)
                    }
                    .onChange(of: focusedBoardID) { newValue in
                        if newValue != board.id, editingBoardID == board.id {
                            commitBoardRename(for: board.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 7)
                    .padding(.bottom, 9)
                    .background(boardTabBackground(isSelected: isSelected))
                    .overlay(boardTabBorder(isSelected: isSelected))
                    .zIndex(1)
            }
            .frame(width: width, height: tabHeight, alignment: .leading)
            .contextMenu {
                boardContextMenu(for: board)
            }
        } else {
            HStack(spacing: 8) {
                Text(board.title)
                    .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                    .foregroundStyle(boardTabTextColor(isSelected: isSelected))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                boardCloseButton(for: board)
            }
            .padding(.horizontal, 14)
            .padding(.top, 7)
            .padding(.bottom, 9)
            .frame(width: width, height: tabHeight)
            .background(boardTabBackground(isSelected: isSelected))
            .overlay(boardTabBorder(isSelected: isSelected))
            .contentShape(BoardTabShape())
            .onTapGesture {
                model.selectBoard(board.id)
            }
            .onTapGesture(count: 2) {
                startBoardRename(for: board)
            }
            .help("Switch to \(board.title)")
            .contextMenu {
                boardContextMenu(for: board)
            }
        }
    }

    private func boardCloseButton(for board: CaptionViewModel.CaptionBoard) -> some View {
        Button {
            model.closeBoard(board.id)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(secondaryColor)
                .frame(width: 15, height: 15)
                .background(
                    Circle()
                        .fill(Color.white.opacity(model.theme == .dark ? 0.10 : 0.52))
                )
        }
        .buttonStyle(.plain)
        .help("Close \(board.title)")
    }

    private func tabStripButton(systemImage: String, helpText: String, isDisabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(model.theme == .dark ? 0.10 : 0.56))
                .foregroundStyle(isDisabled ? secondaryColor : primaryColor)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(borderColor, lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .disabled(isDisabled)
    }

    private func boardTabTextColor(isSelected: Bool) -> Color {
        if model.theme == .dark {
            return isSelected ? .white : .white.opacity(0.9)
        }
        return isSelected ? .black : .black.opacity(0.84)
    }

    @ViewBuilder
    private func boardContextMenu(for board: CaptionViewModel.CaptionBoard) -> some View {
        Button("Add Board") {
            model.createBoard()
        }
        Button("Save Captions") {
            model.saveTranscript(for: board.id)
        }
        Button("Delete Captions") {
            model.requestClearTranscript(for: board.id)
        }
        Divider()
        Button("Close Tab") {
            model.closeBoard(board.id)
        }
    }

    private func startBoardRename(for board: CaptionViewModel.CaptionBoard) {
        model.selectBoard(board.id)
        editingBoardID = board.id
        editingBoardTitle = board.title
        DispatchQueue.main.async {
            focusedBoardID = board.id
        }
    }

    private func commitBoardRename(for boardID: UUID) {
        guard editingBoardID == boardID else { return }
        model.renameBoard(boardID, to: editingBoardTitle)
        editingBoardID = nil
        editingBoardTitle = ""
        if focusedBoardID == boardID {
            focusedBoardID = nil
        }
    }

    private func boardTabBackground(isSelected: Bool) -> some View {
        BoardTabShape()
            .fill(
                isSelected
                    ? AnyShapeStyle(backgroundGradient)
                    : AnyShapeStyle(Color.white.opacity(model.theme == .dark ? 0.06 : 0.42))
            )
    }

    private func boardTabBorder(isSelected: Bool) -> some View {
        BoardTabShape()
            .stroke(
                isSelected
                    ? borderColor.opacity(0.95)
                    : borderColor.opacity(0.82),
                lineWidth: 0.7
            )
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(isSelected ? Color.clear : borderColor.opacity(0.42))
                    .frame(height: isSelected ? 0 : 0.7)
            }
    }

    private func hotkeyField(for action: CaptionViewModel.HotkeyAction) -> some View {
        HStack(spacing: 12) {
            Text(action.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(primaryColor)
                .frame(width: 132, alignment: .leading)

            ShortcutRecorderField(
                shortcut: Binding(
                    get: { model.hotkeyString(for: action) },
                    set: { model.setHotkeyString($0, for: action) }
                )
            )
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(model.theme == .dark ? 0.08 : 0.68))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor.opacity(0.85), lineWidth: 0.7)
            )
        }
    }

    private var tabHeight: CGFloat {
        52
    }

    private var tabStripSpacing: CGFloat {
        10
    }

    private var pageLimit: Int {
        max(1, model.tabDisplayLimit)
    }

    private var maximumTabPage: Int {
        max(0, Int(ceil(Double(model.boards.count) / Double(pageLimit))) - 1)
    }

    private var visibleBoards: [CaptionViewModel.CaptionBoard] {
        let safePage = min(tabPage, maximumTabPage)
        let startIndex = safePage * pageLimit
        let endIndex = min(startIndex + pageLimit, model.boards.count)
        guard startIndex < endIndex else { return [] }
        return Array(model.boards[startIndex..<endIndex])
    }

    private var canMoveToPreviousTabPage: Bool {
        tabPage > 0
    }

    private var canMoveToNextTabPage: Bool {
        tabPage < maximumTabPage
    }

    private func tabWidth(for availableWidth: CGFloat, visibleCount: Int) -> CGFloat {
        let slots = model.boards.count > pageLimit ? pageLimit : max(1, visibleCount)
        let totalGapWidth = CGFloat(max(0, slots - 1)) * tabStripSpacing
        let usableWidth = max(0, availableWidth - totalGapWidth - 2)

        // Fit the visible tab count into the actual space between the paging buttons.
        return max(0, floor(usableWidth / CGFloat(slots)))
    }

    private func clampTabPage() {
        tabPage = min(tabPage, maximumTabPage)
        tabPage = max(tabPage, 0)
    }

    private func ensureSelectedBoardIsVisible() {
        guard let selectedIndex = model.boards.firstIndex(where: { $0.id == model.selectedBoardID }) else { return }
        tabPage = selectedIndex / pageLimit
    }
}
