import Foundation

/// Whole-display capture shows one display. A request about something on
/// another display failed, because the model never saw it: so capture moves
/// to the display the user points at when they ask. Pure, so the rule is testable.
public enum PointerDisplay {
    /// The display capture should move to before a request goes out, or nil
    /// to leave it alone. Only whole-display capture with no target app
    /// (never Private mode), never in the middle of a running task, and only
    /// when the pointer is on a connected display other than the captured
    /// one. `capturing`: the display captured now, nil when nothing is.
    /// A point on the shared edge of two displays belongs to the one it
    /// starts (`DisplayGeometry.contains`: left and top edges count, right
    /// and bottom do not); a point on no display moves nothing.
    public static func toSwitch(pointer: (x: Double, y: Double), displays: [DisplayGeometry], capturing: UInt32?,
                                mode: CaptureMode, targetApp: String?, taskRunning: Bool) -> UInt32? {
        guard mode == .screen, targetApp == nil, !taskRunning, displays.count > 1, let capturing,
              let under = displays.first(where: { $0.contains(pointer.x, pointer.y) }), under.id != capturing else { return nil }
        return under.id
    }
}

/// Requests held back while capture moves to another display: they go, in
/// the order they were made, once the first frame of that display went to
/// the brain, or when the wait's timeout fires, whichever is first.
public struct DisplayWait {
    /// How long a request waits for the new display's first frame (s).
    public static let limit = 1.5

    /// The display whose first frame is awaited; nil when nothing waits.
    public private(set) var display: UInt32?
    private var held: [() -> Void] = []
    private var round = 0

    public init() {}

    public var waiting: Bool { display != nil }

    /// Start waiting for `display`. The token goes back in with `expire`, so
    /// the timeout of an earlier wait never ends a later one.
    public mutating func begin(_ display: UInt32) -> Int {
        round += 1
        self.display = display
        return round
    }

    /// Keep `request` until the wait ends.
    public mutating func hold(_ request: @escaping () -> Void) { held.append(request) }

    /// A frame of `shown` went to the brain: the held requests, when that is
    /// the awaited display. A late frame of the old display releases nothing.
    public mutating func frame(of shown: UInt32) -> [() -> Void] {
        guard waiting, shown == display else { return [] }
        return release()
    }

    /// The timeout of wait `token` fired: the held requests go anyway.
    public mutating func expire(_ token: Int) -> [() -> Void] {
        guard waiting, token == round else { return [] }
        return release()
    }

    /// The user stopped, or the session closed: nothing held is sent.
    public mutating func cancel() {
        display = nil
        held = []
    }

    private mutating func release() -> [() -> Void] {
        let out = held
        display = nil
        held = []
        return out
    }
}
