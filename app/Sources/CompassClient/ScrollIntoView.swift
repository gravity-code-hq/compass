import ApplicationServices
import CoreGraphics
import Foundation

/// Before an element command (`press #N`, `type #N`, `focus #N`) acts: bring
/// the element into view when it is scrolled out of its scroll area or lies
/// outside its window.
///
/// The accessibility tree lists rows and controls that are scrolled out of
/// sight, with frames past the edge of what shows. Some apps refuse to press
/// or focus those, and a click at such an element's centre lands on whatever
/// does show there. `AXScrollToVisible` asks the app to scroll the element
/// into view. An element without that action is acted on exactly as before.
///
/// Only acting commands scroll: Guide (`point #N`, drawings) and Dry-run
/// never do, since scrolling changes the app.
enum ScrollIntoView {
    static let action = "AXScrollToVisible"
    /// How many parents are read looking for scroll areas and the window.
    static let maxDepth = 32
    /// How long the frame may take to come to rest in view after the action
    /// (apps that animate the scroll), and how often it is read meanwhile.
    static let settleTimeout = 0.4
    static let pollUs: useconds_t = 20_000

    /// One element as closures, so tests need no Accessibility API.
    struct Target {
        /// Its frame now (Quartz global points); nil when it is gone.
        var frame: () -> CGRect?
        /// The frames that clip it: every scroll area around it, and its window.
        var clips: () -> [CGRect]
        var supported: () -> Bool
        var perform: () -> Bool
    }

    /// Out of view: the centre of `frame`, where a click would land, lies
    /// outside one of `clips`. An element that only sticks out past an edge
    /// is left where it is: scrolling moves every other element the brain
    /// was shown.
    static func isHidden(_ frame: CGRect, clips: [CGRect]) -> Bool {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        return clips.contains { !$0.contains(centre) }
    }

    /// Scroll `t` into view when it is out of view and supports the action.
    /// True when the action ran: the caller reads the element again. After
    /// the action the frame is read until it is in view and two readings
    /// agree (an animated scroll has stopped), for at most `timeout`.
    static func reveal(_ t: Target, timeout: Double = settleTimeout, sleep: (useconds_t) -> Void = { usleep($0) }) -> Bool {
        // The cheap question first: most elements of most apps lack the action,
        // and then nothing more is read.
        guard t.supported(), let frame = t.frame() else { return false }
        let clips = t.clips()
        guard isHidden(frame, clips: clips), t.perform() else { return false }
        var last = t.frame()
        let polls = max(0, Int((timeout * 1_000_000 / Double(pollUs)).rounded()))
        for _ in 0..<polls {
            sleep(pollUs)
            let now = t.frame()
            // The scroll area and the window stay put; only the element moves.
            if let now, now == last, !isHidden(now, clips: clips) { break }
            last = now
        }
        return true
    }

    /// The frames of the scroll areas around `node` and of its window.
    static func clips(of node: AXNode) -> [CGRect] {
        var out: [CGRect] = []
        var next = node.parent
        for _ in 0..<maxDepth {
            guard let n = next else { return out }
            let role = n.role
            if role == "AXScrollArea" || role == "AXWindow", let f = n.frame { out.append(f) }
            if role == "AXWindow" || role == "AXApplication" { return out }
            next = n.parent
        }
        // A deep tree: ask for the window directly.
        if let f = node.node(kAXWindowAttribute)?.frame { out.append(f) }
        return out
    }
}

extension ScrollIntoView.Target {
    init(_ node: AXNode) {
        frame = { node.frame }
        clips = { ScrollIntoView.clips(of: node) }
        supported = { node.actions.contains(ScrollIntoView.action) }
        perform = { node.perform(ScrollIntoView.action) }
    }
}
