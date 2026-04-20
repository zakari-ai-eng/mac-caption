import AppKit
import SwiftUI

struct TranscriptTextView: NSViewRepresentable {
    let text: String
    let isWrapped: Bool
    let theme: CaptionViewModel.Theme
    let fontSize: CGFloat
    let fontStyle: CaptionViewModel.FontStyle

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 12)
        textView.allowsUndo = false
        textView.importsGraphics = false
        textView.usesFindBar = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.font = Self.font(for: fontSize, style: fontStyle)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        context.coordinator.connect(scrollView: scrollView, textView: textView)
        context.coordinator.updateLayout(isWrapped: isWrapped)
        context.coordinator.apply(
            text: text,
            theme: theme,
            isWrapped: isWrapped,
            fontSize: fontSize,
            fontStyle: fontStyle
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.updateLayout(isWrapped: isWrapped)
        context.coordinator.apply(
            text: text,
            theme: theme,
            isWrapped: isWrapped,
            fontSize: fontSize,
            fontStyle: fontStyle
        )
    }

    private static func font(for size: CGFloat, style: CaptionViewModel.FontStyle) -> NSFont {
        let baseFont = NSFont.systemFont(ofSize: size, weight: .semibold)

        let design: NSFontDescriptor.SystemDesign?
        switch style {
        case .sans:
            design = nil
        case .rounded:
            design = .rounded
        case .serif:
            design = .serif
        case .monospaced:
            design = .monospaced
        }

        guard let design, let descriptor = baseFont.fontDescriptor.withDesign(design) else {
            return baseFont
        }

        return NSFont(descriptor: descriptor, size: size) ?? baseFont
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private weak var scrollView: NSScrollView?
        private weak var textView: NSTextView?
        private var boundsObserver: NSObjectProtocol?
        private var lastText = ""
        private var lastTheme: CaptionViewModel.Theme = .light
        private var lastIsWrapped = true
        private var lastFontSize: CGFloat = 27
        private var lastFontStyle: CaptionViewModel.FontStyle = .rounded
        private var shouldAutoScroll = true
        private var shouldExtendSelection = false
        private var selectionAnchor = 0
        private var isProgrammaticScroll = false

        deinit {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
            }
        }

        func connect(scrollView: NSScrollView, textView: NSTextView) {
            self.scrollView = scrollView
            self.textView = textView

            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
            }

            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                self?.handleScrollChange()
            }
        }

        func updateLayout(isWrapped: Bool) {
            guard let scrollView, let textView, let textContainer = textView.textContainer else { return }
            let contentWidth = max(scrollView.contentSize.width, 1)

            textContainer.widthTracksTextView = true
            textView.isHorizontallyResizable = false
            textView.textContainer?.containerSize = NSSize(
                width: contentWidth,
                height: CGFloat.greatestFiniteMagnitude
            )
            textView.frame = NSRect(
                x: 0,
                y: 0,
                width: contentWidth,
                height: max(textView.frame.height, scrollView.contentSize.height)
            )
            textView.minSize = NSSize(width: contentWidth, height: 0)
            scrollView.hasHorizontalScroller = false
            textView.maxSize = NSSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
            textView.invalidateIntrinsicContentSize()
        }

        func apply(
            text: String,
            theme: CaptionViewModel.Theme,
            isWrapped: Bool,
            fontSize: CGFloat,
            fontStyle: CaptionViewModel.FontStyle
        ) {
            guard let scrollView, let textView else { return }
            textView.font = TranscriptTextView.font(for: fontSize, style: fontStyle)

            let previousLength = (lastText as NSString).length
            let previousSelection = textView.selectedRange()
            let previousVisibleRect = scrollView.contentView.documentVisibleRect
            let previousOrigin = previousVisibleRect.origin
            let previousSelectionMax = previousSelection.location + previousSelection.length
            let shouldCarrySelection = previousSelection.length > 0 && previousSelectionMax >= previousLength
            let preservedSelection = clampedRange(previousSelection, maxLength: previousLength)
            let selectionStart = min(previousSelection.location, previousLength)
            let contentChanged = text != lastText
                || theme != lastTheme
                || isWrapped != lastIsWrapped
                || fontSize != lastFontSize
                || fontStyle != lastFontStyle

            if contentChanged {
                updateTextStorage(
                    for: textView,
                    oldText: lastText,
                    newText: text,
                    oldTheme: lastTheme,
                    newTheme: theme,
                    oldIsWrapped: lastIsWrapped,
                    newIsWrapped: isWrapped,
                    oldFontSize: lastFontSize,
                    newFontSize: fontSize,
                    oldFontStyle: lastFontStyle,
                    newFontStyle: fontStyle
                )
                lastText = text
                lastTheme = theme
                lastIsWrapped = isWrapped
                lastFontSize = fontSize
                lastFontStyle = fontStyle
            }

            updateTextViewHeight()

            shouldExtendSelection = shouldCarrySelection
            selectionAnchor = selectionStart

            if shouldExtendSelection {
                let newLength = (textView.string as NSString).length
                let range = NSRange(location: min(selectionAnchor, newLength), length: max(0, newLength - min(selectionAnchor, newLength)))
                textView.setSelectedRange(range)
            } else {
                let newLength = (textView.string as NSString).length
                textView.setSelectedRange(clampedRange(preservedSelection, maxLength: newLength))
            }

            if shouldAutoScroll {
                scrollToBottom()
            } else {
                restoreScrollPosition(to: previousOrigin)
            }

            updateScrollTracking()
            updateSelectionTracking()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateSelectionTracking()
        }

        private func updateSelectionTracking() {
            guard let textView else { return }
            let selectedRange = textView.selectedRange()
            let textLength = (textView.string as NSString).length
            let selectionMax = selectedRange.location + selectedRange.length
            shouldExtendSelection = selectedRange.length > 0 && selectionMax >= textLength
            selectionAnchor = min(selectedRange.location, textLength)
        }

        private func handleScrollChange() {
            if isProgrammaticScroll {
                isProgrammaticScroll = false
                updateScrollTracking()
                return
            }
            updateScrollTracking()
        }

        private func updateScrollTracking() {
            shouldAutoScroll = isScrolledToBottom()
        }

        private func isScrolledToBottom() -> Bool {
            guard let scrollView, let documentView = scrollView.documentView else { return true }
            let visibleRect = scrollView.contentView.documentVisibleRect
            let contentHeight = documentView.bounds.height
            return isAtBottom(visibleRect: visibleRect, contentHeight: contentHeight)
        }

        private func isAtBottom(visibleRect: NSRect, contentHeight: CGFloat) -> Bool {
            let bottomThreshold = bottomFollowThreshold()
            return visibleRect.maxY >= contentHeight - bottomThreshold
        }

        private func bottomFollowThreshold() -> CGFloat {
            guard let textView = textView else { return 44 }
            let font = textView.font
            let fontHeight = font.map { $0.ascender - $0.descender + $0.leading } ?? 32
            let insetHeight = textView.textContainerInset.height
            return fontHeight + insetHeight + 8
        }

        private func restoreScrollPosition(to origin: NSPoint) {
            guard let scrollView else { return }
            let clipView = scrollView.contentView
            let documentHeight = scrollView.documentView?.bounds.height ?? 0
            let maxY = max(0, documentHeight - clipView.bounds.height)
            let boundedOrigin = NSPoint(x: max(0, origin.x), y: min(max(0, origin.y), maxY))
            isProgrammaticScroll = true
            clipView.scroll(to: boundedOrigin)
            scrollView.reflectScrolledClipView(clipView)
        }

        private func scrollToBottom() {
            guard let scrollView else { return }
            updateTextViewHeight()
            let clipView = scrollView.contentView
            let documentHeight = scrollView.documentView?.bounds.height ?? 0
            let maxY = max(0, documentHeight - clipView.bounds.height)
            isProgrammaticScroll = true
            clipView.scroll(to: NSPoint(x: 0, y: maxY))
            scrollView.reflectScrolledClipView(clipView)
        }

        private func updateTextViewHeight() {
            guard let scrollView, let textView, let textContainer = textView.textContainer, let layoutManager = textView.layoutManager else { return }
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let contentHeight = ceil(usedRect.height + (textView.textContainerInset.height * 2))
            let frameHeight = max(contentHeight, scrollView.contentSize.height)
            if abs(textView.frame.height - frameHeight) > 0.5 {
                textView.setFrameSize(NSSize(width: textView.frame.width, height: frameHeight))
            }
        }

        private func clampedRange(_ range: NSRange, maxLength: Int) -> NSRange {
            let location = min(range.location, maxLength)
            let maxSelectionLength = max(0, maxLength - location)
            return NSRange(location: location, length: min(range.length, maxSelectionLength))
        }

        private func updateTextStorage(
            for textView: NSTextView,
            oldText: String,
            newText: String,
            oldTheme: CaptionViewModel.Theme,
            newTheme: CaptionViewModel.Theme,
            oldIsWrapped: Bool,
            newIsWrapped: Bool,
            oldFontSize: CGFloat,
            newFontSize: CGFloat,
            oldFontStyle: CaptionViewModel.FontStyle,
            newFontStyle: CaptionViewModel.FontStyle
        ) {
            guard let textStorage = textView.textStorage else { return }

            guard oldTheme == newTheme,
                  oldIsWrapped == newIsWrapped,
                  oldFontSize == newFontSize,
                  oldFontStyle == newFontStyle,
                  !oldText.isEmpty else {
                textStorage.setAttributedString(
                    makeAttributedString(
                        for: newText,
                        theme: newTheme,
                        fontSize: newFontSize,
                        fontStyle: newFontStyle
                    )
                )
                return
            }

            let oldNSString = oldText as NSString
            let newNSString = newText as NSString
            let prefixLength = commonPrefixLength(oldNSString, newNSString)

            let replaceRange = NSRange(
                location: prefixLength,
                length: oldNSString.length - prefixLength
            )
            let replacementSuffix = newNSString.substring(from: prefixLength)
            let replacement = makeAttributedString(
                for: replacementSuffix,
                theme: newTheme,
                fontSize: newFontSize,
                fontStyle: newFontStyle
            )

            textStorage.beginEditing()
            textStorage.replaceCharacters(in: replaceRange, with: replacement)
            textStorage.endEditing()
        }

        private func commonPrefixLength(_ lhs: NSString, _ rhs: NSString) -> Int {
            let limit = min(lhs.length, rhs.length)
            guard limit > 0 else { return 0 }

            var index = 0
            while index < limit && lhs.character(at: index) == rhs.character(at: index) {
                index += 1
            }
            return index
        }

        private func lineCount(in text: String) -> Int {
            guard !text.isEmpty else { return 0 }
            return text.reduce(into: 1) { count, character in
                if character == "\n" {
                    count += 1
                }
            }
        }

        private func makeAttributedString(
            for text: String,
            theme: CaptionViewModel.Theme,
            fontSize: CGFloat,
            fontStyle: CaptionViewModel.FontStyle
        ) -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 6
            paragraph.lineBreakMode = .byWordWrapping

            return NSAttributedString(
                string: text,
                attributes: [
                    .font: TranscriptTextView.font(for: fontSize, style: fontStyle),
                    .foregroundColor: theme == .dark ? NSColor.white : NSColor.black,
                    .paragraphStyle: paragraph
                ]
            )
        }
    }
}
