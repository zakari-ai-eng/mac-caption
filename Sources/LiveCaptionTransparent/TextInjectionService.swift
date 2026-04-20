import ApplicationServices
import Foundation

final class TextInjectionService {
    private var targetElement: AXUIElement?
    private var targetProcessIdentifier: pid_t?

    func requestAccess(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func captureFocusedInput(ignoring processIdentifier: pid_t) -> Bool {
        guard requestAccess(prompt: false) else { return false }
        guard let focusedElement = focusedElement() else { return false }

        var focusedProcessIdentifier: pid_t = 0
        AXUIElementGetPid(focusedElement, &focusedProcessIdentifier)
        guard focusedProcessIdentifier != processIdentifier else { return false }

        targetElement = focusedElement
        targetProcessIdentifier = focusedProcessIdentifier
        return true
    }

    func clearCapturedInput() {
        targetElement = nil
        targetProcessIdentifier = nil
    }

    func syncCapturedInput(with text: String) -> Bool {
        guard requestAccess(prompt: false) else { return false }
        guard let targetElement else { return false }
        return setValue(of: targetElement, to: text)
    }

    private func focusedElement() -> AXUIElement? {
        let systemWideElement = AXUIElementCreateSystemWide()
        var focusedElement: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElement
        )

        guard error == .success, let focusedElement else { return nil }
        return (focusedElement as! AXUIElement)
    }

    private func setValue(of element: AXUIElement, to text: String) -> Bool {
        let result = AXUIElementSetAttributeValue(
            element,
            kAXValueAttribute as CFString,
            text as CFTypeRef
        )

        guard result == .success else { return false }
        updateSelection(of: element, textLength: text.utf16.count)
        return true
    }

    private func updateSelection(of element: AXUIElement, textLength: Int) {
        var selectionRange = CFRange(location: textLength, length: 0)
        guard let selectionValue = AXValueCreate(.cfRange, &selectionRange) else {
            return
        }
        _ = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            selectionValue
        )
    }
}
