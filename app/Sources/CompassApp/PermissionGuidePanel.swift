import AppKit
import AVFoundation
import CompassClient
import CompassCore
import SwiftUI

/// What the helper panel shows: the one switch to turn on, the page it is
/// on, and an arrow toward the System Settings window.
struct PermissionGuideView: View {
    let words: PermissionGuide.Words
    var side: PermissionGuide.Side = .right
    var close: () -> Void = {}

    static let width: CGFloat = 270

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if side == .right { arrow("arrow.left") }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 6) {
                    Text(words.title).font(T.headline).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.ink2)
                            .frame(width: 18, height: 18).background(Circle().fill(P.ink.opacity(0.08)))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Close this helper").help("Close")
                }
                Text(words.page).font(T.label).foregroundStyle(P.canopyDeep).fixedSize(horizontal: false, vertical: true)
                Text(words.detail).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if side != .right { arrow("arrow.right") }
        }
        .padding(12)
        .frame(width: Self.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(P.hairlineStrong, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compass permission helper")
    }

    /// Points at the System Settings window.
    func arrow(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            .frame(width: 26, height: 26).background(Circle().fill(P.canopy)).accessibilityHidden(true)
    }
}

/// Shows the helper next to the System Settings window after the app opened
/// a privacy page there, keeps it next to that window while it moves, and
/// removes it when the permission is on or System Settings has closed.
///
/// It needs no permission itself: it asks the window server only for window
/// owners and bounds (never titles or contents), and reads this app's own
/// grants without prompting. It never activates Compass and never covers the
/// list unless the screen has no room beside the window.
final class PermissionGuideController {
    static let shared = PermissionGuideController()

    private var panel: NSPanel?
    private var timer: Timer?
    private var tracker: PermissionGuide.Tracker?
    private var page: PermissionGuide.Page?
    private var shownSide: PermissionGuide.Side?

    /// The window list, front to back; replaced in tests.
    var windowRows: () -> [[String: Any]] = {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }
    /// System Settings' process ids (empty while it is not running); replaced in tests.
    var settingsPIDs: () -> Set<Int32> = {
        Set(NSRunningApplication.runningApplications(withBundleIdentifier: PermissionGuide.settingsBundleID)
            .map(\.processIdentifier))
    }
    /// Is the permission on now (read without prompting); replaced in tests.
    var granted: (PermissionGuide.Page) -> Bool = { page in
        switch page {
        case .accessibility: return AXIsProcessTrusted()
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The name macOS lists this app under.
    var appName: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "Compass"

    /// Where the panel is now (AppKit screen points); nil while it is not shown.
    var shownFrame: NSRect? { panel?.isVisible == true ? panel?.frame : nil }

    /// How often the panel catches up with the window (10 times a second, only while it is up).
    static let interval: TimeInterval = 0.1

    /// The app just opened `pane` in System Settings.
    func show(pane: String) {
        guard let page = PermissionGuide.Page(pane: pane), !granted(page) else { return }
        close()
        self.page = page
        tracker = PermissionGuide.Tracker(startedAt: clock())
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        Announcer.shared.announce(PermissionGuide.words(page, appName: appName).spoken, high: true)
    }

    func close() {
        timer?.invalidate()
        timer = nil
        tracker = nil
        page = nil
        shownSide = nil
        panel?.orderOut(nil)
        panel = nil
    }

    func tick() {
        guard let page, var t = tracker else { return }
        let window = PermissionGuide.settingsWindow(in: windowRows(), pids: settingsPIDs())
        let step = t.step(granted: granted(page), window: window, now: clock())
        tracker = t
        switch step {
        case .close: close()
        case .hide: panel?.orderOut(nil)
        case .show(let window): place(page, beside: window)
        }
    }

    /// Puts the panel next to `window` (Quartz global points).
    private func place(_ page: PermissionGuide.Page, beside window: CGRect) {
        // NSScreen frames are AppKit points; the first screen is the primary one, whose height flips y.
        guard let primary = NSScreen.screens.first?.frame.height else { return }
        let screens = NSScreen.screens.map { PermissionGuide.flipped($0.visibleFrame, primaryHeight: primary) }
        guard let screen = PermissionGuide.screen(for: window, among: screens) else {
            panel?.orderOut(nil)
            return
        }
        let p = panel ?? makePanel()
        panel = p
        var placement = PermissionGuide.place(panel: p.frame.size, beside: window, in: screen)
        if placement.side != shownSide {  // the arrow points the other way: draw again, then place by the new size
            shownSide = placement.side
            let host = NSHostingView(rootView: PermissionGuideView(words: PermissionGuide.words(page, appName: appName),
                                                                    side: placement.side, close: { [weak self] in self?.close() }))
            p.contentView = host
            p.setContentSize(host.fittingSize)
            placement = PermissionGuide.place(panel: p.frame.size, beside: window, in: screen)
        }
        let frame = PermissionGuide.flipped(placement.frame, primaryHeight: primary)
        if p.frame.origin != frame.origin { p.setFrameOrigin(frame.origin) }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: PermissionGuideView.width, height: 90),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating  // above System Settings, which is a normal window
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.setAccessibilityLabel("Compass permission helper")
        return p
    }
}
