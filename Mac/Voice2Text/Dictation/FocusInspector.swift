import AppKit
import ApplicationServices

/// Asks the Accessibility API whether the focused UI element can take typed text,
/// so we only paste when there's somewhere for the text to go.
nonisolated enum FocusInspector {
    enum Focus: Equatable {
        /// A text field, text view, search box, editable web field…
        case editable
        /// Something definitely not editable has focus (a list, a button, a web page with no field
        /// selected, the desktop) or nothing has focus at all.
        case notEditable
        /// The app doesn't answer (common in Electron apps such as Slack): paste, as before.
        case unknown
    }

    private static let textRoles: Set<String> = [
        kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField",
    ]

    static func focus() -> Focus { inspect().focus }

    /// The focus, plus the focused element's frame in screen coordinates (AppKit, bottom-left origin)
    /// when it can take text — for the "pasting here" outline.
    static func inspect() -> (focus: Focus, frame: CGRect?) {
        var element: AXUIElement?
        let focus = focus(element: &element)
        guard focus == .editable, let element, let frame = frame(of: element) else { return (focus, nil) }
        return (focus, frame)
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &point), // swiftlint:disable:this force_cast
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size), // swiftlint:disable:this force_cast
              size.width > 4, size.height > 4 else { return nil }
        // Accessibility uses a top-left origin on the main display; AppKit uses bottom-left.
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return nil }
        return CGRect(x: point.x, y: mainHeight - point.y - size.height, width: size.width, height: size.height)
    }

    private static func focus(element out: inout AXUIElement?) -> Focus {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)

        var appRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
              let appRef, CFGetTypeID(appRef) == AXUIElementGetTypeID() else { return .unknown }
        let app = appRef as! AXUIElement // swiftlint:disable:this force_cast

        var elementRef: CFTypeRef?
        switch AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &elementRef) {
        case .success: break
        case .noValue: return .notEditable // the app answered: nothing is focused
        default: return .unknown
        }
        guard let elementRef, CFGetTypeID(elementRef) == AXUIElementGetTypeID() else { return .unknown }
        let element = elementRef as! AXUIElement // swiftlint:disable:this force_cast
        out = element

        if let role = string(element, kAXRoleAttribute), textRoles.contains(role) { return .editable }
        // contenteditable areas in browsers, rich text views, terminals…
        if bool(element, "AXEditable") == true { return .editable }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue {
            return .editable
        }
        if AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success, settable.boolValue {
            return .editable
        }
        return .notEditable
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }
}
