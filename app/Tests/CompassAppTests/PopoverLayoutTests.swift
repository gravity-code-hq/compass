import AppKit
import CompassClient
import CompassCore
import SwiftUI
import Testing
@testable import CompassApp

/// Public #854, #1007: the real SwiftUI command box, laid out off screen with
/// the height limit of a 1920x1080 display (CommandBox.maxHeight). It has its
/// width before AppKit places it, grows to fit, then scrolls a long task inside
/// the limit with the composer still in place, and shrinks back when it ends.
/// After the test in public PR #854.
@MainActor
@Test func commandBoxGrowsToFitThenScrollsWithinTheScreenAndShrinks() async throws {
    _ = NSApplication.shared
    let suite = "ai.compass.popover-layout-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.chatgptSignIn = .missing
    state.status = .connected
    state.tasks = []
    #expect(PopoverView.preferredWidth == 720)
    let narrow = PopoverView(state: state, maximumHeight: 400, width: 390).makeController()
    #expect(narrow.preferredContentSize.width == 390)
    #expect(narrow.preferredContentSize.height <= 400)
    let limit: CGFloat = 937  // CommandBox.maxHeight on a 1920x1080 display with the Dock
    let host = PopoverView(state: state, maximumHeight: limit).makeController()
    // AppKit places the popover from this size, before the first window layout.
    #expect(host.preferredContentSize.width == PopoverView.preferredWidth)
    #expect(host.view.frame.width == PopoverView.preferredWidth)
    let window = NSWindow(contentViewController: host)
    defer { window.orderOut(nil) }

    func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    // SwiftUI reports the measured activity height on a later layout pass.
    func settle(overflow: Bool) async throws -> CGSize {
        for _ in 0..<200 {
            host.view.layoutSubtreeIfNeeded()
            let size = host.sizeThatFits(in: CGSize(width: PopoverView.preferredWidth, height: limit))
            if let scroll = scrollView(in: host.view), let doc = scroll.documentView,
               scroll.contentSize.height > 0, doc.frame.height >= scroll.contentSize.height,
               (doc.frame.height > scroll.contentSize.height) == overflow,
               (size.height == limit) == overflow {
                return size
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the command box did not settle with overflow = \(overflow)")
        return host.sizeThatFits(in: CGSize(width: PopoverView.preferredWidth, height: limit))
    }

    let idle = try await settle(overflow: false)
    #expect(idle.width == PopoverView.preferredWidth && idle.height < limit)
    var task = TaskRecord(id: "1", title: "Test", state: "active", started: Date(), mode: "background")
    task.steps = (1...60).map { Step(id: String($0), line: "test", text: "Step \($0)", status: .done) }
    state.tasks = [task]
    let tall = try await settle(overflow: true)
    #expect(tall.height == limit, "never taller than the screen allows")
    let scroll = try #require(scrollView(in: host.view))
    let document = try #require(scroll.documentView)
    document.scrollToVisible(CGRect(x: 0, y: document.frame.maxY - 1, width: 1, height: 1))
    #expect(scroll.documentVisibleRect.maxY >= document.frame.maxY - 1, "the last step is reachable")
    state.tasks = []
    #expect(try await settle(overflow: false) == idle)
}

@MainActor
@Test func commandBoxReflectsSavedBehaviorWithoutChangingIt() {
    let state = onboardingState()
    let box = PopoverView(state: state)
    state.mode = .background
    #expect(box.actionHint == nil)
    state.mode = .dryRun
    #expect(box.actionHint == "Preview only")
    #expect(state.effectiveMode == .dryRun)
    state.mode = .guide
    #expect(box.actionHint == "You click")
    state.mode = .drive
    state.driveConsent = true
    #expect(box.actionHint == "Controls your pointer")
    state.driveConsent = false
    #expect(box.actionHint == nil)
    #expect(state.effectiveMode == .background)
    state.useDemoModel()
    #expect(state.effectiveMode == .dryRun)
}

@MainActor
@Test func commandBoxLinksPermissionErrorsToTheirOwnSettingsPane() {
    #expect(PopoverView.permissionFix(ScreenCapturer.needsAccessibility)?.pane == "Privacy_Accessibility")
    #expect(PopoverView.permissionFix(InputReadiness.accessibility().full)?.pane == "Privacy_Accessibility")
    #expect(PopoverView.permissionFix(InputReadiness.screenRecording().full)?.pane == "Privacy_ScreenCapture")
    #expect(PopoverView.permissionFix(InputReadiness.microphone(.denied)!.full)?.pane == "Privacy_Microphone")
    #expect(PopoverView.permissionFix(InputReadiness.microphone(.restricted)!.full) == nil)
    #expect(PopoverView.permissionFix("Unable to reach the server") == nil)
}
