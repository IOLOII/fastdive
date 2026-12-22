import AppKit
import ApplicationServices

/// Short names for the accessibility calls that Fastdive uses.
enum AX {
    static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        // An app that hangs must not hang Fastdive.
        AXUIElementSetMessagingTimeout(app, 0.4)
        return app
    }

    static func get(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = get(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        get(element, name) as? [AXUIElement] ?? []
    }

    static func text(_ element: AXUIElement, _ name: String) -> String {
        get(element, name) as? String ?? ""
    }

    /// Many attributes in one trip to the app. What it does not have comes back as nil.
    static func many(_ element: AXUIElement, _ names: CFArray) -> [CFTypeRef?] {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &values) == .success, let all = values as? [CFTypeRef] else { return [] }
        return all.map { value in
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { return nil }
            return CFGetTypeID(value) == CFNullGetTypeID() ? nil : value
        }
    }

    static func point(_ value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &p) ? p : nil
    }

    static func size(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &s) ? s : nil
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = point(get(element, kAXPositionAttribute)), let s = size(get(element, kAXSizeAttribute)) else { return nil }
        return CGRect(origin: p, size: s)
    }

    /// What a control is called: its title, or what it is described as.
    static func name(_ element: AXUIElement) -> String {
        let title = text(element, kAXTitleAttribute)
        if !title.isEmpty { return title }
        let description = text(element, kAXDescriptionAttribute)
        if !description.isEmpty { return description }
        if text(element, kAXRoleAttribute) == kAXStaticTextRole { return text(element, kAXValueAttribute) }
        let hint = text(element, "AXPlaceholderValue")
        return hint.isEmpty ? text(element, kAXHelpAttribute) : hint
    }

    static func window(of app: AXUIElement) -> AXUIElement? {
        element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) ?? elements(app, kAXWindowsAttribute).first
    }
}

/// The rights that macOS gives.
public enum Rights {
    public static var hands: Bool { AXIsProcessTrusted() }
    public static var eyes: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system's own question the first time, and the right page of Settings after.
    public static func askForHands() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) { open("Privacy_Accessibility") }
    }

    public static func askForEyes() {
        if !CGRequestScreenCaptureAccess() { open("Privacy_ScreenCapture") }
    }

    public static func open(_ page: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
    }
}
