import CoreGraphics
import Foundation
import CompassCore

/// A delayed transition belongs to the permission page which scheduled it.
public enum PermissionAdvance {
    public static func afterDelay<Page: Equatable>(
        from page: Page, delay: () async throws -> Void, current: () -> Page?
    ) async -> Bool {
        do { try await delay() } catch { return false }
        return !Task.isCancelled && current() == page
    }
}

/// The small helper shown next to System Settings while the user turns a
/// permission on: what it says, where it goes and when it leaves. Pure. The
/// panel itself lives in the app (PermissionGuidePanel.swift) and feeds this
/// with the System Settings window's frame, which macOS gives to any app
/// (window bounds and owner need no permission; titles and contents do, and
/// are never read).
public enum PermissionGuide {
    /// A privacy page of System Settings, by the anchor the app opens it with.
    public enum Page: String, CaseIterable, Sendable {
        case accessibility = "Privacy_Accessibility"
        case screenRecording = "Privacy_ScreenCapture"
        case microphone = "Privacy_Microphone"

        public init?(pane: String) { self.init(rawValue: pane) }

        /// The page's name as System Settings shows it on macOS `v`.
        public func name(_ v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
            switch self {
            case .accessibility: return ControlPermission.name(v)
            // macOS 15 renamed the page; macOS 14 still calls it Screen Recording.
            case .screenRecording: return v.majorVersion >= 15 ? "Screen & System Audio Recording" : "Screen Recording"
            case .microphone: return "Microphone"
            }
        }
    }

    public struct Words: Equatable, Sendable {
        /// The one thing to do: "Turn on Compass in this list".
        public var title: String
        /// Where that list is: "Privacy & Security › Accessibility".
        public var page: String
        /// What happens next, in one line.
        public var detail: String
        /// For VoiceOver, said once when the panel appears.
        public var spoken: String { "\(title). \(page). \(detail)" }
    }

    /// What the panel says for `page`. `appName`: the name macOS lists the app under.
    public static func words(_ page: Page, appName: String = "Compass",
                             os v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Words {
        let detail: String
        switch page {
        case .accessibility:
            detail = ControlPermission.note(v) ?? "It lets \(appName) click and type for you. This panel closes once it is on."
        case .screenRecording:
            detail = "It lets \(appName) see your screen. macOS may ask you to quit and reopen \(appName)."
        case .microphone:
            detail = "It lets \(appName) hear you while you hold the talk keys. This panel closes once it is on."
        }
        return Words(title: "Turn on \(appName) in this list", page: "Privacy & Security › \(page.name(v))", detail: detail)
    }

    // MARK: - Finding the System Settings window

    public static let settingsBundleID = "com.apple.systempreferences"

    /// The System Settings window among `CGWindowListCopyWindowInfo` rows:
    /// the largest normal window (layer 0, visible, at least 300 x 200) owned
    /// by one of `pids`. Only the owner, layer, alpha and bounds are read.
    public static func settingsWindow(in rows: [[String: Any]], pids: Set<Int32>) -> CGRect? {
        var best: CGRect?
        for row in rows {
            guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pids.contains(pid),
                  ((row[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0) == 0,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 300, rect.height >= 200 else { continue }
            if rect.width * rect.height > (best.map { $0.width * $0.height } ?? 0) { best = rect }
        }
        return best
    }

    // MARK: - Placement

    /// Which side of the System Settings window the panel is on, so its arrow
    /// points at the window.
    public enum Side: String, Equatable, Sendable {
        /// Right of the window (the list is on the window's right half): the arrow points left.
        case right
        /// Left of the window: the arrow points right.
        case left
        /// No room on either side: over the bottom of the window's sidebar, clear of the list.
        case inside
    }

    public struct Placement: Equatable, Sendable {
        public var frame: CGRect
        public var side: Side
    }

    /// Space between the panel and the window, and between the panel and the screen edge.
    public static let gap: CGFloat = 12
    /// The panel's top sits this far below the window's top, level with the top of the list.
    public static let topInset: CGFloat = 72

    /// Where a panel of size `panel` goes next to `window`, inside `screen`.
    /// All three in one coordinate space with y growing downwards (Quartz
    /// global points, as the window list reports). Right of the window when
    /// it fits, else left, else over the window's bottom-left corner (the
    /// sidebar), always fully on `screen`.
    public static func place(panel: CGSize, beside window: CGRect, in screen: CGRect) -> Placement {
        let minX = screen.minX + gap, maxX = screen.maxX - gap - panel.width
        let minY = screen.minY + gap, maxY = screen.maxY - gap - panel.height
        func clampX(_ x: CGFloat) -> CGFloat { max(minX, min(x, max(minX, maxX))) }
        func clampY(_ y: CGFloat) -> CGFloat { max(minY, min(y, max(minY, maxY))) }
        let y = clampY(window.minY + topInset)
        let right = window.maxX + gap
        if right <= maxX { return Placement(frame: CGRect(x: right, y: y, width: panel.width, height: panel.height), side: .right) }
        let left = window.minX - gap - panel.width
        if left >= minX { return Placement(frame: CGRect(x: left, y: y, width: panel.width, height: panel.height), side: .left) }
        let inside = CGPoint(x: clampX(window.minX + gap), y: clampY(window.maxY - gap - panel.height))
        return Placement(frame: CGRect(origin: inside, size: panel), side: .inside)
    }

    /// The screen a window is on: the one holding most of it; nil when it
    /// touches none (then the panel is hidden).
    public static func screen(for window: CGRect, among screens: [CGRect]) -> CGRect? {
        var best: (screen: CGRect, area: CGFloat)?
        for s in screens {
            let overlap = s.intersection(window)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (s, area) }
        }
        return best?.screen
    }

    /// Quartz global points (origin at the top left of the primary display,
    /// y down) to AppKit screen points (origin at its bottom left, y up),
    /// and back: the same flip both ways.
    public static func flipped(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: - When it shows and when it leaves

    /// Follows one guide from "System Settings is opening" to its end.
    /// Clock-injected: the app calls `step` a few times a second.
    public struct Tracker: Equatable, Sendable {
        public enum Step: Equatable, Sendable {
            /// No System Settings window to stand next to right now.
            case hide
            /// Stand next to this window (Quartz global points).
            case show(CGRect)
            case close(Reason)
        }

        public enum Reason: String, Equatable, Sendable {
            case granted, settingsClosed, neverAppeared
        }

        /// System Settings can take a while to open; without a window by then, the guide gives up.
        public static let appearTimeout: TimeInterval = 20
        /// The window is gone for a moment while it moves between Spaces or
        /// displays; only this long without it counts as closed.
        public static let goneGrace: TimeInterval = 1

        private let startedAt: TimeInterval
        private var lastSeen: TimeInterval?

        public init(startedAt: TimeInterval) { self.startedAt = startedAt }

        /// `granted`: the permission is on now. `window`: the System Settings
        /// window's frame, nil when it has none on screen.
        public mutating func step(granted: Bool, window: CGRect?, now: TimeInterval) -> Step {
            if granted { return .close(.granted) }
            if let window {
                lastSeen = now
                return .show(window)
            }
            if let lastSeen {
                return now - lastSeen >= Self.goneGrace ? .close(.settingsClosed) : .hide
            }
            return now - startedAt >= Self.appearTimeout ? .close(.neverAppeared) : .hide
        }
    }
}
