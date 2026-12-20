import CoreGraphics
import Foundation
import CompassCore
import Testing
@testable import CompassClient

/// The permission helper's pure parts: its words, where it goes next to the
/// System Settings window, and when it leaves. No window is opened or listed.
@Suite struct PermissionGuideTests {
    let panel = CGSize(width: 270, height: 100)
    /// A 1440 x 900 display without its menu bar, Quartz points (y down).
    let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let sonoma = OperatingSystemVersion(majorVersion: 14, minorVersion: 5, patchVersion: 0)
    let sequoia = OperatingSystemVersion(majorVersion: 15, minorVersion: 2, patchVersion: 0)

    // MARK: Words

    @Test func itSaysExactlyWhichSwitchToTurnOnAndOnWhichPage() {
        let ax = PermissionGuide.words(.accessibility, os: sequoia)
        #expect(ax.title == "Turn on Compass in this list")
        #expect(ax.page == "Privacy & Security › Accessibility")
        #expect(ax.detail.contains("click and type"))

        let screen = PermissionGuide.words(.screenRecording, os: sequoia)
        #expect(screen.title == "Turn on Compass in this list")
        #expect(screen.page == "Privacy & Security › Screen & System Audio Recording")
        #expect(screen.detail.contains("quit and reopen"))
        #expect(PermissionGuide.words(.screenRecording, os: sonoma).page == "Privacy & Security › Screen Recording")

        let mic = PermissionGuide.words(.microphone, appName: "Compass Dev", os: sequoia)
        #expect(mic.title == "Turn on Compass Dev in this list")
        #expect(mic.page == "Privacy & Security › Microphone")
        #expect(mic.spoken == "\(mic.title). \(mic.page). \(mic.detail)")
    }

    @Test func thePageIsNamedAsThisMacOSNamesIt() {
        // macOS 27.3 moved Accessibility for apps like Compass to another page (ControlPermission).
        let moved = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        let words = PermissionGuide.words(.accessibility, os: moved)
        #expect(words.page == "Privacy & Security › \(ControlPermission.overrideName)")
        #expect(words.detail == ControlPermission.note(moved))
    }

    @Test func onlyThePrivacyPagesTheAppOpensHaveAGuide() {
        #expect(PermissionGuide.Page(pane: "Privacy_Accessibility") == .accessibility)
        #expect(PermissionGuide.Page(pane: "Privacy_ScreenCapture") == .screenRecording)
        #expect(PermissionGuide.Page(pane: "Privacy_Microphone") == .microphone)
        #expect(PermissionGuide.Page(pane: "Privacy_Camera") == nil)
        #expect(PermissionGuide.Page(pane: "") == nil)
    }

    // MARK: Placement

    @Test func itStandsRightOfTheWindowLevelWithTheList() {
        let window = CGRect(x: 200, y: 100, width: 720, height: 600)
        let p = PermissionGuide.place(panel: panel, beside: window, in: screen)
        #expect(p.side == .right)
        #expect(p.frame == CGRect(x: 920 + 12, y: 100 + 72, width: 270, height: 100))
        #expect(!p.frame.intersects(window), "it never covers the list when there is room")
        #expect(screen.contains(p.frame))
    }

    @Test func itFollowsTheWindowAsItMoves() {
        var window = CGRect(x: 200, y: 100, width: 720, height: 600)
        let before = PermissionGuide.place(panel: panel, beside: window, in: screen)
        window.origin.x += 80
        window.origin.y += 40
        let after = PermissionGuide.place(panel: panel, beside: window, in: screen)
        #expect(after.side == .right)
        #expect(after.frame.minX == before.frame.minX + 80)
        #expect(after.frame.minY == before.frame.minY + 40)
    }

    @Test func withNoRoomOnTheRightItGoesToTheLeft() {
        let window = CGRect(x: 700, y: 100, width: 720, height: 600)  // 20 pt from the right edge
        let p = PermissionGuide.place(panel: panel, beside: window, in: screen)
        #expect(p.side == .left)
        #expect(p.frame.maxX == window.minX - 12)
        #expect(!p.frame.intersects(window))
        #expect(screen.contains(p.frame))
    }

    @Test func withNoRoomOnEitherSideItSitsOverTheSidebarNotTheList() {
        let window = CGRect(x: 40, y: 60, width: 1380, height: 800)  // nearly the whole screen
        let p = PermissionGuide.place(panel: panel, beside: window, in: screen)
        #expect(p.side == .inside)
        #expect(p.frame.minX == window.minX + 12, "the window's left edge: the sidebar")
        #expect(p.frame.maxY == window.maxY - 12, "its bottom, clear of the list at the top right")
        #expect(window.contains(p.frame) && screen.contains(p.frame))
    }

    @Test func itAlwaysStaysOnTheScreen() {
        // The window hangs off the bottom and the top of the screen.
        let low = PermissionGuide.place(panel: panel, beside: CGRect(x: 100, y: 850, width: 720, height: 600), in: screen)
        #expect(low.frame.maxY == screen.maxY - 12)
        let high = PermissionGuide.place(panel: panel, beside: CGRect(x: 100, y: -400, width: 720, height: 600), in: screen)
        #expect(high.frame.minY == screen.minY + 12)
        // A screen smaller than the panel still gets a frame at its top left, never a crash.
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 80)
        let cramped = PermissionGuide.place(panel: panel, beside: CGRect(x: 0, y: 0, width: 200, height: 80), in: tiny)
        #expect(cramped.frame.origin == CGPoint(x: 12, y: 12))
        // A window that fills the screen and reaches past it.
        let full = PermissionGuide.place(panel: panel, beside: CGRect(x: -10, y: 0, width: 1500, height: 1000), in: screen)
        #expect(full.side == .inside && screen.contains(full.frame))
    }

    @Test func itUsesTheScreenTheWindowIsMostlyOn() {
        let main = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        #expect(PermissionGuide.screen(for: CGRect(x: 200, y: 100, width: 720, height: 600), among: [main, second]) == main)
        #expect(PermissionGuide.screen(for: CGRect(x: 1700, y: 100, width: 720, height: 600), among: [main, second]) == second)
        // Dragged across the edge: 300 of its 720 points are on the first screen.
        #expect(PermissionGuide.screen(for: CGRect(x: 1140, y: 100, width: 720, height: 600), among: [main, second]) == second)
        #expect(PermissionGuide.screen(for: CGRect(x: 5000, y: 5000, width: 720, height: 600), among: [main, second]) == nil)
        #expect(PermissionGuide.screen(for: CGRect(x: 0, y: 0, width: 10, height: 10), among: []) == nil)

        // On the second screen it is placed inside that screen.
        let window = CGRect(x: 1700, y: 100, width: 720, height: 600)
        #expect(second.contains(PermissionGuide.place(panel: panel, beside: window, in: second).frame))
    }

    @Test func quartzAndAppKitPointsFlipBothWays() {
        // Primary display 900 points tall: Quartz y 100 from the top is AppKit y 700 for a 100 pt tall rect.
        let quartz = CGRect(x: 932, y: 100, width: 270, height: 100)
        let appKit = PermissionGuide.flipped(quartz, primaryHeight: 900)
        #expect(appKit == CGRect(x: 932, y: 700, width: 270, height: 100))
        #expect(PermissionGuide.flipped(appKit, primaryHeight: 900) == quartz)
        // A display above the primary one has negative Quartz y and AppKit y above the primary's height.
        #expect(PermissionGuide.flipped(CGRect(x: 0, y: -1080, width: 100, height: 100), primaryHeight: 900).minY == 1880)
    }

    // MARK: Finding the window

    func row(pid: Int32, layer: Int = 0, alpha: Double = 1, _ r: CGRect) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowAlpha as String: NSNumber(value: alpha), kCGWindowBounds as String: r.dictionaryRepresentation as NSDictionary]
    }

    @Test func theSystemSettingsWindowIsFoundByItsOwnerAndBoundsOnly() {
        let settings = CGRect(x: 300, y: 120, width: 720, height: 640)
        let rows = [
            row(pid: 10, CGRect(x: 0, y: 0, width: 1440, height: 900)),  // another app, larger
            row(pid: 77, layer: 25, CGRect(x: 0, y: 0, width: 1440, height: 25)),  // a menu-bar item of System Settings
            row(pid: 77, CGRect(x: 400, y: 300, width: 260, height: 120)),  // a small sheet of its own
            row(pid: 77, alpha: 0, CGRect(x: 0, y: 0, width: 2000, height: 2000)),  // invisible
            row(pid: 77, settings),
        ]
        #expect(PermissionGuide.settingsWindow(in: rows, pids: [77]) == settings)
        #expect(PermissionGuide.settingsWindow(in: rows, pids: []) == nil, "System Settings is not running")
        #expect(PermissionGuide.settingsWindow(in: [], pids: [77]) == nil)
        #expect(PermissionGuide.settingsWindow(in: [["kCGWindowName": "Passwords"]], pids: [77]) == nil, "a row without owner or bounds")
        #expect(PermissionGuide.settingsBundleID == "com.apple.systempreferences")
    }

    // MARK: Lifecycle

    @Test func itWaitsForSystemSettingsToOpenThenStandsNextToIt() {
        var t = PermissionGuide.Tracker(startedAt: 100)
        let window = CGRect(x: 200, y: 100, width: 720, height: 600)
        let opening = t.step(granted: false, window: nil, now: 100.5)
        #expect(opening == .hide)
        let shown = t.step(granted: false, window: window, now: 101)
        #expect(shown == .show(window))
        let moved = window.offsetBy(dx: 50, dy: 20)
        let following = t.step(granted: false, window: moved, now: 101.1)
        #expect(following == .show(moved))
    }

    @Test func itLeavesWhenThePermissionIsGranted() {
        var t = PermissionGuide.Tracker(startedAt: 0)
        let window = CGRect(x: 200, y: 100, width: 720, height: 600)
        _ = t.step(granted: false, window: window, now: 1)
        let done = t.step(granted: true, window: window, now: 2)
        #expect(done == .close(.granted))
        // Granted before System Settings even opened (the system prompt did it).
        var early = PermissionGuide.Tracker(startedAt: 0)
        let atOnce = early.step(granted: true, window: nil, now: 0.1)
        #expect(atOnce == .close(.granted))
    }

    @Test func itLeavesWhenSystemSettingsClosesButNotForAMomentWithoutItsWindow() {
        var t = PermissionGuide.Tracker(startedAt: 0)
        let window = CGRect(x: 200, y: 100, width: 720, height: 600)
        _ = t.step(granted: false, window: window, now: 5)
        let blink = t.step(granted: false, window: nil, now: 5.4)
        #expect(blink == .hide, "between Spaces: hidden, not gone")
        let back = t.step(granted: false, window: window, now: 5.6)
        #expect(back == .show(window))
        let gone = t.step(granted: false, window: nil, now: 6.0)
        #expect(gone == .hide)
        let closed = t.step(granted: false, window: nil, now: 6.7)
        #expect(closed == .close(.settingsClosed))
    }

    @Test func itGivesUpWhenSystemSettingsNeverShowsAWindow() {
        var t = PermissionGuide.Tracker(startedAt: 10)
        let waiting = t.step(granted: false, window: nil, now: 29.9)
        #expect(waiting == .hide)
        let gaveUp = t.step(granted: false, window: nil, now: 30)
        #expect(gaveUp == .close(.neverAppeared))
    }
}
