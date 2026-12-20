import Foundation

/// One OS input event. Pure value, so dry-run, tests and live backends see
/// exactly the same plan. Mirrors `act/events.py`.
public struct OSEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case mouseMove = "mouse_move", mouseDown = "mouse_down", mouseUp = "mouse_up", mouseDrag = "mouse_drag"
        case keyDown = "key_down", keyUp = "key_up", scroll, unicode, sleep
    }

    public var kind: Kind
    public var x: Double?
    public var y: Double?
    public var button: MouseButton = .left
    public var clickState: Int = 1
    public var keyCode: UInt16?
    public var key: String?
    public var flags: UInt64 = 0
    public var text: String?
    public var dx: Int = 0
    public var dy: Int = 0
    public var ms: Int = 0

    public init(_ kind: Kind, x: Double? = nil, y: Double? = nil, button: MouseButton = .left, clickState: Int = 1,
                key: String? = nil, flags: UInt64 = 0, text: String? = nil, dx: Int = 0, dy: Int = 0, ms: Int = 0)
    {
        self.kind = kind
        self.x = x
        self.y = y
        self.button = button
        self.clickState = clickState
        self.key = key
        self.keyCode = key.flatMap { Keys.codes[$0] }
        self.flags = flags
        self.text = text
        self.dx = dx
        self.dy = dy
        self.ms = ms
    }

    public var describe: String {
        let fl = flags != 0 ? " flags=0x\(String(flags, radix: 16))" : ""
        switch kind {
        case .mouseMove, .mouseDown, .mouseUp, .mouseDrag:
            let at = (x != nil && y != nil) ? String(format: "%.1f,%.1f", x!, y!) : "cursor"
            let btn = kind == .mouseMove ? "" : " \(button.rawValue)"
            let n = (kind == .mouseDown || kind == .mouseUp) && clickState > 1 ? " n=\(clickState)" : ""
            return "\(kind.rawValue)(\(at))\(btn)\(n)\(fl)"
        case .keyDown, .keyUp:
            return "\(kind.rawValue)(\(key ?? "?")=0x\(String(format: "%02x", keyCode ?? 0)))\(fl)"
        case .scroll:
            return String(format: "scroll(%.1f,%.1f dx=%d dy=%d)", x ?? 0, y ?? 0, dx, dy)
        case .unicode:
            let t = text ?? ""
            return "unicode(\"\(t.prefix(40))\(t.count > 40 ? "..." : "")\")"
        case .sleep:
            return "sleep(\(ms)ms)"
        }
    }
}

/// Keys and mouse button the agent is holding, in press order.
public struct HeldState: Equatable, Sendable {
    public var keys: [String] = []
    public var button: MouseButton?

    public init() {}

    public var modifiers: [String] { keys.filter(Keys.isModifier) }
    public var flags: UInt64 { Keys.flags(for: modifiers) }
    public var isEmpty: Bool { keys.isEmpty && button == nil }

    /// Names reported in `computer.input.nack.released`, e.g. ["shift", "mouse_left"].
    public var names: [String] { keys + (button.map { ["mouse_\($0.rawValue)"] } ?? []) }
}

public enum EventPlanner {
    public static let scrollPxPerLine = 40
    public static let typeChunk = 20  // CGEventKeyboardSetUnicodeString takes up to 20 UTF-16 units

    public enum PlanError: Error, Equatable { case noMapping }

    /// A drag moves in steps: `dragStepCount` per leg with `dragStepMs`
    /// between them. A timed drag (`ms=N`) shares one step per `dragStepMs`
    /// of its time between the legs by their length, so the pointer keeps one
    /// speed along the path; every leg gets at least one step (each waypoint
    /// is reached exactly) and the whole drag at most `maxDragSteps`.
    /// Mirrors `drag_steps` in act/events.py.
    public static let dragStepCount = 8
    public static let dragStepMs = 12
    public static let maxDragSteps = 600

    /// (steps for each leg of `path`, pause after each step in ms).
    public static func dragSteps(_ path: [(Double, Double)], ms: Int?) -> (steps: [Int], pause: Int) {
        let legs = path.count - 1
        guard let ms else { return (Array(repeating: dragStepCount, count: legs), dragStepMs) }
        let lengths = (0..<legs).map { i -> Double in
            let (dx, dy) = (path[i + 1].0 - path[i].0, path[i + 1].1 - path[i].1)
            return (dx * dx + dy * dy).squareRoot()
        }
        let total = lengths.reduce(0, +)
        let budget = min(maxDragSteps, max(legs, ms / dragStepMs))
        // floor(x + 0.5), as in events.py: never the platform's own rounding.
        let steps = lengths.map { total > 0 ? max(1, Int((Double(budget) * $0 / total + 0.5).rounded(.down))) : 1 }
        return (steps, max(1, ms / steps.reduce(0, +)))
    }

    /// A timed move (`move X Y ms=N`): the points the pointer passes and the
    /// pause before each, in ms. The same steps as one leg of a timed drag
    /// (`dragStepMs`, `maxDragSteps`); the last point is `end` itself.
    /// Mirrors `glide_steps` in act/events.py.
    public static func glideSteps(from start: (x: Double, y: Double), to end: (x: Double, y: Double), ms: Int)
        -> (points: [(x: Double, y: Double)], pause: Int)
    {
        let (steps, pause) = dragSteps([(start.x, start.y), (end.x, end.y)], ms: ms)
        let n = steps[0]
        // (b - a) * i / n, in that order, as in events.py: the same doubles.
        var points = (1..<n).map { i -> (x: Double, y: Double) in
            (start.x + (end.x - start.x) * Double(i) / Double(n), start.y + (end.y - start.y) * Double(i) / Double(n))
        }
        points.append(end)
        return (points, pause)
    }

    /// The pointer rests on a click's target this long before the button goes
    /// down. Some controls only appear, or only take a click, once the pointer
    /// has been over them (rows that show their buttons on hover, menus that
    /// open on hover, web pages that wait for mouseover). Long enough for an
    /// app to handle the move in a few of its frames, short enough to go
    /// unnoticed in a click. Only pixel clicks plan it: never `type`, keys,
    /// scrolls, drags, or an element (`#N`) command that acts through
    /// accessibility. Planned here only: act/events.py plans a click without
    /// it, and the command-line executor (act/executor.py) pauses by itself
    /// between the move and the press.
    public static let hoverDwellMs = 80

    /// Translate one command into OS events. Mutates `held` for hold/release.
    /// `pointer`: where the pointer is now (global points), when the caller
    /// knows. Only a timed move starts from it; without it that move jumps.
    public static func plan(_ cmd: Command, mapping: Mapping?, held: inout HeldState,
                            pointer: (x: Double, y: Double)? = nil) throws -> [OSEvent] {
        let f = held.flags
        func g(_ x: Int, _ y: Int) throws -> (Double, Double) {
            guard let m = mapping else { throw PlanError.noMapping }
            let p = m.toGlobal(Double(x), Double(y))
            return (p.x, p.y)
        }
        switch cmd {
        case .move(let x, let y, let ms):
            let (gx, gy) = try g(x, y)
            // Moving with a held button is a drag.
            func step(_ px: Double, _ py: Double) -> OSEvent {
                if let b = held.button { return OSEvent(.mouseDrag, x: px, y: py, button: b, flags: f) }
                return OSEvent(.mouseMove, x: px, y: py, flags: f)
            }
            guard let ms, let pointer else { return [step(gx, gy)] }
            // `move X Y ms=N`: wait, step, wait, step... and arrive after N ms.
            let (points, pause) = glideSteps(from: pointer, to: (gx, gy), ms: ms)
            return points.flatMap { [OSEvent(.sleep, ms: pause), step($0.x, $0.y)] }
        case .click(let x, let y, let button, let count):
            let (gx, gy) = try g(x, y)
            // The move is the hover: the pointer arrives, rests, then presses.
            var evs = [OSEvent(.mouseMove, x: gx, y: gy, flags: f), OSEvent(.sleep, ms: hoverDwellMs)]
            for n in 1...count {
                evs.append(OSEvent(.mouseDown, x: gx, y: gy, button: button, clickState: n, flags: f))
                evs.append(OSEvent(.mouseUp, x: gx, y: gy, button: button, clickState: n, flags: f))
            }
            return evs
        case .double(let x, let y):
            return try plan(.click(x: x, y: y, button: .left, count: 2), mapping: mapping, held: &held)
        case .drag(let x1, let y1, let x2, let y2, let via, let ms):
            let path = try ([DragPoint(x: x1, y: y1)] + via + [DragPoint(x: x2, y: y2)]).map { try g($0.x, $0.y) }
            let (ax, ay) = path[0]
            let (bx, by) = path[path.count - 1]
            var evs = [OSEvent(.mouseMove, x: ax, y: ay, flags: f), OSEvent(.mouseDown, x: ax, y: ay, flags: f), OSEvent(.sleep, ms: 50)]
            let (steps, pause) = dragSteps(path, ms: ms)
            for (leg, n) in steps.enumerated() {
                let (px, py) = path[leg]
                let (qx, qy) = path[leg + 1]
                for i in 1...n {
                    let t = Double(i) / Double(n)
                    evs.append(OSEvent(.mouseDrag, x: px + (qx - px) * t, y: py + (qy - py) * t, flags: f))
                    evs.append(OSEvent(.sleep, ms: pause))
                }
            }
            evs.append(OSEvent(.mouseUp, x: bx, y: by, flags: f))
            return evs
        case .scroll(let x, let y, let dx, let dy):
            let (gx, gy) = try g(x, y)
            func lines(_ d: Int) -> Int {
                guard d != 0 else { return 0 }
                let l = -Int((Double(d) / Double(scrollPxPerLine)).rounded())
                return l != 0 ? l : (d > 0 ? -1 : 1)
            }
            return [OSEvent(.mouseMove, x: gx, y: gy, flags: f), OSEvent(.scroll, x: gx, y: gy, flags: f, dx: lines(dx), dy: lines(dy))]
        case .type(let text):
            var evs: [OSEvent] = []
            var chunk = ""
            var units = 0
            for ch in text {
                let u = ch.utf16.count
                if units + u > typeChunk {
                    evs.append(OSEvent(.unicode, flags: f, text: chunk))
                    chunk = ""
                    units = 0
                }
                chunk.append(ch)
                units += u
            }
            if !chunk.isEmpty { evs.append(OSEvent(.unicode, flags: f, text: chunk)) }
            return evs
        case .press(let keys):
            let mods = keys.filter(Keys.isModifier)
            let mains = keys.filter { !Keys.isModifier($0) }
            let all = f | Keys.flags(for: mods)
            var evs: [OSEvent] = []
            var acc = f
            for m in mods {
                acc |= Keys.flags(for: [m])
                evs.append(OSEvent(.keyDown, key: m, flags: acc))
            }
            for k in mains {
                evs.append(OSEvent(.keyDown, key: k, flags: all))
                evs.append(OSEvent(.keyUp, key: k, flags: all))
            }
            for m in mods.reversed() {
                acc &= ~Keys.flags(for: [m]) | f
                evs.append(OSEvent(.keyUp, key: m, flags: acc))
            }
            return evs
        case .holdMouse(let button):
            if held.button != nil { return [] }
            held.button = button
            return [OSEvent(.mouseDown, button: button, flags: f)]
        case .releaseMouse:
            guard let b = held.button else { return [] }
            held.button = nil
            return [OSEvent(.mouseUp, button: b, flags: f)]
        case .hold(let k):
            if held.keys.contains(k) { return [] }
            held.keys.append(k)
            return [OSEvent(.keyDown, key: k, flags: held.flags)]
        case .release(let k):
            if k == "all" { return releaseAll(&held) }
            guard let i = held.keys.firstIndex(of: k) else { return [] }
            held.keys.remove(at: i)
            return [OSEvent(.keyUp, key: k, flags: held.flags)]
        case .wait(let ms):
            return [OSEvent(.sleep, ms: ms)]
        case .inspect, .say, .done, .note, .taskAdd, .taskActivate, .taskDone:
            return []
        case .pressElement, .typeElement, .focusElement:
            return []  // acted on through accessibility, not planned as OS events
        case .open:
            return []  // done through NSWorkspace, not OS input events
        case .copyRegion:
            return []  // writes the clipboard, not OS input events
        case .pointAt, .pointElement, .draw, .clearInk:
            return []  // drawn on the overlay only: never an OS event
        }
    }

    /// Release everything held: mouse button first, then keys in reverse press order.
    /// `at` (global points) is where the button went down: the button is
    /// dragged back there and let go there, since a button fires where it is
    /// released. Without it the button goes up wherever the pointer is.
    public static func releaseAll(_ held: inout HeldState, at: (x: Double, y: Double)? = nil) -> [OSEvent] {
        var evs: [OSEvent] = []
        if let b = held.button {
            if let p = at {
                evs.append(OSEvent(.mouseDrag, x: p.x, y: p.y, button: b, flags: held.flags))
                evs.append(OSEvent(.mouseUp, x: p.x, y: p.y, button: b, flags: held.flags))
            } else {
                evs.append(OSEvent(.mouseUp, button: b))
            }
            held.button = nil
        }
        while let k = held.keys.popLast() {
            evs.append(OSEvent(.keyUp, key: k, flags: held.flags))
        }
        return evs
    }
}
