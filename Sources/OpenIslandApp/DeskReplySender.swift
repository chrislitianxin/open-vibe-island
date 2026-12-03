import AppKit
import ApplicationServices

/// Fills a Claude Desktop session's message box with one of its own reply choices.
///
/// Claude Desktop's `claude://code/continue` link opens a session but carries no
/// message, so the reply is pasted. Claude Desktop's window title does not name
/// the session, so nothing proves the focused box belongs to it: the sender
/// never presses Return. The user sees the session and sends the reply.
@MainActor
enum DeskReplySender {
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    static let focusDelay: TimeInterval = 1.2
    private static let textRoles: Set<String> = [kAXTextAreaRole as String, kAXTextFieldRole as String]

    /// Returns false when the session link could not be opened.
    @discardableResult
    static func send(_ reply: String, toDesktopSession sessionID: String) -> Bool {
        guard let link = ClaudeDesktopSessionLocator.continueURL(forDesktopSessionID: sessionID),
              let url = URL(string: link),
              NSWorkspace.shared.open(url) else { return false }
        let pasteboard = NSPasteboard.general
        guard AXIsProcessTrusted() else {
            put(reply, on: pasteboard)
            return true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + focusDelay) {
            guard let box = emptyClaudeTextBox() else {
                put(reply, on: pasteboard)
                return
            }
            let saved = snapshot(pasteboard)
            put(reply, on: pasteboard)
            press(keyCode: 9, flags: .maskCommand)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if value(of: box) == reply {
                    restore(saved, to: pasteboard)
                }
            }
        }
        return true
    }

    /// The focused text box in a frontmost Claude Desktop, only while it is empty,
    /// so a draft the user is typing is never touched.
    private static func emptyClaudeTextBox() -> AXUIElement? {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID else { return nil }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        let box = element as! AXUIElement
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(box, kAXRoleAttribute as CFString, &role) == .success,
              let roleName = role as? String, textRoles.contains(roleName),
              (value(of: box) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return box
    }

    private static func value(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func put(_ text: String, on pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Every item and type on the pasteboard, so images, files and rich text come back too.
    private static func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
    }

    private static func restore(_ items: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let restored = items.map { types -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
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
