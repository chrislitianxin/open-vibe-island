import AppKit
import ApplicationServices

/// Answers a Claude Desktop session's open question with one of its choices.
///
/// Claude Desktop's `claude://code/continue` link opens a session but carries no
/// message, so the reply goes through the pasteboard: open the session, paste,
/// press Return. Keystrokes are sent only when Claude Desktop is frontmost and
/// its focused element is a text box; otherwise the reply stays on the
/// pasteboard for the user to paste.
@MainActor
enum DeskReplySender {
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    static let focusDelay: TimeInterval = 1.2
    private static let textRoles: Set<String> = [kAXTextAreaRole as String, kAXTextFieldRole as String]

    /// Returns false when the session link could not be opened.
    @discardableResult
    static func send(_ reply: String, toDesktopSession sessionID: String) -> Bool {
        guard let link = ClaudeDesktopSessionLocator.continueURL(forDesktopSessionID: sessionID),
              let url = URL(string: link) else { return false }
        let pasteboard = NSPasteboard.general
        let previous = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(reply, forType: .string)
        guard NSWorkspace.shared.open(url) else { return false }
        guard AXIsProcessTrusted() else { return true }

        DispatchQueue.main.asyncAfter(deadline: .now() + focusDelay) {
            guard canType() else { return }
            press(keyCode: 9, flags: .maskCommand)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard canType() else { return }
                press(keyCode: 36, flags: [])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard pasteboard.string(forType: .string) == reply else { return }
                    pasteboard.clearContents()
                    if let previous { pasteboard.setString(previous, forType: .string) }
                }
            }
        }
        return true
    }

    private static func canType() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID else { return false }
        return focusedRole().map(textRoles.contains) ?? false
    }

    private static func focusedRole() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXRoleAttribute as CFString, &role) == .success else {
            return nil
        }
        return role as? String
    }

    private static func press(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
