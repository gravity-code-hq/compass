import AppKit
import ApplicationServices
import Carbon
import CompassCore

/// The text the user has selected, read once when they ask, so "fix this" or
/// "summarize this" has a subject (`selection` on the request).
///
/// Read only from the app AX may read: the target in Private mode, else the
/// app the user is working in. Never from a password field, never while
/// Secure Input is on, and never without Accessibility access.
public enum SelectedText {
    /// What goes on the wire: trimmed and cut to `WireLimits.selectionChars`;
    /// nil when nothing is selected or the field is a password field.
    public static func wire(_ raw: String?, secure: Bool) -> String? {
        guard !secure, let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.prefixScalars(WireLimits.selectionChars)
    }

    /// The selection in `app`'s focused element. An app that does not answer
    /// within a tenth of a second has no selection as far as a request goes.
    public static func read(of app: NSRunningApplication?) -> String? {
        guard AXPermission.trusted, !IsSecureEventInputEnabled(), let app,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let root = AXNode.application(pid: app.processIdentifier)
        AXUIElementSetMessagingTimeout(root.element, 0.1)
        guard let focused = root.focused else { return nil }
        AXUIElementSetMessagingTimeout(focused.element, 0.1)
        return wire(focused.string(kAXSelectedTextAttribute), secure: focused.isSecure)
    }
}

/// The app the user is working in. Typing a request brings Compass forward,
/// so the frontmost app is then Compass itself: this remembers the one before.
public final class UserApp {
    public static let shared = UserApp()
    private let own = ProcessInfo.processInfo.processIdentifier
    private var observer: NSObjectProtocol?
    private var last: NSRunningApplication?

    /// Start remembering (idempotent). Call on the main thread.
    public func start() {
        guard observer == nil else { return }
        note(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] n in
            self?.note(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    private func note(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != own { last = app }
    }

    /// The frontmost app, or the last one before Compass came forward; nil
    /// once that app has quit.
    public var current: NSRunningApplication? {
        note(NSWorkspace.shared.frontmostApplication)
        return last.flatMap { $0.isTerminated ? nil : $0 }
    }
}
