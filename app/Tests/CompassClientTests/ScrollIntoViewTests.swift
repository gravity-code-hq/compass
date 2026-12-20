import CoreGraphics
import Foundation
import Testing
@testable import CompassClient

/// An element command first scrolls its element into view when the element
/// is out of view and the app supports `AXScrollToVisible`. The element here
/// is a fake: no Accessibility API, no real app.
@Suite struct ScrollIntoViewTests {
    static let window = CGRect(x: 100, y: 100, width: 800, height: 600)
    static let list = CGRect(x: 100, y: 200, width: 300, height: 400)  // a scroll area in that window

    /// A row of that list. `after`: the frames it reports once asked to
    /// scroll, one per reading (the last one repeats): an animated scroll.
    final class Row {
        var frame: CGRect?
        var clips: [CGRect] = [ScrollIntoViewTests.list, ScrollIntoViewTests.window]
        var supported = true
        var performs = true
        var after: [CGRect] = []
        private(set) var asked = 0
        private(set) var clipReads = 0
        private(set) var pauses = 0

        init(_ frame: CGRect?) { self.frame = frame }

        var target: ScrollIntoView.Target {
            ScrollIntoView.Target(
                frame: { [self] in
                    if asked > 0, !after.isEmpty { frame = after.count > 1 ? after.removeFirst() : after[0] }
                    return frame
                },
                clips: { [self] in
                    clipReads += 1
                    return clips
                },
                supported: { [self] in supported },
                perform: { [self] in
                    asked += 1
                    return performs
                })
        }

        func reveal() -> Bool { ScrollIntoView.reveal(target, sleep: { [self] _ in pauses += 1 }) }
    }

    static let shown = CGRect(x: 110, y: 300, width: 280, height: 20)  // inside the list
    static let below = CGRect(x: 110, y: 900, width: 280, height: 20)  // scrolled out, under the list's bottom edge

    @Test func outOfViewIsTheCentreOutsideAScrollAreaOrTheWindow() {
        let clips = [Self.list, Self.window]
        #expect(!ScrollIntoView.isHidden(Self.shown, clips: clips))
        #expect(ScrollIntoView.isHidden(Self.below, clips: clips))
        // In the window but scrolled out of the list (beside it, above it).
        #expect(ScrollIntoView.isHidden(CGRect(x: 500, y: 300, width: 100, height: 20), clips: clips))
        #expect(ScrollIntoView.isHidden(CGRect(x: 110, y: 150, width: 280, height: 20), clips: clips))
        // In no scroll area, off its window.
        #expect(ScrollIntoView.isHidden(CGRect(x: 950, y: 300, width: 40, height: 20), clips: [Self.window]))
        // Sticking out past an edge with its centre showing: left where it is.
        #expect(!ScrollIntoView.isHidden(CGRect(x: 110, y: 585, width: 280, height: 20), clips: clips))
        #expect(ScrollIntoView.isHidden(CGRect(x: 110, y: 595, width: 280, height: 20), clips: clips))
        // Nothing clips it (a menu item): never out of view.
        #expect(!ScrollIntoView.isHidden(Self.below, clips: []))
    }

    @Test func anElementOutOfViewIsScrolledIntoViewAndReadAgain() {
        let row = Row(Self.below)
        row.after = [Self.shown]
        #expect(row.reveal())
        #expect(row.asked == 1 && row.frame == Self.shown)
        #expect(row.pauses == 1)  // in view at once and still there one reading later: no more waiting
    }

    @Test func anElementInViewIsLeftAlone() {
        let row = Row(Self.shown)
        #expect(!row.reveal())
        #expect(row.asked == 0 && row.pauses == 0 && row.frame == Self.shown)
    }

    /// No `AXScrollToVisible`: exactly as before, and nothing more is read
    /// (the parents are not walked for an element that could not scroll).
    @Test func anElementThatCannotScrollIsActedOnAsBefore() {
        let row = Row(Self.below)
        row.supported = false
        #expect(!row.reveal())
        #expect(row.asked == 0 && row.clipReads == 0 && row.pauses == 0 && row.frame == Self.below)
        // The app refuses the action: also as before.
        let refused = Row(Self.below)
        refused.performs = false
        #expect(!refused.reveal())
        #expect(refused.asked == 1 && refused.pauses == 0 && refused.frame == Self.below)
        // Gone, or clipped by nothing: nothing to do.
        #expect(!Row(nil).reveal())
        let item = Row(Self.below)
        item.clips = []
        #expect(!item.reveal() && item.asked == 0)
    }

    /// An app that animates the scroll: the frame is read until it is in view
    /// and has stopped moving, so a click that follows lands on the element.
    @Test func anAnimatedScrollIsWaitedForUntilTheElementRests() {
        let row = Row(Self.below)
        let onTheWay = [700.0, 500, 380, 320].map { CGRect(x: 110, y: $0, width: 280, height: 20) }
        row.after = [Self.below] + onTheWay + [Self.shown]  // not started yet, moving, at rest
        #expect(row.reveal())
        #expect(row.frame == Self.shown && row.asked == 1)
        // One reading right after the action (not started yet), then one per
        // pause: four on the way, at rest, and at rest again.
        #expect(row.pauses == 6)
    }

    /// The action "worked" but the element never comes into view: give up
    /// after the settle time instead of waiting for ever; the caller reads
    /// the element again and acts on it where it is, as it would have.
    @Test func aScrollThatNeverArrivesIsNotWaitedForLong() {
        let row = Row(Self.below)
        #expect(row.reveal())
        #expect(row.asked == 1 && row.frame == Self.below)
        #expect(row.pauses == Int(ScrollIntoView.settleTimeout * 1_000_000) / Int(ScrollIntoView.pollUs))
        #expect(ScrollIntoView.settleTimeout <= 0.5)
    }
}
