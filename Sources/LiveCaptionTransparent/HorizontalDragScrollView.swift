import AppKit
import SwiftUI

struct HorizontalDragScrollView<Content: View>: NSViewRepresentable {
    let content: Content
    let scrollRequestID: Int
    let scrollRequestDelta: CGFloat

    init(
        scrollRequestID: Int = 0,
        scrollRequestDelta: CGFloat = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.scrollRequestID = scrollRequestID
        self.scrollRequestDelta = scrollRequestDelta
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(rootView: content)
    }

    func makeNSView(context: Context) -> DragScrollableNSScrollView {
        let scrollView = DragScrollableNSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let hostingView = context.coordinator.hostingView
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = hostingView
        context.coordinator.attach(to: scrollView)
        context.coordinator.update(rootView: content)

        return scrollView
    }

    func updateNSView(_ nsView: DragScrollableNSScrollView, context: Context) {
        context.coordinator.update(rootView: content)
        context.coordinator.applyScrollRequest(
            requestID: scrollRequestID,
            delta: scrollRequestDelta
        )
    }

    final class Coordinator: NSObject {
        let hostingView: NSHostingView<Content>
        private weak var scrollView: DragScrollableNSScrollView?
        private lazy var panGestureRecognizer: NSPanGestureRecognizer = {
            let recognizer = NSPanGestureRecognizer(target: self, action: #selector(handlePanGesture(_:)))
            return recognizer
        }()
        private var panStartOriginX: CGFloat = 0
        private var lastScrollRequestID = 0

        init(rootView: Content) {
            hostingView = NSHostingView(rootView: rootView)
        }

        func attach(to scrollView: DragScrollableNSScrollView) {
            self.scrollView = scrollView
            if !(hostingView.gestureRecognizers.contains { $0 === panGestureRecognizer }) {
                hostingView.addGestureRecognizer(panGestureRecognizer)
            }
        }

        func update(rootView: Content) {
            hostingView.rootView = rootView
            hostingView.layoutSubtreeIfNeeded()
            let fittingSize = hostingView.fittingSize
            hostingView.frame = NSRect(origin: .zero, size: fittingSize)

            guard let scrollView else { return }
            let maxY = max(scrollView.contentSize.height, fittingSize.height)
            hostingView.setFrameSize(NSSize(width: fittingSize.width, height: maxY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        func applyScrollRequest(requestID: Int, delta: CGFloat) {
            guard requestID != lastScrollRequestID else { return }
            lastScrollRequestID = requestID
            guard let scrollView else { return }

            let maxOffsetX = max(0, hostingView.frame.width - scrollView.contentView.bounds.width)
            let step = scrollView.contentView.bounds.width * 0.72 * delta
            let newOriginX = min(max(scrollView.contentView.bounds.origin.x + step, 0), maxOffsetX)
            scrollView.contentView.scroll(to: NSPoint(x: newOriginX, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        @objc
        private func handlePanGesture(_ gestureRecognizer: NSPanGestureRecognizer) {
            guard let scrollView else { return }

            switch gestureRecognizer.state {
            case .began:
                panStartOriginX = scrollView.contentView.bounds.origin.x
            case .changed:
                let translation = gestureRecognizer.translation(in: hostingView)
                let maxOffsetX = max(0, hostingView.frame.width - scrollView.contentView.bounds.width)
                let newOriginX = min(max(panStartOriginX - translation.x, 0), maxOffsetX)
                scrollView.contentView.scroll(to: NSPoint(x: newOriginX, y: 0))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            default:
                break
            }
        }
    }
}

final class DragScrollableNSScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            scrollHorizontally(by: event.scrollingDeltaX)
        } else {
            super.scrollWheel(with: event)
        }
    }

    private func scrollHorizontally(by deltaX: CGFloat) {
        guard let documentView else { return }

        let maxOffsetX = max(0, documentView.frame.width - contentView.bounds.width)
        let newOriginX = min(max(contentView.bounds.origin.x - deltaX, 0), maxOffsetX)
        contentView.scroll(to: NSPoint(x: newOriginX, y: 0))
        reflectScrolledClipView(contentView)
    }
}
